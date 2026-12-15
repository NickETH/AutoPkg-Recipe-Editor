#Requires -Version 5.1
<#
.SYNOPSIS
    AutoPkg Recipe Editor - edits AutoPkg recipes and inserts processors with one click.
.DESCRIPTION
    Reads the processor sources (*.py) from configurable sources (default: AutoPkg core from
    NickETH/autopkg@win and the NickETH SharedProcessors), shows description, arguments and examples
    from real recipes, and inserts a processor step into the Process list of a .recipe.yaml or
    .recipe (plist) recipe. The formatting of the recipe is preserved. UI in German and English.
.PARAMETER RecipePath
    Optional: recipe opened at start.
.NOTES
    Version: 1.0.3
#>
param(
    [string]$RecipePath,
    # for automated tests only
    [string]$DataDirOverride,
    [string]$SmokeTestProcessor,
    [string]$SmokeTestNewRecipe,
    [string]$SmokeTestNewFormat = 'yaml',
    [string]$SmokeTestLanguage,
    [string]$SmokeTestScreenshot
)

$ErrorActionPreference = 'Stop'
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path

# WPF needs an STA thread
if ([Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-File', "`"$PSCommandPath`"")
    if ($RecipePath) { $argList += @('-RecipePath', "`"$RecipePath`"") }
    Start-Process powershell.exe -ArgumentList $argList -WindowStyle Hidden
    return
}

Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml, System.Windows.Forms
if (-not ('AutoPkgInserter.RecipeEditor' -as [type])) {
    Add-Type -TypeDefinition ([IO.File]::ReadAllText((Join-Path $ScriptDir 'ProcessorTools.cs'))) -Language CSharp -ReferencedAssemblies System.Xml
}
if (-not ('AutoPkgInserter.SyntaxHighlightAdorner' -as [type])) {
    $wpfRefs = @([Windows.Window].Assembly.Location, [Windows.Media.Brush].Assembly.Location, [Windows.DependencyObject].Assembly.Location, [System.Xaml.XamlReader].Assembly.Location)
    Add-Type -TypeDefinition ([IO.File]::ReadAllText((Join-Path $ScriptDir 'CodeHighlighter.cs'))) -Language CSharp -ReferencedAssemblies $wpfRefs
}
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
. (Join-Path $ScriptDir 'Localization.ps1')

$AppTitle = 'AutoPkg Recipe Editor'
$DataDir = if ($DataDirOverride) { $DataDirOverride } else { Join-Path $env:LOCALAPPDATA 'AutoPkgRecipeEditor' }
$ManagedSourcesDir = Join-Path $DataDir 'sources'
$SettingsPath = Join-Path $DataDir 'settings.json'
$UserAgent = 'AutoPkgRecipeEditor'

# The app was called "AutoPkg Processor Inserter" before: take over its cache and settings once.
$OldDataDir = Join-Path $env:LOCALAPPDATA 'AutoPkgProcessorInserter'
if (-not $DataDirOverride -and -not (Test-Path $DataDir) -and (Test-Path $OldDataDir)) {
    try { Move-Item $OldDataDir $DataDir -ErrorAction Stop } catch { }
}

# ------------------------------------------------------------------ helpers

function Show-Message([string]$text, [string]$icon = 'Information', [string]$buttons = 'OK') {
    [Windows.MessageBox]::Show($script:Window, $text, $AppTitle, $buttons, $icon)
}

function Show-Error($err) {
    $msg = if ($err -is [Management.Automation.ErrorRecord]) { $err.Exception.Message } else { "$err" }
    [void](Show-Message $msg 'Error')
}

function Set-Status([string]$text) {
    $script:txtStatus.Text = $text
}

# Progress bar in the status bar during the GitHub download. total = 0 -> running, count unknown.
function Set-SyncProgress([string]$text, [int]$done = 0, [int]$total = 0) {
    $script:sbProgress.Visibility = 'Visible'
    $script:prgSync.IsIndeterminate = ($total -le 0)
    if ($total -gt 0) { $script:prgSync.Maximum = $total; $script:prgSync.Value = [Math]::Min($done, $total) }
    $step = if ($script:SyncStepCount -gt 1) { "[$($script:SyncStep)/$($script:SyncStepCount)] " } else { '' }
    $count = if ($total -gt 0) { T " – $done von $total Dateien" " – $done of $total files" } else { '' }
    Set-Status "$step$text$count"
    if ($SmokeTestProcessor) { $script:SyncProgressLog.Add("$step$text$count") }
    # let WPF redraw the window (the download runs on the UI thread)
    $script:Window.Dispatcher.Invoke([Action]{ }, [Windows.Threading.DispatcherPriority]::Background)
}

$script:SyncProgressLog = New-Object System.Collections.Generic.List[string]   # smoke test only

function Hide-SyncProgress {
    $script:sbProgress.Visibility = 'Collapsed'
    $script:prgSync.IsIndeterminate = $false
}

function New-Source([string]$name, [string]$prefix, [string]$localPath, [string]$gitHubUrl, [bool]$enabled = $true) {
    $s = New-Object AutoPkgInserter.SourceDef
    $s.Name = $name; $s.Prefix = $prefix; $s.LocalPath = $localPath; $s.GitHubUrl = $gitHubUrl; $s.Enabled = $enabled
    $s
}

function Get-DefaultSources {
    @(
        (New-Source 'AutoPkg Core' '' (Join-Path $ManagedSourcesDir 'AutoPkg-Core') 'https://github.com/NickETH/autopkg/tree/win/Code/autopkglib'),
        (New-Source 'NickETH Shared' 'com.github.NickETH.recipes.SharedProcessors' (Join-Path $ManagedSourcesDir 'NickETH-SharedProcessors') 'https://github.com/autopkg/NickETH-recipes/tree/master/SharedProcessors')
    )
}

function Get-DefaultExampleSources {
    @(
        (New-Source 'NickETH-recipes' '' (Join-Path $ManagedSourcesDir 'examples\NickETH-recipes') 'https://github.com/autopkg/NickETH-recipes/tree/master'),
        (New-Source 'AutoPkg recipes (macOS)' '' (Join-Path $ManagedSourcesDir 'examples\autopkg-recipes') 'https://github.com/autopkg/recipes/tree/master' $false)
    )
}

function Read-Settings {
    $s = [pscustomobject]@{ Sources = @(Get-DefaultSources); ExampleSources = @(Get-DefaultExampleSources); OptionalMode = 'comment'; AddComment = $false; LastDir = ''; NewPrefix = 'com.github.NickETH.recipes'; NewMinVersion = '1.3.1'; NewFormat = 'yaml'; Language = '' }
    # cache paths of the old app name -> new data folder
    $fixPath = {
        param($p)
        $old = $OldDataDir.TrimEnd('\') + '\'
        if ($p -and -not $DataDirOverride -and $p.StartsWith($old, [StringComparison]::OrdinalIgnoreCase)) { Join-Path $DataDir $p.Substring($old.Length) } else { $p }
    }
    if (Test-Path $SettingsPath) {
        try {
            $j = [IO.File]::ReadAllText($SettingsPath) | ConvertFrom-Json
            if ($j.Sources) { $s.Sources = @($j.Sources | ForEach-Object { New-Source $_.Name $_.Prefix (& $fixPath $_.LocalPath) $_.GitHubUrl ([bool]$_.Enabled) }) }
            if ($j.PSObject.Properties['ExampleSources']) { $s.ExampleSources = @($j.ExampleSources | Where-Object { $_ } | ForEach-Object { New-Source $_.Name '' (& $fixPath $_.LocalPath) $_.GitHubUrl ([bool]$_.Enabled) }) }
            if ($j.OptionalMode) { $s.OptionalMode = $j.OptionalMode }
            $s.AddComment = [bool]$j.AddComment
            if ($j.LastDir) { $s.LastDir = $j.LastDir }
            foreach ($k in 'NewPrefix', 'NewMinVersion', 'NewFormat', 'Language') { if ($null -ne $j.$k) { $s.$k = $j.$k } }
        } catch { }
    }
    $s
}

function Save-Settings {
    New-Item -ItemType Directory -Force $DataDir | Out-Null
    $obj = [ordered]@{
        Sources      = @($script:Settings.Sources | ForEach-Object { [ordered]@{ Enabled = $_.Enabled; Name = $_.Name; Prefix = $_.Prefix; LocalPath = $_.LocalPath; GitHubUrl = $_.GitHubUrl } })
        ExampleSources = @($script:Settings.ExampleSources | ForEach-Object { [ordered]@{ Enabled = $_.Enabled; Name = $_.Name; LocalPath = $_.LocalPath; GitHubUrl = $_.GitHubUrl } })
        OptionalMode = $script:Settings.OptionalMode
        AddComment   = $script:Settings.AddComment
        LastDir      = $script:Settings.LastDir
        NewPrefix    = $script:Settings.NewPrefix
        NewMinVersion = $script:Settings.NewMinVersion
        NewFormat    = $script:Settings.NewFormat
        Language     = $script:Settings.Language
    }
    [IO.File]::WriteAllText($SettingsPath, ($obj | ConvertTo-Json -Depth 5), (New-Object Text.UTF8Encoding $false))
}

function Get-SafeName([string]$name) {
    $n = ($name -replace '[^\w.-]+', '-').Trim('-')
    if (-not $n) { $n = 'source' }
    $n
}

function Test-ManagedPath([string]$path) {
    if (-not $path) { return $false }
    $full = [IO.Path]::GetFullPath($path).TrimEnd('\') + '\'
    $root = [IO.Path]::GetFullPath($ManagedSourcesDir).TrimEnd('\') + '\'
    $full.StartsWith($root, [StringComparison]::OrdinalIgnoreCase) -and $full -ne $root
}

# ------------------------------------------------------------------ GitHub download

function Sync-GitHubSource([AutoPkgInserter.SourceDef]$src) {
    if (-not $src.GitHubUrl) { return $null }
    if ($src.GitHubUrl -notmatch '^https?://github\.com/([^/]+)/([^/]+)/tree/([^/]+)/?(.*?)/?$') {
        throw (T "Ungültige GitHub-URL bei Quelle '$($src.Name)': $($src.GitHubUrl)`nErwartet: https://github.com/<owner>/<repo>/tree/<branch>/<ordner>" `
                 "Invalid GitHub URL for source '$($src.Name)': $($src.GitHubUrl)`nExpected: https://github.com/<owner>/<repo>/tree/<branch>/<folder>")
    }
    $owner = $Matches[1]; $repo = $Matches[2]; $branch = $Matches[3]; $path = $Matches[4]
    if (-not $src.LocalPath) { $src.LocalPath = Join-Path $ManagedSourcesDir (Get-SafeName $src.Name) }
    if (-not (Test-ManagedPath $src.LocalPath)) {
        # never overwrite a folder the user manages himself (e.g. a git checkout)
        return (T 'übersprungen (lokaler Ordner wird nicht überschrieben)' 'skipped (local folder is never overwritten)')
    }
    $api = "https://api.github.com/repos/$owner/$repo/contents/$path`?ref=$branch"
    $headers = @{ 'User-Agent' = $UserAgent; 'Accept' = 'application/vnd.github+json' }
    $label = T "Lade $($src.Name) von GitHub" "Downloading $($src.Name) from GitHub"
    Set-SyncProgress "$label…"
    $items = Invoke-RestMethod -Uri $api -Headers $headers -UseBasicParsing
    $tmp = "$($src.LocalPath).download"
    if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force }
    New-Item -ItemType Directory -Force $tmp | Out-Null
    $files = @(@($items) | Where-Object { $_.type -eq 'file' -and $_.name -match '\.(py|recipe|yaml|plist)$' })
    $count = 0
    foreach ($it in $files) {
        Set-SyncProgress $label $count $files.Count
        Invoke-WebRequest -Uri $it.download_url -OutFile (Join-Path $tmp $it.name) -UseBasicParsing -Headers @{ 'User-Agent' = $UserAgent }
        $count++
    }
    Set-SyncProgress $label $count $files.Count
    if (Test-Path $src.LocalPath) { Remove-Item $src.LocalPath -Recurse -Force }
    Move-Item $tmp $src.LocalPath
    T "$count Dateien" "$count files"
}

