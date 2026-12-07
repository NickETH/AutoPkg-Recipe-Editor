# UI language (German / English). Dot-sourced by AutoPkgRecipeEditor.ps1.
#  * Texts in code:  T 'deutscher Text' 'English text'
#  * Texts in XAML:  written in German; Convert-UiLanguage translates them with the table below.

$script:Lang = 'de'

function T([string]$de, [string]$en) {
    if ($script:Lang -eq 'en') { $en } else { $de }
}

function Get-DefaultLanguage {
    if ([Globalization.CultureInfo]::CurrentUICulture.TwoLetterISOLanguageName -eq 'de') { 'de' } else { 'en' }
}

# German XAML text -> English (whitespace is normalised before the lookup)
$script:XamlEn = @{
    # main window: menu and toolbar
    '_Datei' = '_File'
    '_Neues Rezept…' = '_New recipe…'
    'Rezept ö_ffnen…' = '_Open recipe…'
    '_Speichern' = '_Save'
    'Speichern _unter…' = 'Save _as…'
    'Neu _laden' = '_Reload'
    '_Beenden' = 'E_xit'
    'Strg+N' = 'Ctrl+N'
    'Strg+O' = 'Ctrl+O'
    'Strg+S' = 'Ctrl+S'
    'Processors und Beispiele von _GitHub aktualisieren' = 'Update processors and examples from _GitHub'
    '_Quellen…' = '_Sources…'
    'Neues Rezept…' = 'New recipe…'
    'Neues Rezept anlegen (Strg+N)' = 'Create a new recipe (Ctrl+N)'
    'Rezept öffnen…' = 'Open recipe…'
    'Rezept öffnen (Strg+O) – oder Datei ins Fenster ziehen' = 'Open a recipe (Ctrl+O) – or drop a file onto the window'
    'Speichern' = 'Save'
    'Speichern (Strg+S)' = 'Save (Ctrl+S)'
    'Speichern unter…' = 'Save as…'
    'Neu laden' = 'Reload'
    'Rezept von der Festplatte neu laden' = 'Reload the recipe from disk'
    'Von GitHub aktualisieren' = 'Update from GitHub'
    'Lädt Processors und Beispiel-Rezepte aller Quellen mit GitHub-URL neu herunter' = 'Downloads the processors and example recipes of all sources with a GitHub URL again'
    'Quellen…' = 'Sources…'
    'Optionale Argumente:' = 'Optional arguments:'
    'weglassen' = 'omit'
    'als Kommentar' = 'as comment'
    'einfügen' = 'include'
    'Comment-Zeile' = 'Comment line'
    'Bereit' = 'Ready'
    # main window: processor list and details
    'Suche:' = 'Search:'
    'Name, Beschreibung oder Argumentname (mehrere Wörter = UND)' = 'Name, description or argument name (several words = AND)'
    'Pflicht/Alle' = 'Required/All'
    'Bsp.' = 'Ex.'
    'Anzahl Verwendungen in den Beispiel-Rezepten (Spalte anklicken zum Sortieren)' = 'Number of uses in the example recipes (click the column to sort)'
    'Quelle' = 'Source'
    'Argumente' = 'Arguments'
    'Pflicht' = 'Required'
    'Genutzt' = 'Used'
    'In wie vielen Beispiel-Rezepten das Argument gesetzt ist' = 'In how many example recipes the argument is set'
    'Typischer Wert' = 'Typical value'
    'Häufigster Wert in den Beispiel-Rezepten' = 'Most common value in the example recipes'
    'Beschreibung' = 'Description'
    'Beispiele' = 'Examples'
    'Rezept…' = 'Recipe…'
    'Ganzes Rezept anzeigen (mit Link auf GitHub und »Als Vorlage verwenden«)' = 'Show the whole recipe (with a GitHub link and »Use as template«)'
    'Beispiel einfügen ▶' = 'Insert example ▶'
    'Diesen Schritt mit allen Werten nach dem markierten Schritt einfügen' = 'Insert this step with all its values after the selected step'
    'Verwendungen in echten Rezepten – die typischste zuerst' = 'Uses in real recipes – the most typical first'
    'Quelltext' = 'Source code'
    'Processor-Quelltext im Editor anzeigen' = 'Open the processor source code in Notepad'
    # main window: steps and editor
    'Process-Schritte' = 'Process steps'
    'Der neue Schritt wird NACH dem markierten Schritt eingefügt.' = 'The new step is inserted AFTER the selected step.'
    'Einfügen ▶' = 'Insert ▶'
    'Markierten Processor einfügen (auch: Doppelklick oder Enter in der Liste)' = 'Insert the selected processor (also: double-click or Enter in the list)'
    'Markierten Schritt nach oben verschieben' = 'Move the selected step up'
    'Markierten Schritt nach unten verschieben' = 'Move the selected step down'
    'Entfernen' = 'Remove'
    'Markierten Schritt aus dem Rezept entfernen' = 'Remove the selected step from the recipe'
    'Kein Rezept geöffnet – »Neues Rezept…«, »Rezept öffnen…« oder eine .recipe/.recipe.yaml-Datei hierher ziehen' = 'No recipe open – »New recipe…«, »Open recipe…« or drop a .recipe/.recipe.yaml file here'
    # sources dialog
    'Quellen' = 'Sources'
    'Abbrechen' = 'Cancel'
    'Lokalen Ordner hinzufügen…' = 'Add local folder…'
    'GitHub-Quelle hinzufügen' = 'Add GitHub source'
    'Standard wiederherstellen' = 'Restore defaults'
    'Aktiv' = 'Active'
    'Lokaler Ordner (leer = App-Cache)' = 'Local folder (empty = app cache)'
    'GitHub-URL (optional)' = 'GitHub URL (optional)'
    'Beispiel-Rezepte' = 'Example recipes'
    'Jede Quelle ist ein Ordner mit Processor-Dateien (*.py). »Prefix« wird dem Processor-Namen vorangestellt (z.B. com.github.NickETH.recipes.SharedProcessors) – leer lassen für AutoPkg-Core-Processors oder für automatische Erkennung über ein Stub-Rezept im Ordner. Quellen mit GitHub-URL werden per »Von GitHub aktualisieren« in den App-Cache geladen; eigene lokale Ordner (z.B. ein Git-Checkout) werden dabei nie überschrieben.' =
        'Each source is a folder with processor files (*.py). »Prefix« is put in front of the processor name (e.g. com.github.NickETH.recipes.SharedProcessors) – leave it empty for AutoPkg core processors or for automatic detection from a stub recipe in the folder. Sources with a GitHub URL are downloaded into the app cache by »Update from GitHub«; your own local folders (e.g. a git checkout) are never overwritten.'
    'Ordner mit echten Rezepten (*.recipe, *.recipe.yaml, auch in Unterordnern). Daraus zeigt die App pro Processor die Verwendungen als Beispiele. Ein ganzes Repo: https://github.com/<owner>/<repo>/tree/<branch> (optional mit /<ordner>). Am besten auch den eigenen lokalen Rezept-Checkout hinzufügen.' =
        'Folders with real recipes (*.recipe, *.recipe.yaml, also in subfolders). From these the app shows the uses of each processor as examples. A whole repo: https://github.com/<owner>/<repo>/tree/<branch> (optionally with /<folder>). Best add your own local recipe checkout as well.'
    # example viewer
    'Beispiel-Rezept' = 'Example recipe'
    'Schließen' = 'Close'
    'Als Vorlage für neues Rezept' = 'Use as template for a new recipe'
    'Öffnet eine ungespeicherte Kopie dieses Rezepts im Editor – danach Identifier, NAME usw. anpassen' = 'Opens an unsaved copy of this recipe in the editor – then adjust Identifier, NAME etc.'
    'Auf GitHub öffnen' = 'Open on GitHub'
    'Der verwendete Schritt ist markiert.' = 'The step in question is highlighted.'
    # new recipe dialog
    'Neues Rezept' = 'New recipe'
    'Wird als Input-Variable NAME eingetragen, z.B. 7-Zip' = 'Set as input variable NAME, e.g. 7-Zip'
    'Hersteller (VENDOR):' = 'Vendor (VENDOR):'
    'Optional – leer lassen, um VENDOR wegzulassen' = 'Optional – leave empty to omit VENDOR'
    'Rezept-Typ:' = 'Recipe type:'
    'Identifier-Prefix:' = 'Identifier prefix:'
    'Wird aus Prefix, Typ und Name vorgeschlagen; kann frei überschrieben werden' = 'Suggested from prefix, type and name; can be overwritten freely'
    'Beschreibung:' = 'Description:'
    'Kein ParentRecipe' = 'No ParentRecipe'
    'Optional – Identifier des Eltern-Rezepts. Tippen filtert die Liste darunter, Klick übernimmt.' = 'Optional – identifier of the parent recipe. Typing filters the list below, a click takes it over.'
    'Bekannte Rezepte (geöffnetes Rezept und Beispiel-Rezepte) – Klick übernimmt den Identifier' = 'Known recipes (open recipe and example recipes) – a click takes over the identifier'
    'Anlegen' = 'Create'
}

