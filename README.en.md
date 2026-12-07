# AutoPkg Recipe Editor

*[Deutsch](README.md) | English*

Windows desktop app (WPF/PowerShell 5.1, no installation, no Python required) for editing
AutoPkg recipes: insert processors with one click, with examples taken from real recipes.
Editor and recipe views with syntax highlighting for YAML and plist. User interface in German and English.

## Getting started

Double-click **`Start.cmd`** (or drop a recipe onto `Start.cmd`).
On first start the processor sources and the example recipes are downloaded from GitHub:

| Source | GitHub | Identifier in the recipe |
|---|---|---|
| AutoPkg Core | `NickETH/autopkg` @ `win` / `Code/autopkglib` | `Copier` |
| NickETH Shared | `autopkg/NickETH-recipes` @ `master` / `SharedProcessors` | `com.github.NickETH.recipes.SharedProcessors/FileDateVersionSubst` |
| Examples: NickETH-recipes | `autopkg/NickETH-recipes` @ `master` (all recipes) | – |

Cache and settings are stored in `%LOCALAPPDATA%\AutoPkgRecipeEditor` (an existing
`AutoPkgProcessorInserter` folder from the app's former name is taken over on first start).

**Language:** menu **Sprache / Language → Deutsch / English**; takes effect after a restart
(the app offers to restart and reopens the recipe). The default is the Windows display language.

**Syntax highlighting** in the editor, the example view and the recipe window: keys, strings,
numbers/booleans, comments, `%VARIABLES%` and processor names each in their own color; for plist also
tags, `<key>` contents and entities. The format is detected from the text (starts with `<` = plist).

## Usage

1. **Open recipe…** (or drop a `.recipe.yaml` / `.recipe` onto the window) – or
   **File → New recipe…** (`Ctrl+N`): enter format (YAML/plist), name, vendor, type
   (download/build/BMS/…), identifier prefix, description, ParentRecipe and MinimumVersion.
   Identifier (`<prefix>.<type>.<Name>`), description and file name (`<Name>.<type>.recipe.yaml`)
   are suggested; the app remembers prefix, MinimumVersion and format.
   ParentRecipe: the list below shows all known recipes (the open one and all example recipes);
   typing filters, a click takes over the identifier. For type build/BMS the matching download/build recipe
   (`<prefix>.download.<Name>` or `<prefix>.build.<Name>`) is suggested automatically.
2. Middle column: select the step **after** which the new step should be inserted (or »insert at the beginning«).
3. Search for a processor on the left (`Ctrl+F`, several words = AND, also searches descriptions and argument names).
4. **Double-click**, **Enter** or **Insert ▶**: the step is inserted with all required arguments
   (including default values) and selected. Then fill in the values in the editor.
5. `Ctrl+S` saves. `Ctrl+Z` in the editor undoes insert, move and remove.

### Examples from real recipes

The app scans example recipes (default: the whole `autopkg/NickETH-recipes` repo) for every processor:

* Column **Ex.** in the processor list: how often the processor is used (click to sort).
* Tab **Arguments**: columns **Used** (in how many recipes the argument is set) and
  **Typical value** (most common value, e.g. `filename: %NAME%.exe`).
* Tab **Examples (n)**: all usages, the most typical first (= the most common combination of arguments).
  * **Insert example ▶** (or double-click the text) inserts the real step with all its values –
    YAML examples in plist recipes and vice versa are converted automatically.
  * **Recipe…** shows the whole recipe with the step highlighted, with **Open on GitHub** and
    **Use as template for a new recipe** (unsaved copy in the editor).

Toolbar options:
* **Optional arguments**: omit / as comment (`# name: ''`) / insert
* **Comment line**: adds `Comment: ''`

Use ▲ / ▼ / **Remove** to move or delete steps.

## How it works

* Files: `AutoPkgRecipeEditor.ps1` (UI), `ProcessorTools.cs` (logic), `CodeHighlighter.cs`
  (highlighting: the normal TextBox remains the editor, an adorner draws the colored text on top –
  undo, selection etc. are unchanged), `Localization.ps1` (translations), `*.xaml` (windows).
* The processor files are **not executed**: `ProcessorTools.cs` reads the
  `description`, `input_variables` and `output_variables` literals directly from the Python source.
  Supported are, among others, type annotations, string concatenation, `**spread`, `Base.input_variables.copy()`
  and inheritance from base classes in the same folder.
* The recipe is edited **as text**: comments, commented-out steps, indentation,
  blank-line style, line endings (LF/CRLF) and BOM are preserved.
* YAML (`.recipe.yaml`) and plist (`.recipe`, `.recipe.plist`) are supported.
* Examples in the same format are inserted as original text (including comments); for
  YAML ↔ plist conversion the app reads the steps with a built-in YAML/plist reader.

## Sources

**Sources…** lets you add more folders, e.g. a local Git checkout of your own
processors or another GitHub URL of the form `https://github.com/<owner>/<repo>/tree/<branch>/<folder>`.
The *prefix* is detected automatically from a stub recipe in the folder (e.g. `SharedProcessors.recipe`).
Local folders outside the app cache are never overwritten by the GitHub update.

The **Example recipes** tab lists the recipe sources for the examples: GitHub repos
(`https://github.com/<owner>/<repo>/tree/<branch>`, optionally with `/<folder>`) or local folders,
e.g. your own recipe checkout. `autopkg/recipes` (macOS, plist) is preconfigured but disabled.
On update only changed recipes are downloaded again (compared by Git hash).

## Tests

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tests\Test-ProcessorTools.ps1 -CoreDir <path\autopkglib> -SharedDir <path\SharedProcessors> -RecipeDir <path\NickETH-recipes>
```
