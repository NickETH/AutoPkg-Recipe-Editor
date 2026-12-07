# AutoPkg Recipe Editor

*Deutsch | [English](README.en.md)*

Windows-Desktop-App (WPF/PowerShell 5.1, keine Installation, kein Python nötig) zum Bearbeiten von
AutoPkg-Rezepten: Processors werden mit einem Klick eingefügt, mit Beispielen aus echten Rezepten.
Editor und Rezept-Anzeige mit Syntax-Highlighting für YAML und Plist. Oberfläche auf Deutsch und Englisch.

## Start

Doppelklick auf **`Start.cmd`** (oder ein Rezept auf `Start.cmd` ziehen).
Beim ersten Start werden die Processor-Quellen und die Beispiel-Rezepte von GitHub geladen:

| Quelle | GitHub | Identifier im Rezept |
|---|---|---|
| AutoPkg Core | `NickETH/autopkg` @ `win` / `Code/autopkglib` | `Copier` |
| NickETH Shared | `autopkg/NickETH-recipes` @ `master` / `SharedProcessors` | `com.github.NickETH.recipes.SharedProcessors/FileDateVersionSubst` |
| Beispiele: NickETH-recipes | `autopkg/NickETH-recipes` @ `master` (alle Rezepte) | – |

Cache und Einstellungen liegen in `%LOCALAPPDATA%\AutoPkgRecipeEditor` (ein vorhandener Ordner
`AutoPkgProcessorInserter` vom früheren App-Namen wird beim ersten Start übernommen).

**Sprache / Language:** Menü **Sprache / Language → Deutsch / English**, wirkt nach einem Neustart
(die App bietet ihn an und öffnet das Rezept wieder). Standard ist die Sprache von Windows.

**Syntax-Highlighting** im Editor, in der Beispiel-Anzeige und im Rezept-Fenster: Schlüssel, Strings,
Zahlen/Booleans, Kommentare, `%VARIABLEN%` und Processor-Namen in eigenen Farben; bei Plist zusätzlich
Tags, `<key>`-Inhalte und Entities. Das Format wird am Text erkannt (beginnt mit `<` = Plist).

## Bedienung

1. **Rezept öffnen…** (oder `.recipe.yaml` / `.recipe` ins Fenster ziehen) – oder
   **Datei → Neues Rezept…** (`Strg+N`): Format (YAML/Plist), Name, Hersteller, Typ
   (download/build/BMS/…), Identifier-Prefix, Beschreibung, ParentRecipe und MinimumVersion angeben.
   Identifier (`<prefix>.<typ>.<Name>`), Beschreibung und Dateiname (`<Name>.<typ>.recipe.yaml`)
   werden vorgeschlagen; Prefix, MinimumVersion und Format merkt sich die App.
   ParentRecipe: Die Liste darunter zeigt alle bekannten Rezepte (das geöffnete und alle Beispiel-Rezepte);
   Tippen filtert, Klick übernimmt. Bei Typ build/BMS wird das passende download-/build-Rezept
   (`<prefix>.download.<Name>` bzw. `<prefix>.build.<Name>`) automatisch vorgeschlagen.
2. Mittlere Spalte: den Schritt markieren, **nach** dem eingefügt werden soll (oder »am Anfang«).
3. Links Processor suchen (`Strg+F`, mehrere Wörter = UND, sucht auch in Beschreibungen und Argumentnamen).
4. **Doppelklick**, **Enter** oder **Einfügen ▶**: Der Schritt wird mit allen Pflicht-Argumenten
   (inkl. Default-Werten) eingefügt und markiert. Danach die Werte im Editor ausfüllen.
5. `Strg+S` speichert. `Strg+Z` im Editor macht Einfügen, Verschieben und Entfernen rückgängig.

### Beispiele aus echten Rezepten

Die App durchsucht Beispiel-Rezepte (Standard: das ganze Repo `autopkg/NickETH-recipes`) nach jedem Processor:

