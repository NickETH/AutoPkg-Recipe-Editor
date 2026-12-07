# Smoke tests for ProcessorTools.cs (no UI).
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File tests\Test-ProcessorTools.ps1 -CoreDir <autopkglib> -SharedDir <SharedProcessors> [-RecipeDir <recipes root>]
param(
    [Parameter(Mandatory)] [string]$CoreDir,
    [Parameter(Mandatory)] [string]$SharedDir,
    [string]$RecipeDir
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Add-Type -TypeDefinition ([IO.File]::ReadAllText((Join-Path $root 'ProcessorTools.cs'))) -Language CSharp -ReferencedAssemblies System.Xml

$fail = 0
function Assert($cond, $msg) { if ($cond) { Write-Host "  OK   $msg" } else { Write-Host "  FAIL $msg" -ForegroundColor Red; $script:fail++ } }

Write-Host '== Scan'
$prefix = [AutoPkgInserter.ProcessorScanner]::DetectPrefix($SharedDir)
Assert ($prefix -eq 'com.github.NickETH.recipes.SharedProcessors') "Prefix erkannt: $prefix"
$core = [AutoPkgInserter.ProcessorScanner]::ScanFolder($CoreDir, '', 'Core')
$shared = [AutoPkgInserter.ProcessorScanner]::ScanFolder($SharedDir, $prefix, 'Shared')
Write-Host "  Core: $($core.Count)  Shared: $($shared.Count)"
foreach ($p in @($core) + @($shared)) {
    if ($p.Warning) { Write-Host ("  WARN {0,-28} {1}" -f $p.Name, $p.Warning) -ForegroundColor Yellow }
}
$copier = $core | Where-Object Name -eq 'Copier'
Assert ($copier -and ($copier.Inputs | Where-Object { $_.Name -eq 'source_path' -and $_.Required })) 'Copier.source_path ist Pflicht'
$fdv = $shared | Where-Object Name -eq 'FileDateVersionSubst'
Assert ($fdv.Identifier -eq 'com.github.NickETH.recipes.SharedProcessors/FileDateVersionSubst') "Identifier $($fdv.Identifier)"
Assert ($fdv.Inputs.Count -eq 3) 'FileDateVersionSubst hat 3 Inputs'
Assert ($fdv.Description -like 'Search for date*') "Beschreibung: $($fdv.Description)"
$udp = $core | Where-Object Name -eq 'URLDownloaderPython'
Assert (($udp.Inputs | % Name) -contains 'url' -and ($udp.Inputs | % Name) -notcontains 'curl_opts') "URLDownloaderPython erbt von URLDownloader ($($udp.Inputs.Count) Inputs)"
$sts = $shared | Where-Object Name -eq 'SignToolSign'
Assert ($sts.Inputs.Count -gt 0) "SignToolSign mit Typ-Annotation ($($sts.Inputs.Count) Inputs)"

Write-Host '== YAML'
$yaml = @"
Description: Test
Identifier: com.example.test
Input:
  NAME: Foo

Process:
- Processor: StopProcessingIf
  Arguments:
    predicate: download_changed == False

# - Processor: Commented
  # Arguments:
    # x: 1

- Processor: EndOfCheckPhase
"@ -replace "`r`n", "`n"
$opt = New-Object AutoPkgInserter.SnippetOptions
$lay = [AutoPkgInserter.RecipeEditor]::Analyze($yaml)
Assert ($lay.IsYaml -and $lay.Steps.Count -eq 2) "2 Schritte erkannt ($($lay.Steps.Count))"
Assert ($lay.Steps[1].Processor -eq 'EndOfCheckPhase') 'Name Schritt 2'
$plan = [AutoPkgInserter.RecipeEditor]::PlanInsert($yaml, $lay, 0, $copier, $opt)
$out = [AutoPkgInserter.RecipeEditor]::ApplyPlan($yaml, $plan)
Write-Host $out
$lay2 = [AutoPkgInserter.RecipeEditor]::Analyze($out)
Assert ($lay2.Steps.Count -eq 3 -and $lay2.Steps[1].Processor -eq 'Copier') 'Copier als Schritt 2 eingefuegt'
Assert ($out.Substring($plan.Offset + $plan.SelectStart, $plan.SelectLength).StartsWith('- Processor: Copier')) 'Selektion zeigt auf Snippet'
$plan = [AutoPkgInserter.RecipeEditor]::PlanInsert($out, $lay2, -1, $fdv, $opt)
$out = [AutoPkgInserter.RecipeEditor]::ApplyPlan($out, $plan)
$lay3 = [AutoPkgInserter.RecipeEditor]::Analyze($out)
Assert ($lay3.Steps[0].Processor -eq $fdv.Identifier) 'Am Anfang eingefuegt'
$plan = [AutoPkgInserter.RecipeEditor]::PlanInsert($out, $lay3, $lay3.Steps.Count - 1, $copier, $opt)
$out = [AutoPkgInserter.RecipeEditor]::ApplyPlan($out, $plan)
Assert (([AutoPkgInserter.RecipeEditor]::Analyze($out)).Steps.Count -eq 5) 'Am Ende eingefuegt (EOF ohne Newline)'

$l = [AutoPkgInserter.RecipeEditor]::Analyze($out)
$names = { param($t) ([AutoPkgInserter.RecipeEditor]::Analyze($t)).Steps | ForEach-Object Processor }
$mv = [AutoPkgInserter.RecipeEditor]::ApplyPlan($out, [AutoPkgInserter.RecipeEditor]::PlanMove($out, $l, 1, -1))
Assert ((& $names $mv)[0] -eq 'StopProcessingIf' -and (& $names $mv)[1] -eq $fdv.Identifier) "Schritt 2 nach oben: $((& $names $mv) -join ',')"
$last = $l.Steps.Count - 1
$mv2 = [AutoPkgInserter.RecipeEditor]::ApplyPlan($out, [AutoPkgInserter.RecipeEditor]::PlanMove($out, $l, $last, -1))
Assert ((& $names $mv2)[$last - 1] -eq 'Copier' -and (& $names $mv2)[$last] -eq 'EndOfCheckPhase' -and $mv2.Length -eq $out.Length) "Letzten Schritt (EOF) nach oben: $((& $names $mv2) -join ',')"
$dl = [AutoPkgInserter.RecipeEditor]::ApplyPlan($out, [AutoPkgInserter.RecipeEditor]::PlanDelete($out, $l, $last))
Assert ((& $names $dl).Count -eq $l.Steps.Count - 1 -and -not $dl.EndsWith("`n`n")) 'Letzten Schritt loeschen'
$dl = [AutoPkgInserter.RecipeEditor]::ApplyPlan($out, [AutoPkgInserter.RecipeEditor]::PlanDelete($out, $l, 1))
Assert ((& $names $dl) -notcontains 'StopProcessingIf' -and $dl -notmatch "`n`n`n") 'Mittleren Schritt loeschen (keine doppelten Leerzeilen)'

# commented-out optional args belong to their step (move/delete/insert-after keep them together)
$two = "Process:`n- Processor: A`n  Arguments:`n    x: ''`n    # opt: ''`n`n# - Processor: Old`n  # Arguments:`n`n- Processor: B`n"
$l = [AutoPkgInserter.RecipeEditor]::Analyze($two)
$mv = [AutoPkgInserter.RecipeEditor]::ApplyPlan($two, [AutoPkgInserter.RecipeEditor]::PlanMove($two, $l, 0, 1))
Assert ($mv -eq "Process:`n- Processor: B`n`n# - Processor: Old`n  # Arguments:`n`n- Processor: A`n  Arguments:`n    x: ''`n    # opt: ''`n") 'Kommentierte Optionen wandern mit dem Schritt'
$ins = [AutoPkgInserter.RecipeEditor]::ApplyPlan($two, [AutoPkgInserter.RecipeEditor]::PlanInsert($two, $l, 0, $copier, $opt))
Assert ($ins.IndexOf("# opt: ''") -lt $ins.IndexOf('- Processor: Copier') -and $ins.IndexOf('- Processor: Copier') -lt $ins.IndexOf('# - Processor: Old')) 'Einfuegen nach Schritt mit kommentierten Optionen'

foreach ($c in @(@('Test App', 'Test App'), @('ACME & Co', 'ACME & Co'), @('1.3.1', '1.3.1'), @('1.3', "'1.3'"), @('2', "'2'"),
                 @('%NAME%', "'%NAME%'"), @('a: b', "'a: b'"), @('yes', "'yes'"), @('-x64', "'-x64'"), @('2024-01-02', "'2024-01-02'"), @("it's", "it's"))) {
    $r = [AutoPkgInserter.RecipeEditor]::YamlScalar($c[0])
    Assert ($r -eq $c[1]) "YamlScalar($($c[0])) = $r"
}

$empty = "Identifier: x`nProcess: []`n"
$l = [AutoPkgInserter.RecipeEditor]::Analyze($empty)
$o = [AutoPkgInserter.RecipeEditor]::ApplyPlan($empty, [AutoPkgInserter.RecipeEditor]::PlanInsert($empty, $l, -1, $copier, $opt))
Assert (([AutoPkgInserter.RecipeEditor]::Analyze($o)).Steps.Count -eq 1) 'Process: [] gefuellt'
Write-Host $o

Write-Host '== Plist'
$plistPath = Join-Path $SharedDir 'SharedProcessors.recipe'
$pl = [IO.File]::ReadAllText($plistPath)
$l = [AutoPkgInserter.RecipeEditor]::Analyze($pl)
Assert (-not $l.IsYaml -and $l.InlineEmpty) 'Plist <array/> erkannt'
$o = [AutoPkgInserter.RecipeEditor]::ApplyPlan($pl, [AutoPkgInserter.RecipeEditor]::PlanInsert($pl, $l, -1, $copier, $opt))
$l = [AutoPkgInserter.RecipeEditor]::Analyze($o)
$o = [AutoPkgInserter.RecipeEditor]::ApplyPlan($o, [AutoPkgInserter.RecipeEditor]::PlanInsert($o, $l, 0, $fdv, $opt))
$l = [AutoPkgInserter.RecipeEditor]::Analyze($o)
$o = [AutoPkgInserter.RecipeEditor]::ApplyPlan($o, [AutoPkgInserter.RecipeEditor]::PlanInsert($o, $l, -1, $fdv, $opt))
$l = [AutoPkgInserter.RecipeEditor]::Analyze($o)
Write-Host $o
Assert ($l.Steps.Count -eq 3 -and $l.Steps[1].Processor -eq 'Copier') "Plist 3 Schritte ($(($l.Steps | % Processor) -join ', '))"
$xs = New-Object Xml.XmlReaderSettings; $xs.DtdProcessing = 'Ignore'; $xs.XmlResolver = $null
try { $r = [Xml.XmlReader]::Create((New-Object IO.StringReader $o), $xs); while ($r.Read()) {}; Assert $true 'Plist ist wohlgeformtes XML' } catch { Assert $false "Plist XML: $_" }

if ($RecipeDir) {
    Write-Host '== Alle Rezepte analysieren + einfuegen'
    $n = 0; $bad = 0
    Get-ChildItem $RecipeDir -Recurse -File | Where-Object { $_.Name -match '\.recipe(\.yaml|\.plist)?$' } | ForEach-Object {
        $t = [IO.File]::ReadAllText($_.FullName); $n++
        $l = [AutoPkgInserter.RecipeEditor]::Analyze($t)
        if ($l.Error) { $bad++; Write-Host "  ERR $($_.Name): $($l.Error)" -ForegroundColor Red; return }
        $o = [AutoPkgInserter.RecipeEditor]::ApplyPlan($t, [AutoPkgInserter.RecipeEditor]::PlanInsert($t, $l, $l.Steps.Count - 1, $copier, $opt))
        $l2 = [AutoPkgInserter.RecipeEditor]::Analyze($o)
        if ($l2.Steps.Count -ne $l.Steps.Count + 1 -or $l2.Steps[$l2.Steps.Count - 1].Processor -ne 'Copier') { $bad++; Write-Host "  BAD $($_.FullName) $($l.Steps.Count) -> $($l2.Steps.Count)" -ForegroundColor Red }
    }
    Assert ($bad -eq 0) "$n Rezepte, $bad Probleme"
}

Write-Host '== Beispiele: YAML-Leser'
$y = @"
- Processor: Foo
  Comment: "a\tb"
  Arguments:
    # comment
    s: 'it''s'   # trailing comment
    n: 42
    b: false
    e: ''
    url: https://x/y#frag
    l:
    - one
    - k: v
      k2: [a, 'b c']
    nested:
      inner: {}
    block: |
      line1

      line2
    last: x
"@
$v = [AutoPkgInserter.MiniYaml]::Parse($y)[0]
$a = $v.Get('Arguments')
Assert ($v.Get('Comment') -eq "a`tb") 'Doppelt quotiert mit Escape'
Assert ($a.Get('s') -eq "it's" -and $a.Get('n') -eq 42 -and $a.Get('b') -eq $false -and $a.Get('e') -eq '') 'Skalare'
Assert ($a.Get('url') -eq 'https://x/y#frag') '# ohne Leerzeichen ist kein Kommentar'
Assert ($a.Get('l').Count -eq 2 -and $a.Get('l')[1].Get('k2')[1] -eq 'b c') 'Listen und Flow-Listen'
Assert ($a.Get('nested').Get('inner').Count -eq 0) 'Leeres {}'
Assert ($a.Get('block') -eq "line1`n`nline2`n" -and $a.Get('last') -eq 'x') "Block-Skalar ($($a.Get('block')))"

if ($RecipeDir) {
    Write-Host '== Beispiele: Index + Umwandlung YAML <-> Plist'
    $ix = New-Object AutoPkgInserter.ExampleIndex
    $ix.AddFolder($RecipeDir, 'Test', 'https://github.com/o/r/blob/master/')
    $ix.Finish()
    [AutoPkgInserter.ProcInfo[]]$allProcs = @($core) + @($shared)
    $ix.ApplyStats($allProcs)
    Assert ($ix.UseCount -gt 0 -and $ix.Errors.Count -eq 0) "$($ix.UseCount) Verwendungen in $($ix.RecipeCount) Rezepten"
    $ud = $allProcs | Where-Object Name -eq 'URLDownloader'
    Assert ($ud.ExampleCount -gt 0 -and ($ud.Inputs | Where-Object Name -eq 'filename').UsedCount -gt 0) "URLDownloader: $($ud.ExampleCount) Beispiele"
    $ts = $allProcs | Where-Object Name -eq 'TextSubstituer'
    if ($ts) { Assert ($ix.For($ts).Count -gt 0) 'TextSubstituer findet Beispiele mit anderem Prefix' }
    function Canon($v) {
        if ($null -eq $v) { return 's:' }
        if ($v -is [AutoPkgInserter.PyDict]) { return '{' + (($v | Sort-Object Key | ForEach-Object { "$($_.Key)=$(Canon $_.Value)" }) -join ',') + '}' }
        if ($v -is [string]) { return "s:$v" }
        if ($v -is [Collections.IList]) { return '[' + (($v | ForEach-Object { Canon $_ }) -join ',') + ']' }
        "$($v.GetType().Name):$v"
    }
    $plistRecipe = "<?xml version=`"1.0`"?>`n<plist version=`"1.0`">`n<dict>`n`t<key>Process</key>`n`t<array>`n`t</array>`n</dict>`n</plist>`n"
    $yamlRecipe = "Identifier: x`nProcess:`n- Processor: EndOfCheckPhase`n"
    $pl = [AutoPkgInserter.RecipeEditor]::Analyze($plistRecipe)
    $yl = [AutoPkgInserter.RecipeEditor]::Analyze($yamlRecipe)
    $n = 0; $bad = 0
    foreach ($p in $allProcs) {
        foreach ($u in $ix.For($p)) {
            $n++
            if (-not $u.Step) { $bad++; Write-Host "  NOPARSE $($u.RelPath) #$($u.StepIndex + 1)" -ForegroundColor Red; continue }
            $o = [AutoPkgInserter.RecipeEditor]::ApplyPlan($plistRecipe, [AutoPkgInserter.RecipeEditor]::PlanInsertExample($plistRecipe, $pl, -1, $u))
            $ok = ([AutoPkgInserter.RecipeEditor]::Analyze($o)).Steps.Count -eq 1
            try { [xml]$o | Out-Null } catch { $ok = $false }
            $pu = New-Object AutoPkgInserter.ExampleUse
            $pu.IsYaml = $false; $pu.IndentUnit = "`t"
            $pu.Snippet = [AutoPkgInserter.RecipeEditor]::BuildExampleSnippet($u, $pl)
            $pu.Step = [AutoPkgInserter.PlistReader]::ParseFragment($pu.Snippet)
            $back = [AutoPkgInserter.MiniYaml]::Parse([AutoPkgInserter.RecipeEditor]::BuildExampleSnippet($pu, $yl))[0]
            $o2 = [AutoPkgInserter.RecipeEditor]::ApplyPlan($yamlRecipe, [AutoPkgInserter.RecipeEditor]::PlanInsertExample($yamlRecipe, $yl, 0, $u))
            $ok = $ok -and ([AutoPkgInserter.RecipeEditor]::Analyze($o2)).Steps.Count -eq 2 -and (Canon $u.Step) -ceq (Canon $back)
            if (-not $ok) { $bad++; Write-Host "  BAD $($u.RelPath) #$($u.StepIndex + 1)" -ForegroundColor Red }
        }
    }
    Assert ($bad -eq 0) "$n Beispiele YAML->Plist->YAML verlustfrei, $bad Probleme"
}

Write-Host '== Syntax-Highlighting'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml
$wpfRefs = @([Windows.Window].Assembly.Location, [Windows.Media.Brush].Assembly.Location, [Windows.DependencyObject].Assembly.Location, [System.Xaml.XamlReader].Assembly.Location)
Add-Type -TypeDefinition ([IO.File]::ReadAllText((Join-Path $root 'CodeHighlighter.cs'))) -Language CSharp -ReferencedAssemblies $wpfRefs
function Get-Kinds([string]$t) {
    $k = [AutoPkgInserter.SyntaxTokenizer]::Tokenize($t)
    -join ($k | ForEach-Object { [char]([int]$_ + [int][char]'a') })   # a=Text b=Key c=Str d=Num e=Comment f=Var g=Punct h=Proc i=Tag
}
$t = "Input:`n  NAME: '%NAME%x' # c`n  - Processor: Copier`n    n: 12`n    t: |`n      a: b`nX: y"
$k = Get-Kinds $t
Assert ($k.Substring(0, 6) -ceq 'bbbbbg') 'YAML: Schlüssel + Doppelpunkt'
Assert ($k.Substring($t.IndexOf("'%"), 9) -ceq 'cffffffcc') 'YAML: String mit %VAR%'
Assert ($k[$t.IndexOf('# c')] -ceq 'e') 'YAML: Kommentar'
Assert ($k.Substring($t.IndexOf('Copier'), 6) -ceq 'hhhhhh') 'YAML: Processor-Name'
Assert ($k[$t.IndexOf('12')] -ceq 'd') 'YAML: Zahl'
Assert ($k.Substring($t.IndexOf('a: b'), 4) -ceq 'cccc') 'YAML: Block-Scalar ist String'
Assert ($k[$t.IndexOf('X:')] -ceq 'b') 'YAML: nach Block-Scalar wieder Schlüssel'
$x = "<dict>`n`t<key>Processor</key>`n`t<string>Copier</string>`n`t<key>a</key><string>x &amp; %V%</string><true/><!-- c -->`n</dict>"
$k = Get-Kinds $x
Assert ($k.Substring($x.IndexOf('Processor'), 9) -ceq 'bbbbbbbbb') 'Plist: key'
Assert ($k.Substring($x.IndexOf('Copier'), 6) -ceq 'hhhhhh') 'Plist: Processor-Name'
Assert ($k.Substring($x.IndexOf('%V%'), 3) -ceq 'fff' -and $k[$x.IndexOf('&amp;')] -ceq 'k') 'Plist: %VAR% und Entity'
Assert ($k[$x.IndexOf('true')] -ceq 'd' -and $k[$x.IndexOf('<!--')] -ceq 'e') 'Plist: <true/> und Kommentar'
if ($RecipeDir) {
    $err = 0; $files = @(Get-ChildItem $RecipeDir -Recurse -File | Where-Object { [AutoPkgInserter.ExampleIndex]::IsRecipeFile($_.Name) })
    foreach ($f in $files) { try { [void][AutoPkgInserter.SyntaxTokenizer]::Tokenize([IO.File]::ReadAllText($f.FullName)) } catch { $err++ } }
    Assert ($err -eq 0) "$($files.Count) Rezepte ohne Fehler eingefärbt"
}

Write-Host ''
if ($fail) { Write-Host "$fail Test(s) fehlgeschlagen" -ForegroundColor Red; exit 1 } else { Write-Host 'Alle Tests OK' -ForegroundColor Green }