function Get-XamlTranslation($value) {
    if ($script:Lang -ne 'en' -or -not ($value -is [string])) { return $null }
    $key = ($value -replace '\s+', ' ').Trim()
    if ($script:XamlEn.ContainsKey($key)) { $script:XamlEn[$key] } else { $null }
}

# Translates the static texts of a window that was loaded from XAML (call before it is shown).
function Convert-UiLanguage($root) {
    if ($script:Lang -ne 'en') { return }
    $todo = New-Object System.Collections.Stack
    $todo.Push($root)
    while ($todo.Count) {
        $o = $todo.Pop()
        if ($o -is [Windows.Window]) { $t = Get-XamlTranslation $o.Title; if ($t) { $o.Title = $t } }
        if ($o -is [Windows.Controls.HeaderedItemsControl] -or $o -is [Windows.Controls.HeaderedContentControl]) {
            $t = Get-XamlTranslation $o.Header; if ($t) { $o.Header = $t }
        }
        if ($o -is [Windows.Controls.MenuItem]) { $t = Get-XamlTranslation $o.InputGestureText; if ($t) { $o.InputGestureText = $t } }
        if ($o -is [Windows.Controls.ContentControl] -and -not ($o -is [Windows.Window])) {
            $t = Get-XamlTranslation $o.Content; if ($t) { $o.Content = $t }
        }
        if ($o -is [Windows.Controls.TextBlock]) { $t = Get-XamlTranslation $o.Text; if ($t) { $o.Text = $t } }
        if ($o -is [Windows.FrameworkElement]) { $t = Get-XamlTranslation $o.ToolTip; if ($t) { $o.ToolTip = $t } }
        if ($o -is [Windows.Controls.DataGrid]) {
            foreach ($c in $o.Columns) {
                $t = Get-XamlTranslation $c.Header; if ($t) { $c.Header = $t }
                if ($c.HeaderStyle) {
                    foreach ($set in @($c.HeaderStyle.Setters)) {
                        if ($set.Property -eq [Windows.FrameworkElement]::ToolTipProperty) {
                            $t = Get-XamlTranslation $set.Value
                            if ($t) {
                                $st = New-Object Windows.Style ([Windows.Controls.Primitives.DataGridColumnHeader]), $c.HeaderStyle
                                $st.Setters.Add((New-Object Windows.Setter ([Windows.FrameworkElement]::ToolTipProperty), $t))
                                $c.HeaderStyle = $st
                            }
                        }
                    }
                }
            }
        }
        if ($o -is [Windows.DependencyObject]) {
            foreach ($child in [Windows.LogicalTreeHelper]::GetChildren($o)) { if ($child -is [Windows.DependencyObject]) { $todo.Push($child) } }
        }
    }
}