* Spalte **Bsp.** in der Processor-Liste: wie oft der Processor verwendet wird (anklicken = sortieren).
* Tab **Argumente**: Spalten **Genutzt** (in wie vielen Rezepten das Argument gesetzt ist) und
  **Typischer Wert** (häufigster Wert, z. B. `filename: %NAME%.exe`).
* Tab **Beispiele (n)**: alle Verwendungen, die typischste zuerst (= die häufigste Kombination von Argumenten).
  * **Beispiel einfügen ▶** (oder Doppelklick auf den Text) fügt den echten Schritt mit allen Werten ein –
    YAML-Beispiele in Plist-Rezepte und umgekehrt werden automatisch umgewandelt.
  * **Rezept…** zeigt das ganze Rezept mit markiertem Schritt, mit **Auf GitHub öffnen** und
    **Als Vorlage für neues Rezept** (ungespeicherte Kopie im Editor).

Optionen in der Toolbar:
* **Optionale Argumente**: weglassen / als Kommentar (`# name: ''`) / einfügen
* **Comment-Zeile**: fügt `Comment: ''` hinzu

Mit ▲ / ▼ / **Entfernen** lassen sich Schritte verschieben oder löschen.

## Funktionsweise

* Dateien: `AutoPkgRecipeEditor.ps1` (Oberfläche), `ProcessorTools.cs` (Logik), `CodeHighlighter.cs`
  (Einfärbung: die normale TextBox bleibt der Editor, ein Adorner zeichnet den farbigen Text darüber –
  Undo, Markieren usw. bleiben unverändert), `Localization.ps1` (Übersetzungen), `*.xaml` (Fenster).
* Die Processor-Dateien werden **nicht ausgeführt**: `ProcessorTools.cs` liest die
  `description`-, `input_variables`- und `output_variables`-Literale direkt aus dem Python-Quelltext.
  Unterstützt werden u. a. Typ-Annotationen, String-Verkettung, `**spread`, `Base.input_variables.copy()`
  sowie Vererbung von Basisklassen im selben Ordner.
* Das Rezept wird **textuell** bearbeitet: Kommentare, auskommentierte Schritte, Einrückung,
  Leerzeilen-Stil, Zeilenenden (LF/CRLF) und BOM bleiben erhalten.
* YAML (`.recipe.yaml`) und Plist (`.recipe`, `.recipe.plist`) werden unterstützt.
* Beispiele im gleichen Format werden als Originaltext übernommen (inkl. Kommentaren); für die
  Umwandlung YAML ↔ Plist liest die App die Schritte mit einem eingebauten YAML-/Plist-Leser.

## Quellen

Unter **Quellen…** lassen sich weitere Ordner hinzufügen, z. B. ein lokaler Git-Checkout eigener
Processors oder eine weitere GitHub-URL der Form `https://github.com/<owner>/<repo>/tree/<branch>/<ordner>`.
Der *Prefix* wird automatisch aus einem Stub-Rezept im Ordner erkannt (z. B. `SharedProcessors.recipe`).
Lokale Ordner außerhalb des App-Caches werden beim GitHub-Update nie überschrieben.

Im Tab **Beispiel-Rezepte** stehen die Rezept-Quellen für die Beispiele: GitHub-Repos
(`https://github.com/<owner>/<repo>/tree/<branch>`, optional mit `/<ordner>`) oder lokale Ordner,
z. B. der eigene Rezept-Checkout. `autopkg/recipes` (macOS, Plist) ist vorbereitet, aber deaktiviert.
Beim Update werden nur geänderte Rezepte neu geladen (Vergleich über den Git-Hash).

## Tests

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests\Test-ProcessorTools.ps1 -CoreDir <pfad\autopkglib> -SharedDir <pfad\SharedProcessors> -RecipeDir <pfad\NickETH-recipes>
```