# https://github.com/<owner>/<repo>[/tree/<branch>[/<folder>]]  ->  owner, repo, branch (HEAD = default branch), folder
function Split-GitHubUrl([string]$url) {
    if ($url -notmatch '^https?://github\.com/([^/]+)/([^/]+?)(?:\.git)?(?:/tree/([^/]+)/?(.*?))?/?$') { return $null }
    [pscustomobject]@{ Owner = $Matches[1]; Repo = $Matches[2]; Branch = $(if ($Matches[3]) { $Matches[3] } else { 'HEAD' }); Path = "$($Matches[4])".Trim('/') }
}

function Get-ExampleWebBase([AutoPkgInserter.SourceDef]$src) {
    $g = if ($src.GitHubUrl) { Split-GitHubUrl $src.GitHubUrl } else { $null }
    if (-not $g) { return $null }
    "https://github.com/$($g.Owner)/$($g.Repo)/blob/$($g.Branch)/" + $(if ($g.Path) { "$($g.Path)/" } else { '' })
}

# Example recipes: one API call for the file tree, then the recipe files in parallel from raw.githubusercontent.com.
# Unchanged files (same git blob sha) are taken from the previous download.
function Sync-ExampleSource([AutoPkgInserter.SourceDef]$src) {
    if (-not $src.GitHubUrl) { return $null }
    $g = Split-GitHubUrl $src.GitHubUrl
    if (-not $g) {
        throw (T "Ungültige GitHub-URL bei '$($src.Name)': $($src.GitHubUrl)`nErwartet: https://github.com/<owner>/<repo>/tree/<branch>[/<ordner>]" `
                 "Invalid GitHub URL for '$($src.Name)': $($src.GitHubUrl)`nExpected: https://github.com/<owner>/<repo>/tree/<branch>[/<folder>]")
    }
    if (-not $src.LocalPath) { $src.LocalPath = Join-Path $ManagedSourcesDir ('examples\' + (Get-SafeName $src.Name)) }
    if (-not (Test-ManagedPath $src.LocalPath)) { return (T 'übersprungen (lokaler Ordner wird nicht überschrieben)' 'skipped (local folder is never overwritten)') }
    $headers = @{ 'User-Agent' = $UserAgent; 'Accept' = 'application/vnd.github+json' }
    $label = T "Lade Beispiel-Rezepte $($src.Name) von GitHub" "Downloading example recipes $($src.Name) from GitHub"
    Set-SyncProgress "$label…"
    $tree = Invoke-RestMethod -Uri "https://api.github.com/repos/$($g.Owner)/$($g.Repo)/git/trees/$($g.Branch)?recursive=1" -Headers $headers -UseBasicParsing
    $prefix = if ($g.Path) { "$($g.Path)/" } else { '' }
    $manifestPath = Join-Path $src.LocalPath '.manifest.json'
    $old = @{}
    if (Test-Path $manifestPath) {
        try { ([IO.File]::ReadAllText($manifestPath) | ConvertFrom-Json).PSObject.Properties | ForEach-Object { $old[$_.Name] = $_.Value } } catch { }
    }
    $tmp = "$($src.LocalPath).download"
    if (Test-Path $tmp) { Remove-Item $tmp -Recurse -Force }
    New-Item -ItemType Directory -Force $tmp | Out-Null
    $urls = New-Object System.Collections.Generic.List[string]
    $targets = New-Object System.Collections.Generic.List[string]
    $manifest = [ordered]@{}
    $urlToRel = @{}
    foreach ($it in $tree.tree) {
        if ($it.type -ne 'blob' -or -not $it.path.StartsWith($prefix) -or -not [AutoPkgInserter.ExampleIndex]::IsRecipeFile($it.path)) { continue }
        $rel = $it.path.Substring($prefix.Length)
        if ($rel -match '(^|/)\.\.?(/|$)' -or $rel -match '[:*?"<>|]') { continue }
        $target = Join-Path $tmp ($rel -replace '/', '\')
        $manifest[$rel] = $it.sha
        $existing = Join-Path $src.LocalPath ($rel -replace '/', '\')
        if ($old[$rel] -eq $it.sha -and (Test-Path -LiteralPath $existing)) {
            New-Item -ItemType Directory -Force ([IO.Path]::GetDirectoryName($target)) | Out-Null
            Copy-Item -LiteralPath $existing $target
            continue
        }
        $url = "https://raw.githubusercontent.com/$($g.Owner)/$($g.Repo)/$([Uri]::EscapeDataString($g.Branch))/" + (($it.path -split '/' | ForEach-Object { [Uri]::EscapeDataString($_) }) -join '/')
        $urls.Add($url)
        $targets.Add($target)
        $urlToRel[$url] = $rel
    }
    # download in the background, meanwhile keep the progress bar going
    $task = [AutoPkgInserter.ParallelDownloader]::DownloadAsync($urls.ToArray(), $targets.ToArray(), $UserAgent, 8)
    while (-not $task.Wait(150)) { Set-SyncProgress $label ([AutoPkgInserter.ParallelDownloader]::Completed) $urls.Count }
    Set-SyncProgress $label $urls.Count $urls.Count
    $errors = $task.Result
    foreach ($e in $errors) { $manifest.Remove($urlToRel[($e -split ': ', 2)[0]]) }   # retried on the next update
    [IO.File]::WriteAllText((Join-Path $tmp '.manifest.json'), ($manifest | ConvertTo-Json), (New-Object Text.UTF8Encoding $false))
    if (Test-Path $src.LocalPath) { Remove-Item $src.LocalPath -Recurse -Force }
    New-Item -ItemType Directory -Force ([IO.Path]::GetDirectoryName($src.LocalPath)) | Out-Null
    Move-Item $tmp $src.LocalPath
    $msg = T "$($manifest.Count) Rezepte ($($urls.Count - $errors.Count) neu geladen)" "$($manifest.Count) recipes ($($urls.Count - $errors.Count) downloaded)"
    if ($tree.truncated) { $msg += T ', Liste von GitHub unvollständig' ', list from GitHub incomplete' }
    if ($errors.Count) { $msg += T ", FEHLER bei $($errors.Count) Dateien: $($errors[0])" ", ERROR for $($errors.Count) files: $($errors[0])" }
    $msg
}

function Sync-AllSources {
    $script:Window.Cursor = [Windows.Input.Cursors]::Wait
    $report = @()
    $failed = $false
    $script:SyncStep = 0
    $script:SyncStepCount = @(@($script:Settings.Sources) + @($script:Settings.ExampleSources) | Where-Object { $_.Enabled -and $_.GitHubUrl }).Count
    try {
        foreach ($src in $script:Settings.Sources) {
            if (-not $src.Enabled -or -not $src.GitHubUrl) { continue }
            $script:SyncStep++
            try { $report += "$($src.Name): $(Sync-GitHubSource $src)" }
            catch { $report += "$($src.Name): $(T 'FEHLER' 'ERROR') - $($_.Exception.Message)"; $failed = $true }
        }
        foreach ($src in $script:Settings.ExampleSources) {
            if (-not $src.Enabled -or -not $src.GitHubUrl) { continue }
            $script:SyncStep++
            try { $report += "$($src.Name): $(Sync-ExampleSource $src)" }
            catch { $report += "$($src.Name): $(T 'FEHLER' 'ERROR') - $($_.Exception.Message)"; $failed = $true }
        }
        Save-Settings
        $script:SyncStepCount = 0
        Set-SyncProgress (T 'Lese Processors und Beispiele ein…' 'Reading processors and examples…')
        Update-Catalog
    } finally {
        $script:Window.Cursor = $null
        Hide-SyncProgress
    }
    Set-Status ((T 'GitHub-Aktualisierung: ' 'GitHub update: ') + ($report -join ' | '))
    $script:SyncReport = $report
    if (($failed -or $report -match 'FEHLER|ERROR') -and -not $SmokeTestProcessor) { [void](Show-Message ($report -join "`n") 'Warning') }
}

# ------------------------------------------------------------------ catalog

function Update-Catalog {
    $list = New-Object 'System.Collections.Generic.List[AutoPkgInserter.ProcInfo]'
    foreach ($src in $script:Settings.Sources) {
        if (-not $src.Enabled -or -not $src.LocalPath -or -not (Test-Path $src.LocalPath)) { continue }
        $prefix = $src.Prefix
        if ([string]::IsNullOrWhiteSpace($prefix)) { $prefix = [AutoPkgInserter.ProcessorScanner]::DetectPrefix($src.LocalPath) }
        $list.AddRange([AutoPkgInserter.ProcessorScanner]::ScanFolder($src.LocalPath, $prefix.Trim(), $src.Name))
    }
    [AutoPkgInserter.ProcessorScanner]::SortByName($list)
    $script:Catalog = $list
    Update-Examples

    $all = T 'Alle Quellen' 'All sources'
    $names = @($all) + @($script:Settings.Sources | Where-Object Enabled | ForEach-Object Name)
    $sel = $script:cmbSourceFilter.SelectedItem
    $script:cmbSourceFilter.ItemsSource = $names
    $script:cmbSourceFilter.SelectedItem = if ($names -contains $sel) { $sel } else { $all }

    $script:gridProcs.ItemsSource = $list
    $view = [Windows.Data.CollectionViewSource]::GetDefaultView($list)
    $view.Filter = [Predicate[object]] {
        param($o)
        $src = $script:cmbSourceFilter.SelectedItem
        ($src -eq $script:cmbSourceFilter.Items[0] -or $null -eq $src -or $o.SourceName -eq $src) -and $o.Matches($script:txtSearch.Text)
    }
    $nSrc = @($script:Settings.Sources | Where-Object Enabled).Count
    $script:txtCatalogInfo.Text = T "$($list.Count) Processors aus $nSrc Quellen · $($script:Examples.UseCount) Beispiele aus $($script:Examples.RecipeCount) Rezepten" `
                                    "$($list.Count) processors from $nSrc sources · $($script:Examples.UseCount) examples from $($script:Examples.RecipeCount) recipes"
    if ($list.Count -gt 0) { $script:gridProcs.SelectedIndex = 0 }
}

function Update-Examples {
    $ix = New-Object AutoPkgInserter.ExampleIndex
    foreach ($src in $script:Settings.ExampleSources) {
        if (-not $src.Enabled -or -not $src.LocalPath -or -not (Test-Path $src.LocalPath)) { continue }
        $ix.AddFolder($src.LocalPath, $src.Name, (Get-ExampleWebBase $src))
    }
    $ix.Finish()
    $ix.ApplyStats($script:Catalog)
    $script:Examples = $ix
}

function Show-Example {
    $u = $script:cmbExamples.SelectedItem
    if (-not $u) {
        $script:txtExample.Text = if ($script:gridProcs.SelectedItem) {
            (T '# Dieser Processor wird in keinem der Beispiel-Rezepte verwendet.' '# This processor is not used in any of the example recipes.') + "`r`n#`r`n" +
            (T '# Weitere Rezept-Ordner unter »Quellen… → Beispiel-Rezepte« hinzufügen.' '# Add more recipe folders under »Sources… → Example recipes«.')
        } else { '' }
        $script:txtExampleInfo.Text = ''
        $script:btnExampleInsert.IsEnabled = $false; $script:btnExampleView.IsEnabled = $false
        return
    }
    $script:btnExampleInsert.IsEnabled = $true; $script:btnExampleView.IsEnabled = $true
    $script:txtExample.Text = $u.Snippet -replace "`n", "`r`n"
    $info = "$($u.SourceName): $($u.RelPath), $(T 'Zeile' 'line') $($u.Line + 1)"
    if ($u.Typicality -gt 1) { $info += T " · $($u.Typicality)× mit genau diesen Argumenten" " · $($u.Typicality)× with exactly these arguments" }
    $p = $script:gridProcs.SelectedItem
    if ($p -and $u.Processor -ne $p.Identifier) { $info += T " · verwendet $($u.Processor)" " · uses $($u.Processor)" }
    $script:txtExampleInfo.Text = $info
}

function Invoke-InsertExample {
    $u = $script:cmbExamples.SelectedItem
    if (-not $u) { return }
    if (-not $script:RecipePathCurrent -and -not $script:txtRecipe.Text.Trim()) {
        Set-Status (T 'Bitte zuerst ein Rezept öffnen oder ein neues anlegen.' 'Please open a recipe or create a new one first.')
        return
    }
    $text = $script:txtRecipe.Text
    $lay = [AutoPkgInserter.RecipeEditor]::Analyze($text)
    if ($lay.Error) { [void](Show-Message $lay.Error 'Warning'); return }
    $after = $script:lstSteps.SelectedIndex - 1
    if ($script:lstSteps.SelectedIndex -lt 0) { $after = $lay.Steps.Count - 1 }
    $plan = [AutoPkgInserter.RecipeEditor]::PlanInsertExample($text, $lay, $after, $u)
    Invoke-Plan $plan
    Set-Status (T "Beispiel aus $($u.RecipeFile) als Schritt $($plan.NewStepIndex + 1) eingefügt – Werte prüfen und anpassen." `
                  "Example from $($u.RecipeFile) inserted as step $($plan.NewStepIndex + 1) – check and adjust the values.")
}

function Show-ExampleRecipe {
    $u = $script:cmbExamples.SelectedItem
    if (-not $u) { return }
    $w = [Windows.Markup.XamlReader]::Parse([IO.File]::ReadAllText((Join-Path $ScriptDir 'ExampleWindow.xaml')))
    Convert-UiLanguage $w
    $w.Owner = $script:Window
    $w.Tag = $u
    $text = ([IO.File]::ReadAllText($u.RecipePath)).TrimStart([char]0xFEFF) -replace "`r?`n", "`r`n"
    $w.Title = "$(T 'Beispiel-Rezept' 'Example recipe') – $($u.RecipeFile)"
    $w.FindName('txtPath').Text = "$($u.SourceName): $($u.RelPath)"
    $w.FindName('txtInfo').Text = (T "Schritt $($u.StepIndex + 1) von $($u.StepCount): $($u.Processor)" "Step $($u.StepIndex + 1) of $($u.StepCount): $($u.Processor)") +
        $(if ($u.RecipeIdentifier) { "   ·   Identifier: $($u.RecipeIdentifier)" } else { '' })
    $tv = $w.FindName('txtView')
    [AutoPkgInserter.SyntaxHighlightAdorner]::Attach($tv)
    $tv.Text = $text
    $btnWeb = $w.FindName('btnWeb')
    $btnWeb.IsEnabled = [bool]$u.WebUrl
    $btnWeb.ToolTip = if ($u.WebUrl) { $u.WebUrl } else { T 'Nur für Quellen mit GitHub-URL' 'Only for sources with a GitHub URL' }
    $btnWeb.Add_Click({
        $ex = [Windows.Window]::GetWindow($this).Tag
        if ($ex.WebUrl) { Start-Process $ex.WebUrl }
    })
    $w.FindName('btnTemplate').Add_Click({
        try {
            $win = [Windows.Window]::GetWindow($this)
            $ex = $win.Tag
            if (-not (Confirm-Discard)) { return }
            $win.Close()
            $script:Dirty = $false
            $copy = ([IO.File]::ReadAllText($ex.RecipePath)).TrimStart([char]0xFEFF)
            Set-NewRecipe $copy $ex.RecipeFile
            Set-Status (T "Kopie von $($ex.RecipeFile) – jetzt Identifier, Description, NAME usw. anpassen und speichern." `
                          "Copy of $($ex.RecipeFile) – now adjust Identifier, Description, NAME etc. and save.")
        } catch { Show-Error $_ }
    })
    $w.FindName('btnClose').Add_Click({ [Windows.Window]::GetWindow($this).Close() })
    $w.Add_ContentRendered({
        param($s, $e)
        $ex = $s.Tag
        $tv2 = $s.FindName('txtView')
        $lay = [AutoPkgInserter.RecipeEditor]::Analyze($tv2.Text)
        if ($ex.StepIndex -lt $lay.Steps.Count) {
            $st = $lay.Steps[$ex.StepIndex]
            $tv2.Focus() | Out-Null
            $tv2.Select($st.StartOffset, $st.InsertAfterOffset - $st.StartOffset)
            $tv2.ScrollToLine([Math]::Max(0, $st.Line - 3))
        }
    })
    $w.Show()
}

function Update-Filter {
    $v = [Windows.Data.CollectionViewSource]::GetDefaultView($script:gridProcs.ItemsSource)
    if ($v) { $v.Refresh() }
    if ($script:gridProcs.SelectedIndex -lt 0 -and $script:gridProcs.Items.Count -gt 0) { $script:gridProcs.SelectedIndex = 0 }
}

function Show-ProcDetails {
    $p = $script:gridProcs.SelectedItem
    if (-not $p) {
        $script:txtIdent.Text = ''; $script:txtDesc.Text = ''; $script:txtWarn.Text = ''
        $script:gridInputs.ItemsSource = $null; $script:txtOutputs.Text = ''
        $script:cmbExamples.ItemsSource = $null; $script:tabExamples.Header = T 'Beispiele' 'Examples'; Show-Example
        return
    }
    $script:txtIdent.Text = $p.Identifier
    $script:txtDesc.Text = $p.Description
    $script:txtWarn.Text = $p.Warning
    $script:gridInputs.ItemsSource = $p.Inputs
    $outs = @($p.Outputs | ForEach-Object Name)
    $script:txtOutputs.Text = if ($outs.Count) { 'Output: ' + ($outs -join ', ') } else { 'Output: –' }
    $uses = $null
    if ($script:Examples) { $uses = $script:Examples.For($p) }   # keep the List (no pipeline unrolling)
    $script:cmbExamples.ItemsSource = $uses
    $n = if ($null -ne $uses) { $uses.Count } else { 0 }
    $script:tabExamples.Header = "$(T 'Beispiele' 'Examples') ($n)"
    if ($n) { $script:cmbExamples.SelectedIndex = 0 } else { Show-Example }
}

# ------------------------------------------------------------------ recipe document

$script:RecipePathCurrent = $null
$script:Dirty = $false
$script:Loading = $false
$script:FileNewline = "`r`n"
$script:FileHasBom = $false
$script:Layout = $null
$script:RefreshingSteps = $false

function Update-Title {
    $name = if ($script:RecipePathCurrent) { [IO.Path]::GetFileName($script:RecipePathCurrent) } else { T 'Neues Rezept' 'New recipe' }
    $script:Window.Title = "$(if ($script:Dirty) { '* ' })$name – $AppTitle"
    $script:txtFile.Text = if ($script:RecipePathCurrent) { $script:RecipePathCurrent } elseif ($script:txtRecipe.Text) { T 'Neues Rezept (noch nicht gespeichert)' 'New recipe (not saved yet)' } else { $script:txtFile.Text }
}

function Confirm-Discard {
    if (-not $script:Dirty) { return $true }
    $r = Show-Message (T 'Das Rezept wurde geändert. Änderungen speichern?' 'The recipe has been changed. Save the changes?') 'Question' 'YesNoCancel'
    if ($r -eq 'Cancel') { return $false }
    if ($r -eq 'Yes') { return (Save-Recipe) }
    $true
}

function Open-Recipe([string]$path) {
    if (-not (Confirm-Discard)) { return }
    $bytes = [IO.File]::ReadAllBytes($path)
    $script:FileHasBom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
    $text = (New-Object Text.UTF8Encoding $false).GetString($bytes)
    if ($script:FileHasBom) { $text = $text.Substring(1) }
    $script:FileNewline = if ($text.Contains("`r`n") -or -not $text.Contains("`n")) { "`r`n" } else { "`n" }
    $script:Loading = $true
    try {
        $script:txtRecipe.Text = ($text -replace "`r?`n", "`r`n")
    } finally { $script:Loading = $false }
    $script:RecipePathCurrent = [IO.Path]::GetFullPath($path)
    $script:SuggestedFileName = $null
    $script:Dirty = $false
    $script:Settings.LastDir = [IO.Path]::GetDirectoryName($script:RecipePathCurrent)
    Update-Title
    Update-Steps -SelectIndex ([int]::MaxValue)
    $fmt = if ($script:Layout -and $script:Layout.IsYaml) { 'YAML' } else { 'Plist' }
    Set-Status (T "Geöffnet: $path ($fmt, $($script:Layout.Steps.Count) Schritte)" "Opened: $path ($fmt, $($script:Layout.Steps.Count) steps)")
}

function Test-RecipeText([string]$text) {
    if ([AutoPkgInserter.RecipeEditor]::LooksLikeYaml($text)) {
        if ($text -match "(?m)^\t") { return (T 'Das YAML enthält Tabulatoren am Zeilenanfang – YAML erlaubt nur Leerzeichen.' 'The YAML contains tabs at the start of a line – YAML allows spaces only.') }
        return $null
    }
    $xs = New-Object Xml.XmlReaderSettings
    $xs.DtdProcessing = [Xml.DtdProcessing]::Ignore
    $xs.XmlResolver = $null
    try {
        $r = [Xml.XmlReader]::Create((New-Object IO.StringReader $text), $xs)
        while ($r.Read()) { }
        $r.Close()
        return $null
    } catch { return (T "Das Plist ist kein gültiges XML: $($_.Exception.Message)" "The plist is not valid XML: $($_.Exception.Message)") }
}

function Save-Recipe([switch]$As) {
    $path = $script:RecipePathCurrent
    if ($As -or -not $path) {
        $dlg = New-Object Microsoft.Win32.SaveFileDialog
        $dlg.Filter = T 'AutoPkg YAML-Rezept (*.recipe.yaml)|*.recipe.yaml|AutoPkg Plist-Rezept (*.recipe)|*.recipe|Alle Dateien (*.*)|*.*' `
                        'AutoPkg YAML recipe (*.recipe.yaml)|*.recipe.yaml|AutoPkg plist recipe (*.recipe)|*.recipe|All files (*.*)|*.*'
        if ($path) { $dlg.InitialDirectory = [IO.Path]::GetDirectoryName($path); $dlg.FileName = [IO.Path]::GetFileName($path) }
        elseif ($script:Settings.LastDir -and (Test-Path $script:Settings.LastDir)) { $dlg.InitialDirectory = $script:Settings.LastDir }
        if (-not $path -and $script:SuggestedFileName) {
            $dlg.FileName = $script:SuggestedFileName
            if (-not [AutoPkgInserter.RecipeEditor]::LooksLikeYaml($script:txtRecipe.Text)) { $dlg.FilterIndex = 2 }
        }
        if (-not $dlg.ShowDialog($script:Window)) { return $false }
        $path = $dlg.FileName
    }
    $text = $script:txtRecipe.Text
    $problem = Test-RecipeText $text
    if ($problem) {
        if ((Show-Message "$problem`n`n$(T 'Trotzdem speichern?' 'Save anyway?')" 'Warning' 'YesNo') -ne 'Yes') { return $false }
    }
    if ($script:FileNewline -eq "`n") { $text = $text -replace "`r`n", "`n" }
    [IO.File]::WriteAllText($path, $text, (New-Object Text.UTF8Encoding $script:FileHasBom))
    $script:RecipePathCurrent = [IO.Path]::GetFullPath($path)
    $script:SuggestedFileName = $null
    $script:Dirty = $false
    $script:Settings.LastDir = [IO.Path]::GetDirectoryName($path)
    Update-Title
    Set-Status (T "Gespeichert: $path" "Saved: $path")
    $true
}

# ------------------------------------------------------------------ new recipe

function New-RecipeText([string]$Format, [string]$Name, [string]$Vendor, [string]$Identifier,
                        [string]$Description, [string]$Parent, [string]$MinVersion) {
    $nl = "`n"
    if ($Format -eq 'plist') {
        $x = { param($s) [Security.SecurityElement]::Escape($s) }
        $t = "`t"
        $sb = New-Object Text.StringBuilder
        [void]$sb.Append('<?xml version="1.0" encoding="UTF-8"?>' + $nl)
        [void]$sb.Append('<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">' + $nl)
        [void]$sb.Append('<plist version="1.0">' + $nl + '<dict>' + $nl)
        [void]$sb.Append("$t<key>Description</key>$nl$t<string>$(& $x $Description)</string>$nl")
        [void]$sb.Append("$t<key>Identifier</key>$nl$t<string>$(& $x $Identifier)</string>$nl")
        [void]$sb.Append("$t<key>Input</key>$nl$t<dict>$nl")
        [void]$sb.Append("$t$t<key>NAME</key>$nl$t$t<string>$(& $x $Name)</string>$nl")
        if ($Vendor) { [void]$sb.Append("$t$t<key>VENDOR</key>$nl$t$t<string>$(& $x $Vendor)</string>$nl") }
        [void]$sb.Append("$t</dict>$nl")
        if ($MinVersion) { [void]$sb.Append("$t<key>MinimumVersion</key>$nl$t<string>$(& $x $MinVersion)</string>$nl") }
        if ($Parent) { [void]$sb.Append("$t<key>ParentRecipe</key>$nl$t<string>$(& $x $Parent)</string>$nl") }
        [void]$sb.Append("$t<key>Process</key>$nl$t<array/>$nl")
        [void]$sb.Append('</dict>' + $nl + '</plist>' + $nl)
        return $sb.ToString()
    }
    $q = { param($s) [AutoPkgInserter.RecipeEditor]::YamlScalar($s) }
    $lines = @("Description: $(& $q $Description)", "Identifier: $(& $q $Identifier)")
    if ($Parent) { $lines += "ParentRecipe: $(& $q $Parent)" }
    if ($MinVersion) { $lines += "MinimumVersion: $(& $q $MinVersion)" }   # "1.3" would be quoted (float), "1.3.1" stays plain
    $lines += @('', 'Input:', "  NAME: $(& $q $Name)")
    if ($Vendor) { $lines += "  VENDOR: $(& $q $Vendor)" }
    $lines += @('', 'Process: []')
    ($lines -join $nl) + $nl
}

function Get-RecipeIdentifier([string]$text) {
    $m = [regex]::Match($text, '(?m)^Identifier[ \t]*:[ \t]*[''"]?([^''"\r\n#]+?)[''"]?[ \t]*(#.*)?\r?$')
    if (-not $m.Success) { $m = [regex]::Match($text, '<key>\s*Identifier\s*</key>\s*<string>\s*([^<]+?)\s*</string>') }
    if ($m.Success) { $m.Groups[1].Value } else { '' }
}

function Set-NewRecipe([string]$text, [string]$suggestedFileName) {
    $script:Loading = $true
    try { $script:txtRecipe.Text = ($text -replace "`r?`n", "`r`n") } finally { $script:Loading = $false }
    $script:RecipePathCurrent = $null
    $script:SuggestedFileName = $suggestedFileName
    $script:FileNewline = "`n"
    $script:FileHasBom = $false
    $script:Dirty = $true
    Update-Title
    Update-Steps -SelectIndex ([int]::MaxValue)
}

function Show-NewRecipeDialog {
    if (-not (Confirm-Discard)) { return }
    $d = [Windows.Markup.XamlReader]::Parse([IO.File]::ReadAllText((Join-Path $ScriptDir 'NewRecipeWindow.xaml')))
    Convert-UiLanguage $d
    $d.Owner = $script:Window
    $script:Nr = @{ Dlg = $d; AutoId = $true; AutoDesc = $true; AutoParent = $true; Setting = $false }
    foreach ($n in 'rbYaml', 'rbPlist', 'txtName', 'txtVendor', 'cmbType', 'txtPrefix', 'txtIdentifier', 'txtDescription',
                   'txtParent', 'lstParent', 'btnParentClear', 'txtParentHint', 'txtMinVersion', 'txtHint', 'btnCreate') {
        $script:Nr[$n] = $d.FindName($n)
    }
    $script:Nr.txtPrefix.Text = $script:Settings.NewPrefix
    $script:Nr.txtMinVersion.Text = $script:Settings.NewMinVersion
    if ($script:Settings.NewFormat -eq 'plist') { $script:Nr.rbPlist.IsChecked = $true }

    # ParentRecipe candidates: the open recipe first, then all example recipes
    $cur = Get-RecipeIdentifier $script:txtRecipe.Text
    $parents = New-Object System.Collections.Generic.List[string]
    if ($cur) { $parents.Add($cur) }
    if ($script:Examples) { foreach ($id in $script:Examples.RecipeIdentifiers) { if ($id -ne $cur) { $parents.Add($id) } } }
    $script:Nr.Parents = $parents
    $script:Nr.CurrentId = $cur

    # Filters the list by the typed text (or, while it is empty, by the recipe name)
    $script:Nr.FilterParents = {
        $n = $script:Nr
        $q = $n.txtParent.Text.Trim()
        $byName = $false
        if (-not $q) { $q = ($n.txtName.Text.Trim() -replace '\s+', '-'); $byName = $true }
        $items = New-Object System.Collections.Generic.List[string]
        foreach ($p in $n.Parents) {
            if (-not $q -or $p.IndexOf($q, [StringComparison]::OrdinalIgnoreCase) -ge 0 -or ($byName -and $p -eq $n.CurrentId)) { $items.Add($p) }
        }
        $n.Setting = $true
        try {
            $n.lstParent.ItemsSource = $items
            $n.lstParent.SelectedItem = if ($items.Contains($n.txtParent.Text.Trim())) { $n.txtParent.Text.Trim() } else { $null }
        } finally { $n.Setting = $false }
        $n.txtParentHint.Text = if ($n.Parents.Count -eq 0) { T 'Keine bekannten Rezepte – Identifier eintippen oder Beispiel-Rezepte unter »Quellen…« laden.' 'No known recipes – type the identifier or load example recipes under »Sources…«.' }
            elseif ($byName -and $q) { T "$($items.Count) Rezepte mit »$q« im Identifier – Klick übernimmt" "$($items.Count) recipes with »$q« in the identifier – a click takes it over" }
            else { T "$($items.Count) von $($n.Parents.Count) Rezepten – Klick übernimmt" "$($items.Count) of $($n.Parents.Count) recipes – a click takes it over" }
    }

    # build -> download, BMS -> build, pkg/install -> download (NickETH naming: <prefix>.<type>.<Name>)
    $script:Nr.SuggestParent = {
        $n = $script:Nr
        if (-not $n.AutoParent) { return }
        $type = $n.cmbType.Text.Trim()
        $safe = ($n.txtName.Text.Trim() -replace '\s+', '-')
        $ptype = switch ($type) { 'build' { 'download' } 'BMS' { 'build' } 'pkg' { 'download' } 'install' { 'download' } default { '' } }
        $sug = ''
        if ($ptype -and $safe) {
            $want = (@($n.txtPrefix.Text.Trim().TrimEnd('.'), $ptype, $safe) | Where-Object { $_ }) -join '.'
            $sug = $n.Parents | Where-Object { $_ -eq $want } | Select-Object -First 1
            if (-not $sug) { $sug = $n.Parents | Where-Object { $_ -like "*.$ptype.$safe" } | Select-Object -First 1 }
            if (-not $sug -and $n.CurrentId -like "*.$ptype.*") { $sug = $n.CurrentId }
        }
        $n.Setting = $true
        try { $n.txtParent.Text = "$sug" } finally { $n.Setting = $false }
    }
    $script:Nr.txtParent.Add_TextChanged({
        if ($script:Nr.Setting) { return }
        $script:Nr.AutoParent = $false
        & $script:Nr.FilterParents
    })
    $script:Nr.lstParent.Add_SelectionChanged({
        $n = $script:Nr
        if ($n.Setting -or -not $n.lstParent.SelectedItem) { return }
        $n.AutoParent = $false
        $n.Setting = $true
        try { $n.txtParent.Text = $n.lstParent.SelectedItem } finally { $n.Setting = $false }
    })
    $script:Nr.btnParentClear.Add_Click({
        $n = $script:Nr
        $n.AutoParent = $false
        $n.Setting = $true
        try { $n.txtParent.Text = '' } finally { $n.Setting = $false }
        & $n.FilterParents
    })

    $update = {
        $n = $script:Nr
        $name = $n.txtName.Text.Trim()
        $type = $n.cmbType.Text.Trim()
        $safe = ($name -replace '\s+', '-')
        $n.Setting = $true
        try {
            if ($n.AutoId) {
                $n.txtIdentifier.Text = (@($n.txtPrefix.Text.Trim().TrimEnd('.'), $type, $safe) | Where-Object { $_ }) -join '.'
            }
            if ($n.AutoDesc) {
                $n.txtDescription.Text = if (-not $name) { '' } else {
                    switch ($type) {
                        'download' { "Downloads latest $name for Windows." }
                        'build'    { "Builds latest $name for Windows." }
                        'BMS'      { "Imports latest $name into BMS." }
                        default    { "$type recipe for $name." }
                    }
                }
            }
        } finally { $n.Setting = $false }
        & $n.SuggestParent
        & $n.FilterParents
        $ext = if ($n.rbPlist.IsChecked) { 'recipe' } else { 'recipe.yaml' }
        $n.FileName = (@($safe, $type) | Where-Object { $_ }) -join '.'
        $n.FileName = if ($n.FileName) { "$($n.FileName).$ext" } else { '' }
        $n.txtHint.Text = if ($n.FileName) { T "Dateiname-Vorschlag beim Speichern: $($n.FileName)" "Suggested file name when saving: $($n.FileName)" } else { T 'Name und Identifier sind Pflicht.' 'Name and Identifier are required.' }
    }
    $script:Nr.Update = $update
    $script:Nr.txtName.Add_TextChanged({ & $script:Nr.Update })
    $script:Nr.txtPrefix.Add_TextChanged({ & $script:Nr.Update })
    $script:Nr.cmbType.Add_SelectionChanged({ $script:Nr.Dlg.Dispatcher.BeginInvoke([Action] { & $script:Nr.Update }) | Out-Null })
    $script:Nr.cmbType.AddHandler([Windows.Controls.Primitives.TextBoxBase]::TextChangedEvent, [Windows.Controls.TextChangedEventHandler] { & $script:Nr.Update })
    $script:Nr.rbYaml.Add_Checked({ & $script:Nr.Update })
    $script:Nr.rbPlist.Add_Checked({ & $script:Nr.Update })
    $script:Nr.txtIdentifier.Add_TextChanged({ if (-not $script:Nr.Setting) { $script:Nr.AutoId = $false } })
    $script:Nr.txtDescription.Add_TextChanged({ if (-not $script:Nr.Setting) { $script:Nr.AutoDesc = $false } })
    $script:Nr.btnCreate.Add_Click({
        $n = $script:Nr
        if (-not $n.txtName.Text.Trim() -or -not $n.txtIdentifier.Text.Trim()) {
            [void][Windows.MessageBox]::Show($n.Dlg, (T 'Bitte Name und Identifier angeben.' 'Please enter Name and Identifier.'), $AppTitle, 'OK', 'Warning')
            return
        }
        $n.Dlg.DialogResult = $true
    })
    & $update
    $script:Nr.txtName.Focus() | Out-Null

    if (-not $d.ShowDialog()) { return }
    $n = $script:Nr
    $fmt = if ($n.rbPlist.IsChecked) { 'plist' } else { 'yaml' }
    $script:Settings.NewPrefix = $n.txtPrefix.Text.Trim()
    $script:Settings.NewMinVersion = $n.txtMinVersion.Text.Trim()
    $script:Settings.NewFormat = $fmt
    $text = New-RecipeText -Format $fmt -Name $n.txtName.Text.Trim() -Vendor $n.txtVendor.Text.Trim() `
        -Identifier $n.txtIdentifier.Text.Trim() -Description $n.txtDescription.Text.Trim() `
        -Parent $n.txtParent.Text.Trim() -MinVersion $n.txtMinVersion.Text.Trim()
    $script:Dirty = $false
    Set-NewRecipe $text $n.FileName
    Set-Status (T 'Neues Rezept angelegt – jetzt Processors einfügen, dann speichern (Strg+S).' 'New recipe created – now insert processors, then save (Ctrl+S).')
}

function Get-StepLabel($st) {
    $name = $st.Processor
    $short = $name
    $i = $name.LastIndexOf('/')
    if ($i -ge 0) { $short = $name.Substring($i + 1) + '  (' + $name.Substring(0, $i) + ')' }
    '{0,2}. {1}' -f ($st.Index + 1), $short
}

# SelectIndex: list index to select (0 = "at the beginning", n = after step n); MaxValue = last step
function Update-Steps([int]$SelectIndex = -1) {
    $text = $script:txtRecipe.Text
    $prev = $script:lstSteps.SelectedIndex
    $script:RefreshingSteps = $true
    try {
        $script:Layout = [AutoPkgInserter.RecipeEditor]::Analyze($text)
        $items = New-Object System.Collections.Generic.List[string]
        if ($script:Layout.Error) {
            $items.Add('⚠ ' + $script:Layout.Error)
        } else {
            $items.Add($(if ($script:Layout.Steps.Count) { T '⤒  (am Anfang einfügen)' '⤒  (insert at the beginning)' }
                         elseif ($script:Layout.HasProcess) { T '(leere Process-Liste)' '(empty Process list)' }
                         else { T '(keine Process-Liste – wird angelegt)' '(no Process list – will be created)' }))
            foreach ($st in $script:Layout.Steps) { $items.Add((Get-StepLabel $st)) }
        }
        $script:lstSteps.ItemsSource = $items
        if ($SelectIndex -eq [int]::MaxValue) { $SelectIndex = $items.Count - 1 }
        elseif ($SelectIndex -lt 0) { $SelectIndex = [Math]::Min([Math]::Max($prev, 0), $items.Count - 1) }
        $script:lstSteps.SelectedIndex = [Math]::Min($SelectIndex, $items.Count - 1)
        if ($script:lstSteps.SelectedItem) { $script:lstSteps.ScrollIntoView($script:lstSteps.SelectedItem) }
    } finally { $script:RefreshingSteps = $false }
}

function Get-Options {
    $o = New-Object AutoPkgInserter.SnippetOptions
    $o.OptionalMode = $script:cmbOptional.SelectedItem.Tag
    $o.AddComment = [bool]$script:chkComment.IsChecked
    $o
}

function Invoke-Plan($plan) {
    # Replace via SelectedText so that Ctrl+Z works
    $tb = $script:txtRecipe
    $tb.Select($plan.Offset, $plan.RemoveLength)
    $tb.SelectedText = $plan.Text
    $selStart = $plan.Offset + $plan.SelectStart
    $tb.Select($selStart, $plan.SelectLength)
    $line = $tb.GetLineIndexFromCharacterIndex($selStart)
    if ($line -ge 0) { $tb.ScrollToLine([Math]::Max(0, $line - 3)) }
    Update-Steps -SelectIndex ($plan.NewStepIndex + 1)
}

function Invoke-Insert {
    $proc = $script:gridProcs.SelectedItem
    if (-not $proc) { Set-Status (T 'Bitte zuerst einen Processor auswählen.' 'Please select a processor first.'); return }
    if (-not $script:RecipePathCurrent -and -not $script:txtRecipe.Text.Trim()) {
        Set-Status (T 'Bitte zuerst ein Rezept öffnen (oder Text in den Editor einfügen).' 'Please open a recipe first (or paste text into the editor).')
        return
    }
    $text = $script:txtRecipe.Text
    $lay = [AutoPkgInserter.RecipeEditor]::Analyze($text)
    if ($lay.Error) { [void](Show-Message $lay.Error 'Warning'); return }
    $after = $script:lstSteps.SelectedIndex - 1   # list index 0 = "am Anfang"
    if ($script:lstSteps.SelectedIndex -lt 0) { $after = $lay.Steps.Count - 1 }
    $plan = [AutoPkgInserter.RecipeEditor]::PlanInsert($text, $lay, $after, $proc, (Get-Options))
    Invoke-Plan $plan
    $req = @($proc.Inputs | Where-Object Required).Count
    Set-Status ((T "Eingefügt: $($proc.Identifier) als Schritt $($plan.NewStepIndex + 1)" "Inserted: $($proc.Identifier) as step $($plan.NewStepIndex + 1)") +
                $(if ($req) { T " – $req Pflicht-Argument(e) ausfüllen" " – fill in $req required argument(s)" } else { '' }))
}

function Get-SelectedStepIndex {
    $i = $script:lstSteps.SelectedIndex - 1
    if (-not $script:Layout -or $script:Layout.Error -or $i -lt 0 -or $i -ge $script:Layout.Steps.Count) { return -1 }
    $i
}

function Invoke-MoveStep([int]$dir) {
    $i = Get-SelectedStepIndex
    if ($i -lt 0) { return }
    $text = $script:txtRecipe.Text
    $lay = [AutoPkgInserter.RecipeEditor]::Analyze($text)
    $plan = [AutoPkgInserter.RecipeEditor]::PlanMove($text, $lay, $i, $dir)
    if ($plan) { Invoke-Plan $plan }
}

function Invoke-DeleteStep {
    $i = Get-SelectedStepIndex
    if ($i -lt 0) { return }
    $text = $script:txtRecipe.Text
    $lay = [AutoPkgInserter.RecipeEditor]::Analyze($text)
    $name = $lay.Steps[$i].Processor
    $plan = [AutoPkgInserter.RecipeEditor]::PlanDelete($text, $lay, $i)
    Invoke-Plan $plan
    Set-Status (T "Schritt entfernt: $name (Strg+Z im Editor macht es rückgängig)" "Step removed: $name (Ctrl+Z in the editor undoes it)")
}

# ------------------------------------------------------------------ sources dialog

function Show-SourcesDialog {
    $xaml = [IO.File]::ReadAllText((Join-Path $ScriptDir 'SourcesWindow.xaml'))
    $script:SrcDlg = [Windows.Markup.XamlReader]::Parse($xaml)
    Convert-UiLanguage $script:SrcDlg
    $script:SrcDlg.Owner = $script:Window
    $script:SrcTabs = $script:SrcDlg.FindName('tabSources')
    $script:SrcGrid = $script:SrcDlg.FindName('gridSources')
    $script:ExGrid = $script:SrcDlg.FindName('gridExamples')
    $script:SrcColl = New-Object 'System.Collections.ObjectModel.ObservableCollection[AutoPkgInserter.SourceDef]'
    $script:ExColl = New-Object 'System.Collections.ObjectModel.ObservableCollection[AutoPkgInserter.SourceDef]'
    foreach ($s in $script:Settings.Sources) { $script:SrcColl.Add($s.Clone()) }
    foreach ($s in $script:Settings.ExampleSources) { $script:ExColl.Add($s.Clone()) }
    $script:SrcGrid.ItemsSource = $script:SrcColl
    $script:ExGrid.ItemsSource = $script:ExColl
    # the buttons act on the visible tab
    $script:SrcIsEx = { $script:SrcTabs.SelectedIndex -eq 1 }

    $script:SrcDlg.FindName('btnAddFolder').Add_Click({
        try {
            $fb = New-Object Windows.Forms.FolderBrowserDialog
            if (& $script:SrcIsEx) {
                $fb.Description = T 'Ordner mit Rezepten (*.recipe, *.recipe.yaml) wählen, z.B. der eigene Rezept-Checkout' 'Choose a folder with recipes (*.recipe, *.recipe.yaml), e.g. your own recipe checkout'
                if ($fb.ShowDialog() -eq 'OK') { $script:ExColl.Add((New-Source ([IO.Path]::GetFileName($fb.SelectedPath)) '' $fb.SelectedPath '')) }
            } else {
                $fb.Description = T 'Ordner mit Processor-Dateien (*.py) wählen, z.B. ein lokaler Git-Checkout' 'Choose a folder with processor files (*.py), e.g. a local git checkout'
                if ($fb.ShowDialog() -eq 'OK') {
                    $prefix = [AutoPkgInserter.ProcessorScanner]::DetectPrefix($fb.SelectedPath)
                    $script:SrcColl.Add((New-Source ([IO.Path]::GetFileName($fb.SelectedPath)) $prefix $fb.SelectedPath ''))
                }
            }
        } catch { Show-Error $_ }
    })
    $script:SrcDlg.FindName('btnAddGitHub').Add_Click({
        if (& $script:SrcIsEx) {
            $script:ExColl.Add((New-Source (T 'Neue Rezept-Quelle' 'New recipe source') '' '' 'https://github.com/<owner>/<repo>/tree/<branch>'))
            $script:ExGrid.SelectedIndex = $script:ExColl.Count - 1
        } else {
            $script:SrcColl.Add((New-Source (T 'Neue GitHub-Quelle' 'New GitHub source') '' '' "https://github.com/<owner>/<repo>/tree/<branch>/<$(T 'ordner' 'folder')>"))
            $script:SrcGrid.SelectedIndex = $script:SrcColl.Count - 1
        }
    })
    $script:SrcDlg.FindName('btnRemove').Add_Click({
        $grid = if (& $script:SrcIsEx) { $script:ExGrid } else { $script:SrcGrid }
        $coll = if (& $script:SrcIsEx) { $script:ExColl } else { $script:SrcColl }
        $sel = $grid.SelectedItem
        if ($sel -is [AutoPkgInserter.SourceDef]) { [void]$coll.Remove($sel) }
    })
    $script:SrcDlg.FindName('btnDefaults').Add_Click({
        if (& $script:SrcIsEx) {
            $script:ExColl.Clear()
            foreach ($s in Get-DefaultExampleSources) { $script:ExColl.Add($s) }
        } else {
            $script:SrcColl.Clear()
            foreach ($s in Get-DefaultSources) { $script:SrcColl.Add($s) }
        }
    })
    $script:SrcDlg.FindName('btnOk').Add_Click({
        foreach ($g in $script:SrcGrid, $script:ExGrid) { [void]$g.CommitEdit(); [void]$g.CommitEdit() }
        $script:SrcDlg.DialogResult = $true
    })

    if ($script:SrcDlg.ShowDialog()) {
        $script:Settings.Sources = @($script:SrcColl | Where-Object { $_.Name -or $_.LocalPath -or $_.GitHubUrl })
        $script:Settings.ExampleSources = @($script:ExColl | Where-Object { $_.Name -or $_.LocalPath -or $_.GitHubUrl })
        Save-Settings
        $needSync = @(@($script:Settings.Sources) + @($script:Settings.ExampleSources) | Where-Object { $_ -and $_.Enabled -and $_.GitHubUrl -and (-not $_.LocalPath -or -not (Test-Path $_.LocalPath)) })
        if ($needSync.Count) { Sync-AllSources } else { Update-Catalog }
    }
}

# ------------------------------------------------------------------ build window

$script:Settings = Read-Settings
$script:Lang = if ($SmokeTestLanguage) { $SmokeTestLanguage } elseif ($script:Settings.Language -in 'de', 'en') { $script:Settings.Language } else { Get-DefaultLanguage }
[AutoPkgInserter.L]::En = ($script:Lang -eq 'en')
$script:Window = [Windows.Markup.XamlReader]::Parse([IO.File]::ReadAllText((Join-Path $ScriptDir 'MainWindow.xaml')))
Convert-UiLanguage $script:Window
$script:Window.Title = $AppTitle
foreach ($n in 'btnNew', 'mnuNew', 'mnuOpen', 'mnuSave', 'mnuSaveAs', 'mnuReload', 'mnuExit', 'mnuSync', 'mnuSources', 'mnuLangDe', 'mnuLangEn', 'btnOpen', 'btnSave', 'btnSaveAs', 'btnReload', 'btnSync', 'btnSources', 'cmbOptional', 'chkComment',
    'txtStatus', 'sbProgress', 'prgSync', 'txtCatalogInfo','cmbSourceFilter', 'txtSearch', 'gridProcs', 'txtIdent', 'txtWarn', 'txtDesc',
    'gridInputs', 'txtOutputs', 'btnSource', 'tabDetails', 'tabExamples', 'cmbExamples', 'btnExampleInsert', 'btnExampleView', 'txtExampleInfo', 'txtExample', 'lstSteps', 'btnInsert', 'btnUp', 'btnDown', 'btnDelete', 'txtFile', 'txtRecipe') {
    Set-Variable -Scope Script -Name $n -Value $script:Window.FindName($n)
}

foreach ($item in $cmbOptional.Items) { if ($item.Tag -eq $script:Settings.OptionalMode) { $cmbOptional.SelectedItem = $item } }
$chkComment.IsChecked = $script:Settings.AddComment
[AutoPkgInserter.SyntaxHighlightAdorner]::Attach($txtRecipe)
[AutoPkgInserter.SyntaxHighlightAdorner]::Attach($txtExample)
$mnuLangDe.IsChecked = ($script:Lang -eq 'de')
$mnuLangEn.IsChecked = ($script:Lang -eq 'en')

# The language is applied at start: save it and offer a restart (the open recipe is reopened).
function Set-UiLanguage([string]$lang) {
    $script:mnuLangDe.IsChecked = ($script:Lang -eq 'de')
    $script:mnuLangEn.IsChecked = ($script:Lang -eq 'en')
    if ($lang -eq $script:Lang) { return }
    $script:Settings.Language = $lang
    Save-Settings
    $msg = if ($lang -eq 'en') { "The language changes when the app is restarted.`n`nRestart now?" } else { "Die Sprache wechselt beim nächsten Start der App.`n`nJetzt neu starten?" }
    if ((Show-Message $msg 'Question' 'YesNo') -ne 'Yes') { return }
    if (-not (Confirm-Discard)) { return }
    $script:Dirty = $false
    $argList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$PSCommandPath`"")
    if ($script:RecipePathCurrent) { $argList += @('-RecipePath', "`"$script:RecipePathCurrent`"") }
    if ($DataDirOverride) { $argList += @('-DataDirOverride', "`"$DataDirOverride`"") }
    Start-Process powershell.exe -ArgumentList $argList -WindowStyle Hidden
    $script:Window.Close()
}

$debounce = New-Object Windows.Threading.DispatcherTimer
$debounce.Interval = [TimeSpan]::FromMilliseconds(400)
$debounce.Add_Tick({ $debounce.Stop(); try { Update-Steps } catch { } })

# --- events (every handler catches its own errors so the app never dies silently)
$btnOpen.Add_Click({
    try {
        $dlg = New-Object Microsoft.Win32.OpenFileDialog
        $dlg.Filter = (T 'AutoPkg-Rezepte' 'AutoPkg recipes') + ' (*.recipe;*.recipe.yaml;*.recipe.plist;*.yaml)|*.recipe;*.recipe.yaml;*.recipe.plist;*.yaml|' + (T 'Alle Dateien' 'All files') + ' (*.*)|*.*'
        if ($script:RecipePathCurrent) { $dlg.InitialDirectory = [IO.Path]::GetDirectoryName($script:RecipePathCurrent) }
        elseif ($script:Settings.LastDir -and (Test-Path $script:Settings.LastDir)) { $dlg.InitialDirectory = $script:Settings.LastDir }
        if ($dlg.ShowDialog($script:Window)) { Open-Recipe $dlg.FileName }
    } catch { Show-Error $_ }
})
$btnSave.Add_Click({ try { [void](Save-Recipe) } catch { Show-Error $_ } })
$btnSaveAs.Add_Click({ try { [void](Save-Recipe -As) } catch { Show-Error $_ } })
$btnReload.Add_Click({
    try {
        if (-not $script:RecipePathCurrent) { return }
        if ($script:Dirty -and (Show-Message (T 'Ungespeicherte Änderungen verwerfen und neu laden?' 'Discard unsaved changes and reload?') 'Question' 'YesNo') -ne 'Yes') { return }
        $script:Dirty = $false
        Open-Recipe $script:RecipePathCurrent
    } catch { Show-Error $_ }
})
$btnSync.Add_Click({ try { Sync-AllSources } catch { Show-Error $_ } })
$btnSources.Add_Click({ try { Show-SourcesDialog } catch { Show-Error $_ } })
$btnNew.Add_Click({ try { Show-NewRecipeDialog } catch { Show-Error $_ } })

# menu items reuse the toolbar buttons' handlers
function Invoke-ButtonClick($button) {
    $button.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
}
$mnuNew.Add_Click({ Invoke-ButtonClick $btnNew })
$mnuOpen.Add_Click({ Invoke-ButtonClick $btnOpen })
$mnuSave.Add_Click({ Invoke-ButtonClick $btnSave })
$mnuSaveAs.Add_Click({ Invoke-ButtonClick $btnSaveAs })
$mnuReload.Add_Click({ Invoke-ButtonClick $btnReload })
$mnuSync.Add_Click({ Invoke-ButtonClick $btnSync })
$mnuSources.Add_Click({ Invoke-ButtonClick $btnSources })
$mnuExit.Add_Click({ $Window.Close() })
$mnuLangDe.Add_Click({ try { Set-UiLanguage 'de' } catch { Show-Error $_ } })
$mnuLangEn.Add_Click({ try { Set-UiLanguage 'en' } catch { Show-Error $_ } })
$cmbOptional.Add_SelectionChanged({ if ($cmbOptional.SelectedItem) { $script:Settings.OptionalMode = $cmbOptional.SelectedItem.Tag } })
$chkComment.Add_Click({ $script:Settings.AddComment = [bool]$chkComment.IsChecked })

$txtSearch.Add_TextChanged({ Update-Filter })
$cmbSourceFilter.Add_SelectionChanged({ Update-Filter })
$txtSearch.Add_PreviewKeyDown({
    param($s, $e)
    if ($e.Key -eq 'Down') { $gridProcs.Focus() | Out-Null; $e.Handled = $true }
    elseif ($e.Key -eq 'Return') { try { Invoke-Insert } catch { Show-Error $_ }; $e.Handled = $true }
})
$gridProcs.Add_SelectionChanged({ Show-ProcDetails })
$gridProcs.Add_MouseDoubleClick({
    param($s, $e)
    # only rows, not the header / scrollbar
    $dep = $e.OriginalSource
    while ($dep -and -not ($dep -is [Windows.Controls.DataGridRow])) {
        if ($dep -is [Windows.Controls.Primitives.DataGridColumnHeader] -or $dep -is [Windows.Controls.Primitives.ScrollBar]) { return }
        $dep = [Windows.Media.VisualTreeHelper]::GetParent($dep)
    }
    if ($dep) { try { Invoke-Insert } catch { Show-Error $_ } }
})
$gridProcs.Add_PreviewKeyDown({
    param($s, $e)
    if ($e.Key -eq 'Return') { try { Invoke-Insert } catch { Show-Error $_ }; $e.Handled = $true }
})
$btnInsert.Add_Click({ try { Invoke-Insert } catch { Show-Error $_ } })
$cmbExamples.Add_SelectionChanged({ try { Show-Example } catch { Show-Error $_ } })
$btnExampleInsert.Add_Click({ try { Invoke-InsertExample } catch { Show-Error $_ } })
$btnExampleView.Add_Click({ try { Show-ExampleRecipe } catch { Show-Error $_ } })
$txtExample.Add_MouseDoubleClick({ try { Invoke-InsertExample } catch { Show-Error $_ } })
$btnUp.Add_Click({ try { Invoke-MoveStep -1 } catch { Show-Error $_ } })
$btnDown.Add_Click({ try { Invoke-MoveStep 1 } catch { Show-Error $_ } })
$btnDelete.Add_Click({ try { Invoke-DeleteStep } catch { Show-Error $_ } })
$btnSource.Add_Click({
    $p = $gridProcs.SelectedItem
    if ($p -and (Test-Path $p.FilePath)) { Start-Process notepad.exe -ArgumentList "`"$($p.FilePath)`"" }
})

$lstSteps.Add_SelectionChanged({
    if ($script:RefreshingSteps -or -not $script:Layout) { return }
    $i = $lstSteps.SelectedIndex - 1
    if ($i -ge 0 -and $i -lt $script:Layout.Steps.Count) {
        $st = $script:Layout.Steps[$i]
        $txtRecipe.ScrollToLine([Math]::Max(0, $st.Line - 1))
        $txtRecipe.CaretIndex = [Math]::Min($st.StartOffset, $txtRecipe.Text.Length)
    }
})

$txtRecipe.Add_TextChanged({
    if ($script:Loading) { return }
    if (-not $script:Dirty) { $script:Dirty = $true; Update-Title }
    $debounce.Stop(); $debounce.Start()
})

$dropHandler = {
    param($s, $e)
    if ($e.Data.GetDataPresent([Windows.DataFormats]::FileDrop)) {
        $files = $e.Data.GetData([Windows.DataFormats]::FileDrop)
        $e.Handled = $true
        try { Open-Recipe $files[0] } catch { Show-Error $_ }
    }
}
$dragOver = {
    param($s, $e)
    if ($e.Data.GetDataPresent([Windows.DataFormats]::FileDrop)) { $e.Effects = 'Copy'; $e.Handled = $true }
}
$Window.Add_Drop($dropHandler)
$txtRecipe.Add_PreviewDragOver($dragOver)
$txtRecipe.Add_PreviewDrop($dropHandler)

$Window.Add_PreviewKeyDown({
    param($s, $e)
    $ctrl = ([Windows.Input.Keyboard]::Modifiers -band [Windows.Input.ModifierKeys]::Control) -ne 0
    if ($ctrl -and $e.Key -eq 'S') { try { [void](Save-Recipe) } catch { Show-Error $_ }; $e.Handled = $true }
    elseif ($ctrl -and $e.Key -eq 'O') { Invoke-ButtonClick $btnOpen; $e.Handled = $true }
    elseif ($ctrl -and $e.Key -eq 'N') { Invoke-ButtonClick $btnNew; $e.Handled = $true }
    elseif ($ctrl -and $e.Key -eq 'F') { $txtSearch.Focus() | Out-Null; $txtSearch.SelectAll(); $e.Handled = $true }
})

$Window.Add_Closing({
    param($s, $e)
    if (-not (Confirm-Discard)) { $e.Cancel = $true; return }
    try { Save-Settings } catch { }
})

$Window.Add_ContentRendered({
    try {
        Update-Catalog
        $missing = @(@($script:Settings.Sources) + @($script:Settings.ExampleSources) | Where-Object { $_ -and $_.Enabled -and $_.GitHubUrl -and (-not $_.LocalPath -or -not (Test-Path $_.LocalPath)) })
        if ($missing.Count -and $SmokeTestProcessor) { Sync-AllSources }
        elseif ($missing.Count) {
            $r = Show-Message ((T "Diese Quellen sind noch nicht heruntergeladen:`n`n" "These sources have not been downloaded yet:`n`n") +
                (($missing | ForEach-Object { "• $($_.Name)  ($($_.GitHubUrl))" }) -join "`n") + (T "`n`nJetzt von GitHub laden?" "`n`nDownload them from GitHub now?")) 'Question' 'YesNo'
            if ($r -eq 'Yes') { Sync-AllSources }
        }
        if ($RecipePath) { Open-Recipe $RecipePath }
        Update-Title
        $txtSearch.Focus() | Out-Null
        if ($SmokeTestProcessor) { Invoke-SmokeTest }
    } catch {
        if ($SmokeTestProcessor) { "ERROR: $_" | Out-File (Join-Path $DataDir 'smoke.txt') -Encoding utf8; $Window.Close() } else { Show-Error $_ }
    }
})

function Invoke-SmokeTest {
    # Drives the real UI: search, select processor, insert after step 1, move up, save, close.
    $log = @()
    if ($SmokeTestNewRecipe) {
        # fill the real "Neues Rezept" dialog from a timer while it is shown modally
        $script:SmokeTimer = New-Object Windows.Threading.DispatcherTimer
        $script:SmokeTimer.Interval = [TimeSpan]::FromMilliseconds(500)
        $script:SmokeTimer.Add_Tick({
            $script:SmokeTimer.Stop()
            $n = $script:Nr
            if ($SmokeTestNewFormat -eq 'plist') { $n.rbPlist.IsChecked = $true } else { $n.rbYaml.IsChecked = $true }
            $n.txtName.Text = 'Test App'
            $n.txtVendor.Text = 'ACME & Co'
            $n.cmbType.Text = 'build'
            # ParentRecipe: automatic suggestion, list filter, click in the list, manual entry
            $n.txtName.Text = '7-Zip-MSI'
            $script:SmokeParent = "cur=$($n.CurrentId) first=$($n.Parents[0]) auto=$($n.txtParent.Text) list=$($n.lstParent.Items.Count)/$($n.Parents.Count) hint=$($n.txtParentHint.Text)"
            $n.txtName.Text = 'Test App'
            $n.txtParent.Text = 'firefox'
            $script:SmokeParent += " | filter(firefox)=$($n.lstParent.Items.Count)"
            $n.lstParent.SelectedIndex = 0
            $script:SmokeParent += " click=$($n.txtParent.Text)"
            $n.txtParent.Text = 'com.github.NickETH.recipes.download.Test-App'
            $script:SmokeDialogId = $n.txtIdentifier.Text
            $script:SmokeDialogFile = $n.FileName
            Invoke-ButtonClick $n.btnCreate
        })
        $script:SmokeTimer.Start()
        $script:Dirty = $false
        Invoke-ButtonClick $btnNew
        $log += "newId=$script:SmokeDialogId newFile=$script:SmokeDialogFile suggested=$script:SuggestedFileName"
        $log += "parent: $script:SmokeParent"
        $log += "parentInText=" + ($script:txtRecipe.Text -match 'ParentRecipe: com\.github\.NickETH\.recipes\.download\.Test-App')
        $log += "newSteps=$($script:Layout.Steps.Count) hasProcess=$($script:Layout.HasProcess) inline=$($script:Layout.InlineEmpty) title=$($Window.Title)"
        $script:RecipePathCurrent = $SmokeTestNewRecipe
    }
    $log += "sync=$($script:SyncReport -join ' | ')"
    $p = $script:SyncProgressLog
    if ($p.Count) { $log += "progress: $($p.Count) updates | " + ((@($p[0], $p[[int]($p.Count / 4)], $p[[int]($p.Count / 2)], $p[[int]($p.Count * 3 / 4)], $p[$p.Count - 1])) -join ' | ') }
    $log += "catalog=$($script:Catalog.Count)"
    $txtSearch.Text = $SmokeTestProcessor
    Update-Filter
    $log += "filtered=$($gridProcs.Items.Count) selected=$($gridProcs.SelectedItem.Identifier)"
    $log += "inputsShown=$(@($gridInputs.ItemsSource).Count)"
    $before = $script:Layout.Steps.Count
    $lstSteps.SelectedIndex = 1
    Invoke-Insert
    if ($SmokeTestNewRecipe) { $lstSteps.SelectedIndex = 1; Invoke-Insert }
    $log += "stepsBefore=$before stepsAfter=$($script:Layout.Steps.Count) selectedStep=$($lstSteps.SelectedIndex)"
    $log += "status=$($txtStatus.Text)"
    $log += "catalogInfo=$($txtCatalogInfo.Text)"
    $uses = $script:Examples.For($gridProcs.SelectedItem)
    $log += "examples=$($uses.Count) tab=$($tabExamples.Header) info=$($txtExampleInfo.Text)"
    $log += "inputStats=" + (($gridProcs.SelectedItem.Inputs | ForEach-Object { "$($_.Name):$($_.UsedText):$($_.ExampleValue)" }) -join ' ; ')
    if ($uses.Count) {
        $tabDetails.SelectedIndex = 1
        $cmbExamples.SelectedIndex = [Math]::Min(1, $uses.Count - 1)
        $b2 = $script:Layout.Steps.Count
        Invoke-InsertExample
        $log += "exampleInsert: $b2 -> $($script:Layout.Steps.Count) | $($txtStatus.Text)"
        Show-ExampleRecipe
        foreach ($w in @($Window.OwnedWindows)) { $log += "viewer=$($w.Title) | $($w.FindName('txtInfo').Text) | web=$($w.Tag.WebUrl)"; $w.Close() }
    }
    Invoke-MoveStep -1
    $log += "afterMove=" + (($script:Layout.Steps | ForEach-Object Processor) -join ',')
    $log += "saved=$(Save-Recipe)"
    $log += "title=$($Window.Title)"
    $log += "ui: menu=$($Window.Content.Children[0].Items[0].Header) insert=$($btnInsert.Content) col=$($gridInputs.Columns[4].Header) steps0=$($lstSteps.Items[0]) required=$($gridProcs.SelectedItem.Inputs[0].RequiredText) fg=$($txtRecipe.Foreground)"
    if ($SmokeTestScreenshot) {
        $tabDetails.SelectedIndex = 1
        $txtRecipe.ScrollToHome()
        $Window.UpdateLayout()
        [Windows.Forms.Application]::DoEvents()
        $Window.Dispatcher.Invoke([Action] { }, [Windows.Threading.DispatcherPriority]::ContextIdle)
        $rtb = New-Object Windows.Media.Imaging.RenderTargetBitmap ([int]$Window.ActualWidth), ([int]$Window.ActualHeight), 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
        $rtb.Render($Window)
        $enc = New-Object Windows.Media.Imaging.PngBitmapEncoder
        $enc.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($rtb))
        $fs = [IO.File]::Create($SmokeTestScreenshot)
        try { $enc.Save($fs) } finally { $fs.Close() }
    }
    $log | Out-File (Join-Path $DataDir 'smoke.txt') -Encoding utf8
    $Window.Close()
}

Update-Steps
[void]$Window.ShowDialog()
