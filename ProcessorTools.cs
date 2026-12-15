// AutoPkg Recipe Editor - core logic (C# 5, loaded via Add-Type from PowerShell 5.1)
//
//  * PyLiteralParser   : reads Python literals (dicts, strings, ...) without executing Python
//  * ProcessorScanner  : extracts name / description / input_variables / output_variables
//                        from AutoPkg processor source files (*.py)
//  * RecipeEditor      : analyses the Process list of a recipe (YAML or plist) and plans
//                        a text insertion of a new processor step (formatting is preserved)

using System;
using System.Collections;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;

namespace AutoPkgInserter
{
    /// <summary>UI language for texts produced here (set from PowerShell).</summary>
    public static class L
    {
        public static bool En;
        public static string T(string de, string en) { return En ? en : de; }
    }

    // ------------------------------------------------------------------ Python literals

    /// <summary>A Python expression that is not a plain literal (e.g. a variable or a call).</summary>
    public sealed class PyRaw
    {
        public string Text { get; private set; }
        public PyRaw(string text) { Text = text; }
        public override string ToString() { return Text; }
    }

    /// <summary>Ordered Python dict.</summary>
    public class PyDict : List<KeyValuePair<string, object>>
    {
        private List<string> spreads = new List<string>();
        /// <summary>Expressions merged in with **expr (not resolvable by the parser).</summary>
        public List<string> Spreads { get { return spreads; } }
        public void Set(string key, object value)
        {
            for (int i = 0; i < Count; i++)
                if (this[i].Key == key) { this[i] = new KeyValuePair<string, object>(key, value); return; }
            Add(new KeyValuePair<string, object>(key, value));
        }
        public void Remove(string key)
        {
            for (int i = Count - 1; i >= 0; i--) if (this[i].Key == key) RemoveAt(i);
        }
        public bool Has(string key)
        {
            foreach (var kv in this) if (kv.Key == key) return true;
            return false;
        }
        public object Get(string key)
        {
            foreach (var kv in this) if (kv.Key == key) return kv.Value;
            return null;
        }
    }

    public class PyLiteralParser
    {
        private readonly string s;
        private int p;
        private int depth; // bracket depth; at depth 0 a newline ends the expression

        public PyLiteralParser(string source, int position) { s = source; p = position; }
        public int Position { get { return p; } }

        private Exception Err(string msg) { return new FormatException(msg + " (Zeichen " + p + ")"); }

        public void SkipWs()
        {
            while (p < s.Length)
            {
                char c = s[p];
                if (c == ' ' || c == '\t' || c == '\f') { p++; continue; }
                if ((c == '\r' || c == '\n') && depth > 0) { p++; continue; }
                if (c == '\\' && p + 1 < s.Length && (s[p + 1] == '\n' || s[p + 1] == '\r'))
                {
                    p++;
                    if (s[p] == '\r') p++;
                    if (p < s.Length && s[p] == '\n') p++;
                    continue;
                }
                if (c == '#') { while (p < s.Length && s[p] != '\n') p++; continue; }
                break;
            }
        }

        public void SkipAllWs()
        {
            int d = depth; depth = 1; SkipWs(); depth = d;
        }

        public bool IsStringStart(int i)
        {
            int j = i, n = 0;
            while (j < s.Length && n < 2 && "rRbBuUfF".IndexOf(s[j]) >= 0) { j++; n++; }
            if (j >= s.Length) return false;
            if (s[j] != '\'' && s[j] != '"') return false;
            if (n > 0 && i > 0 && (char.IsLetterOrDigit(s[i - 1]) || s[i - 1] == '_')) return false;
            return true;
        }

        public object ParseValue()
        {
            SkipWs();
            if (p >= s.Length) throw Err(L.T("Unerwartetes Dateiende", "Unexpected end of file"));
            int start = p;
            char c = s[p];
            object v;
            if (c == '{') v = ParseDict();
            else if (c == '[') v = ParseSequence(']');
            else if (c == '(') v = ParseParen();
            else if (IsStringStart(p)) v = ParseStrings();
            else if (char.IsDigit(c) || ((c == '-' || c == '+' || c == '.') && p + 1 < s.Length && (char.IsDigit(s[p + 1]) || s[p + 1] == '.'))) v = ParseNumber();
            else if (char.IsLetter(c) || c == '_') v = ParseName();
            else throw Err(L.T("Unerwartetes Zeichen '", "Unexpected character '") + c + "'");

            while (true)
            {
                SkipWs();
                if (p >= s.Length) break;
                c = s[p];
                if (c == ',' || c == ':' || c == ')' || c == ']' || c == '}') break;
                if (depth == 0 && (c == '\r' || c == '\n')) break;
                if (c == '+' && v is string)
                {
                    int save = p; p++; SkipWs();
                    if (p < s.Length && IsStringStart(p)) { v = (string)v + ParseStrings(); continue; }
                    p = save;
                }
                // any other operator / call / ternary: not evaluated
                SkipExpression();
                if (!(v is string)) v = new PyRaw(s.Substring(start, p - start).Trim());
                break;
            }
            return v;
        }

        private void SkipExpression()
        {
            int d = 0;
            while (p < s.Length)
            {
                char c = s[p];
                if (IsStringStart(p)) { ParseOneString(); continue; }
                if (c == '#') { while (p < s.Length && s[p] != '\n') p++; continue; }
                if (c == '(' || c == '[' || c == '{') { d++; p++; continue; }
                if (c == ')' || c == ']' || c == '}') { if (d == 0) break; d--; p++; continue; }
                if (d == 0 && (c == ',' || c == ':')) break;
                if (d == 0 && depth == 0 && (c == '\n' || c == '\r')) break;
                p++;
            }
        }

        private void SkipBracket()
        {
            // s[p] is an opening bracket
            int d = 0;
            while (p < s.Length)
            {
                char c = s[p];
                if (IsStringStart(p)) { ParseOneString(); continue; }
                if (c == '#') { while (p < s.Length && s[p] != '\n') p++; continue; }
                if (c == '(' || c == '[' || c == '{') d++;
                else if (c == ')' || c == ']' || c == '}') { d--; if (d == 0) { p++; return; } }
                p++;
            }
            throw Err(L.T("Klammer nicht geschlossen", "Bracket not closed"));
        }

        private PyDict ParseDict()
        {
            var dict = new PyDict();
            p++; depth++;
            while (true)
            {
                SkipWs();
                if (p >= s.Length) throw Err(L.T("Dict nicht geschlossen", "Dict not closed"));
                if (s[p] == '}') { p++; break; }
                if (s[p] == '*' && p + 1 < s.Length && s[p + 1] == '*')
                {
                    p += 2;
                    object sv = ParseValue(); // **other_dict: resolved later by the scanner if possible
                    if (sv != null) dict.Spreads.Add(sv.ToString());
                }
                else
                {
                    object key = ParseValue();
                    SkipWs();
                    if (p >= s.Length || s[p] != ':') throw Err(L.T("':' erwartet", "':' expected"));
                    p++;
                    object val = ParseValue();
                    dict.Add(new KeyValuePair<string, object>(KeyString(key), val));
                }
                SkipWs();
                if (p < s.Length && s[p] == ',') { p++; continue; }
                if (p < s.Length && s[p] == '}') continue;
                throw Err(L.T("',' oder '}' erwartet", "',' or '}' expected"));
            }
            depth--;
            return dict;
        }

        private static string KeyString(object k)
        {
            if (k == null) return "None";
            if (k is bool) return ((bool)k) ? "True" : "False";
            return Convert.ToString(k, CultureInfo.InvariantCulture);
        }

        private List<object> ParseSequence(char close)
        {
            var list = new List<object>();
            p++; depth++;
            while (true)
            {
                SkipWs();
                if (p >= s.Length) throw Err(L.T("Liste nicht geschlossen", "List not closed"));
                if (s[p] == close) { p++; break; }
                if (s[p] == '*') { p++; ParseValue(); }
                else list.Add(ParseValue());
                SkipWs();
                if (p < s.Length && s[p] == ',') { p++; continue; }
                if (p < s.Length && s[p] == close) continue;
                throw Err(L.T("',' oder '", "',' or '") + close + L.T("' erwartet", "' expected"));
            }
            depth--;
            return list;
        }

        private object ParseParen()
        {
            int save = p;
            p++; depth++;
            SkipWs();
            if (p < s.Length && s[p] == ')') { p++; depth--; return new List<object>(); }
            object first = ParseValue();
            SkipWs();
            if (p < s.Length && s[p] == ')') { p++; depth--; return first; }
            if (p < s.Length && s[p] == ',')
            {
                var list = new List<object>();
                list.Add(first);
                p++;
                while (true)
                {
                    SkipWs();
                    if (p >= s.Length) throw Err(L.T("Tupel nicht geschlossen", "Tuple not closed"));
                    if (s[p] == ')') { p++; break; }
                    list.Add(ParseValue());
                    SkipWs();
                    if (p < s.Length && s[p] == ',') { p++; continue; }
                    if (p < s.Length && s[p] == ')') continue;
                    throw Err(L.T("',' oder ')' erwartet", "',' or ')' expected"));
                }
                depth--;
                return list;
            }
            // something like (a for a in b): skip
            depth--;
            p = save;
            SkipBracket();
            return new PyRaw(s.Substring(save, p - save));
        }

        public string ParseStrings()
        {
            var sb = new StringBuilder();
            while (true)
            {
                sb.Append(ParseOneString());
                int save = p;
                SkipWs();
                if (p < s.Length && IsStringStart(p)) continue;
                p = save;
                break;
            }
            return sb.ToString();
        }

        private string ParseOneString()
        {
            bool raw = false;
            while ("rRbBuUfF".IndexOf(s[p]) >= 0) { if (s[p] == 'r' || s[p] == 'R') raw = true; p++; }
            char q = s[p];
            bool triple = p + 2 < s.Length && s[p + 1] == q && s[p + 2] == q;
            p += triple ? 3 : 1;
            var sb = new StringBuilder();
            while (true)
            {
                if (p >= s.Length) throw Err(L.T("String nicht geschlossen", "String not closed"));
                char c = s[p];
                if (c == '\\' && p + 1 < s.Length)
                {
                    char n = s[p + 1];
                    if (raw) { sb.Append(c).Append(n); p += 2; continue; }
                    p += 2;
                    switch (n)
                    {
                        case 'n': sb.Append('\n'); break;
                        case 't': sb.Append('\t'); break;
                        case 'r': sb.Append('\r'); break;
                        case '\\': sb.Append('\\'); break;
                        case '\'': sb.Append('\''); break;
                        case '"': sb.Append('"'); break;
                        case '\n': break;
                        case '\r': if (p < s.Length && s[p] == '\n') p++; break;
                        default: sb.Append('\\').Append(n); break;
                    }
                    continue;
                }
                if (triple)
                {
                    if (c == q && p + 2 < s.Length && s[p + 1] == q && s[p + 2] == q) { p += 3; break; }
                }
                else
                {
                    if (c == q) { p++; break; }
                    if (c == '\n') throw Err(L.T("Zeilenumbruch in String", "Line break in string"));
                }
                sb.Append(c);
                p++;
            }
            return sb.ToString();
        }

        private static readonly Regex NumRx = new Regex(@"\G[-+]?(0[xX][0-9a-fA-F_]+|[0-9_]*\.?[0-9_]+([eE][-+]?[0-9]+)?)");

        private object ParseNumber()
        {
            var m = NumRx.Match(s, p);
            if (!m.Success) throw Err(L.T("Zahl erwartet", "Number expected"));
            p += m.Length;
            string t = m.Value.Replace("_", "");
            try
            {
                if (t.IndexOf("0x", StringComparison.OrdinalIgnoreCase) >= 0)
                {
                    bool neg = t.StartsWith("-");
                    long v = Convert.ToInt64(t.TrimStart('-', '+').Substring(2), 16);
                    return neg ? -v : v;
                }
                if (t.IndexOfAny(new[] { '.', 'e', 'E' }) >= 0) return double.Parse(t, CultureInfo.InvariantCulture);
                return long.Parse(t, CultureInfo.InvariantCulture);
            }
            catch (Exception) { return new PyRaw(m.Value); }
        }

        private object ParseName()
        {
            int start = p;
            while (p < s.Length && (char.IsLetterOrDigit(s[p]) || s[p] == '_' || s[p] == '.')) p++;
            string name = s.Substring(start, p - start);
            if (name == "True") return true;
            if (name == "False") return false;
            if (name == "None") return null;
            int save = p;
            SkipWs();
            if (p < s.Length && (s[p] == '(' || s[p] == '['))
            {
                SkipBracket();
                return new PyRaw(s.Substring(start, p - start));
            }
            p = save;
            return new PyRaw(name);
        }
    }

    // ------------------------------------------------------------------ Processor catalog

    public class SourceDef
    {
        public bool Enabled { get; set; }
        public string Name { get; set; }
        public string Prefix { get; set; }
        public string LocalPath { get; set; }
        public string GitHubUrl { get; set; }
        public SourceDef() { Enabled = true; Name = ""; Prefix = ""; LocalPath = ""; GitHubUrl = ""; }
        public SourceDef Clone() { return (SourceDef)MemberwiseClone(); }
    }

    public class InputVar
    {
        public string Name { get; set; }
        public bool Required { get; set; }
        public string RequiredText { get { return Required ? L.T("ja", "yes") : ""; } }
        public bool HasDefault { get; set; }
        public object Default { get; set; }
        public string DefaultText { get { return HasDefault ? Formatting.PyRepr(Default) : ""; } }
        public string Description { get; set; }
        /// <summary>Number of example recipes that set this argument.</summary>
        public int UsedCount { get; set; }
        public string UsedText { get { return UsedCount > 0 ? UsedCount + "×" : ""; } }
        /// <summary>Most common value in the example recipes.</summary>
        public string ExampleValue { get; set; }
    }

    public class OutputVar
    {
        public string Name { get; set; }
        public string Description { get; set; }
    }

    public class ProcInfo
    {
        public string Name { get; set; }
        public string Identifier { get; set; }
        public string SourceName { get; set; }
        public string Description { get; set; }
        public string FilePath { get; set; }
        public string Warning { get; set; }
        public List<InputVar> Inputs { get; set; }
        public List<OutputVar> Outputs { get; set; }
        public string SearchText { get; set; }
        /// <summary>Number of uses in the example recipes.</summary>
        public int ExampleCount { get; set; }

        public ProcInfo() { Inputs = new List<InputVar>(); Outputs = new List<OutputVar>(); Description = ""; Warning = ""; }

        public string ShortDescription
        {
            get
            {
                string d = (Description ?? "").Trim();
                int i = d.IndexOf('\n');
                return i > 0 ? d.Substring(0, i) : d;
            }
        }

        public string ArgsSummary
        {
            get
            {
                int req = 0;
                foreach (var i in Inputs) if (i.Required) req++;
                return req + " / " + Inputs.Count;
            }
        }

        public bool Matches(string filter)
        {
            if (string.IsNullOrWhiteSpace(filter)) return true;
            foreach (var part in filter.ToLowerInvariant().Split(new[] { ' ' }, StringSplitOptions.RemoveEmptyEntries))
                if (SearchText.IndexOf(part, StringComparison.Ordinal) < 0) return false;
            return true;
        }
    }

    public static class Formatting
    {
        public static string PyRepr(object v)
        {
            if (v == null) return "None";
            if (v is bool) return ((bool)v) ? "True" : "False";
            if (v is string) return "\"" + v + "\"";
            if (v is PyDict)
            {
                var parts = new List<string>();
                foreach (var kv in (PyDict)v) parts.Add("\"" + kv.Key + "\": " + PyRepr(kv.Value));
                return "{" + string.Join(", ", parts.ToArray()) + "}";
            }
            if (v is IList && !(v is string))
            {
                var parts = new List<string>();
                foreach (var o in (IList)v) parts.Add(PyRepr(o));
                return "[" + string.Join(", ", parts.ToArray()) + "]";
            }
            return Convert.ToString(v, CultureInfo.InvariantCulture);
        }

        public static string CleanDoc(string text)
        {
            if (text == null) return "";
            var lines = text.Replace("\r\n", "\n").Split('\n');
            var sb = new StringBuilder();
            bool lastEmpty = true;
            foreach (var l in lines)
            {
                string t = l.Trim();
                if (t.Length == 0)
                {
                    if (!lastEmpty) sb.Append("\n");
                    lastEmpty = true;
                    continue;
                }
                if (sb.Length > 0 && !lastEmpty) sb.Append(" ");
                else if (sb.Length > 0) sb.Append("\n");
                sb.Append(t);
                lastEmpty = false;
            }
            return sb.ToString().Trim();
        }
    }

    public static class ProcessorScanner
    {
        private static readonly Regex ClassRx = new Regex(@"^class[ \t]+(\w+)[ \t]*(\(([^)]*)\))?[ \t]*:", RegexOptions.Multiline);
        private static readonly Regex AllRx = new Regex(@"__all__\s*=\s*[\[\(]\s*[""'](\w+)[""']");
        private static readonly Regex InputsRx = new Regex(@"^[ \t]+input_variables[ \t]*(:[^=\r\n]*)?=(?!=)[ \t]*", RegexOptions.Multiline);
        private static readonly Regex OutputsRx = new Regex(@"^[ \t]+output_variables[ \t]*(:[^=\r\n]*)?=(?!=)[ \t]*", RegexOptions.Multiline);
        private static readonly Regex DescRx = new Regex(@"^[ \t]+description[ \t]*(:[^=\r\n]*)?=(?!=)[ \t]*", RegexOptions.Multiline);
        private static readonly Regex PlistIdRx = new Regex(@"<key>\s*Identifier\s*</key>\s*<string>\s*([^<]+?)\s*</string>");
        private static readonly Regex YamlIdRx = new Regex(@"^Identifier[ \t]*:[ \t]*['""]?([^'""\r\n#]+?)['""]?[ \t]*(#.*)?\r?$", RegexOptions.Multiline);

        /// <summary>Identifier of a recipe stub in the folder (e.g. SharedProcessors.recipe).</summary>
        public static string DetectPrefix(string folder)
        {
            if (!Directory.Exists(folder)) return "";
            foreach (var f in Directory.GetFiles(folder))
            {
                string n = Path.GetFileName(f).ToLowerInvariant();
                if (!(n.EndsWith(".recipe") || n.EndsWith(".recipe.yaml") || n.EndsWith(".recipe.plist"))) continue;
                string t;
                try { t = File.ReadAllText(f); } catch (Exception) { continue; }
                var m = PlistIdRx.Match(t);
                if (!m.Success) m = YamlIdRx.Match(t);
                if (m.Success) return m.Groups[1].Value.Trim();
            }
            return "";
        }

        public static List<ProcInfo> ScanFolder(string folder, string prefix, string sourceName)
        {
            var list = new List<ProcInfo>();
            if (!Directory.Exists(folder)) return list;
            var files = Directory.GetFiles(folder, "*.py");
            Array.Sort(files, StringComparer.OrdinalIgnoreCase);
            foreach (var f in files)
            {
                ProcInfo pi = null;
                try { pi = ParseFile(f, prefix, sourceName); }
                catch (Exception ex)
                {
                    pi = new ProcInfo();
                    pi.Name = Path.GetFileNameWithoutExtension(f);
                    pi.Identifier = string.IsNullOrEmpty(prefix) ? pi.Name : prefix + "/" + pi.Name;
                    pi.SourceName = sourceName;
                    pi.FilePath = f;
                    pi.Warning = L.T("Datei konnte nicht gelesen werden: ", "File could not be read: ") + ex.Message;
                    pi.SearchText = pi.Name.ToLowerInvariant();
                }
                if (pi != null) list.Add(pi);
            }
            return list;
        }

        public static void SortByName(List<ProcInfo> list)
        {
            list.Sort(delegate (ProcInfo a, ProcInfo b)
            {
                int c = string.Compare(a.Name, b.Name, StringComparison.OrdinalIgnoreCase);
                return c != 0 ? c : string.Compare(a.SourceName, b.SourceName, StringComparison.OrdinalIgnoreCase);
            });
        }

        private static readonly Regex BaseRefRx = new Regex(@"^(?:dict\()?(?:[\w.]+\.)?(\w+)\.input_variables(?:\.copy\(\))?\)?$");
        private static readonly Regex ItemAssignRx = new Regex(@"^[ \t]+input_variables\[[ \t]*[""'](\w+)[""'][ \t]*\][ \t]*=(?!=)[ \t]*", RegexOptions.Multiline);
        private static readonly Regex PopRx = new Regex(@"^[ \t]+(?:input_variables\.pop\(|del[ \t]+input_variables\[)[ \t]*[""'](\w+)[""']", RegexOptions.Multiline);
        private static readonly Regex UpdateRx = new Regex(@"^[ \t]+input_variables\.update\([ \t]*", RegexOptions.Multiline);

        private static PyDict BaseInputs(string folder, string className, int guard, List<string> warnings)
        {
            if (guard > 6 || string.IsNullOrEmpty(folder)) return null;
            string f = Path.Combine(folder, className + ".py");
            if (!File.Exists(f)) return null;
            string text = File.ReadAllText(f);
            var classes = ClassRx.Matches(text);
            foreach (Match m in classes)
            {
                if (m.Groups[1].Value != className) continue;
                int end = text.Length;
                foreach (Match n in classes) if (n.Index > m.Index) { end = n.Index; break; }
                return ResolveInputs(text, m.Index + m.Length, end, m.Groups[3].Value, folder, guard + 1, warnings) ?? new PyDict();
            }
            return null;
        }

        /// <summary>A dict literal assigned to a module-level variable (e.g. "nuspec_variables = {...}").</summary>
        private static PyDict ModuleDict(string text, string name)
        {
            if (!Regex.IsMatch(name, @"^\w+$")) return null;
            var m = Regex.Match(text, @"^[ \t]*" + name + @"[ \t]*(:[^=\r\n]*)?=(?!=)[ \t]*", RegexOptions.Multiline);
            if (!m.Success) return null;
            try { return new PyLiteralParser(text, m.Index + m.Length).ParseValue() as PyDict; }
            catch (Exception) { return null; }
        }

        private static void Merge(PyDict target, PyDict src)
        {
            if (src == null) return;
            foreach (var kv in src) target.Set(kv.Key, kv.Value);
        }

        private static PyDict ResolveInputs(string text, int bodyStart, int bodyEnd, string bases, string folder, int guard, List<string> warnings)
        {
            PyDict result = null;
            var im = InputsRx.Match(text, bodyStart);
            if (im.Success && im.Index < bodyEnd)
            {
                object v = new PyLiteralParser(text, im.Index + im.Length).ParseValue();
                var d = v as PyDict;
                if (d != null)
                {
                    result = new PyDict();
                    foreach (var sp in d.Spreads)
                    {
                        var bm = BaseRefRx.Match(sp.Replace(" ", ""));
                        PyDict b = bm.Success ? BaseInputs(folder, bm.Groups[1].Value, guard, warnings) : ModuleDict(text, sp.Trim());
                        if (b != null) Merge(result, b); else warnings.Add("**" + sp + L.T(" nicht aufgelöst", " not resolved"));
                    }
                    Merge(result, d);
                }
                else
                {
                    string raw = v == null ? "" : v.ToString().Replace(" ", "");
                    var bm = BaseRefRx.Match(raw);
                    if (bm.Success) result = BaseInputs(folder, bm.Groups[1].Value, guard, warnings);
                    if (result == null) { warnings.Add(L.T("input_variables nicht auswertbar: ", "input_variables could not be evaluated: ") + raw); result = new PyDict(); }
                    else { var copy = new PyDict(); Merge(copy, result); result = copy; }
                }
            }
            else
            {
                // no own input_variables: inherit from the first resolvable base class
                foreach (var b in (bases ?? "").Split(','))
                {
                    string name = b.Trim();
                    int dot = name.LastIndexOf('.');
                    if (dot >= 0) name = name.Substring(dot + 1);
                    if (name.Length == 0 || name == "Processor" || name == "object") continue;
                    var bi = BaseInputs(folder, name, guard, warnings);
                    if (bi != null) { result = new PyDict(); Merge(result, bi); break; }
                    warnings.Add(L.T("Basisklasse ", "Base class ") + name + L.T(" nicht gefunden", " not found"));
                }
                if (result == null) result = new PyDict();
            }

            // modifications in the class body: input_variables["x"] = {...}, .pop("x"), .update({...})
            var mods = new List<KeyValuePair<int, Match>>();
            foreach (Match m in ItemAssignRx.Matches(text)) if (m.Index > bodyStart && m.Index < bodyEnd) mods.Add(new KeyValuePair<int, Match>(0, m));
            foreach (Match m in PopRx.Matches(text)) if (m.Index > bodyStart && m.Index < bodyEnd) mods.Add(new KeyValuePair<int, Match>(1, m));
            foreach (Match m in UpdateRx.Matches(text)) if (m.Index > bodyStart && m.Index < bodyEnd) mods.Add(new KeyValuePair<int, Match>(2, m));
            mods.Sort(delegate (KeyValuePair<int, Match> a, KeyValuePair<int, Match> b) { return a.Value.Index.CompareTo(b.Value.Index); });
            foreach (var mod in mods)
            {
                var m = mod.Value;
                try
                {
                    if (mod.Key == 0) result.Set(m.Groups[1].Value, new PyLiteralParser(text, m.Index + m.Length).ParseValue());
                    else if (mod.Key == 1) result.Remove(m.Groups[1].Value);
                    else Merge(result, new PyLiteralParser(text, m.Index + m.Length).ParseValue() as PyDict);
                }
                catch (Exception ex) { warnings.Add(L.T("input_variables-Änderung: ", "input_variables change: ") + ex.Message); }
            }
            return result;
        }

        public static ProcInfo ParseFile(string path, string prefix, string sourceName)
        {
            string stem = Path.GetFileNameWithoutExtension(path);
            if (stem.StartsWith("__")) return null;
            string text = File.ReadAllText(path);

            var classes = ClassRx.Matches(text);
            Match cls = null;
            foreach (Match m in classes) if (m.Groups[1].Value == stem) { cls = m; break; }
            if (cls == null)
            {
                var am = AllRx.Match(text);
                if (am.Success)
                    foreach (Match m in classes) if (m.Groups[1].Value == am.Groups[1].Value) { cls = m; break; }
            }
            if (cls == null) return null;

            int bodyStart = cls.Index + cls.Length;
            int bodyEnd = text.Length;
            foreach (Match m in classes) if (m.Index > cls.Index) { bodyEnd = m.Index; break; }

            var pi = new ProcInfo();
            pi.Name = cls.Groups[1].Value;
            pi.Identifier = string.IsNullOrEmpty(prefix) ? pi.Name : prefix + "/" + pi.Name;
            pi.SourceName = sourceName;
            pi.FilePath = path;
            var warnings = new List<string>();

            // class docstring
            string classDoc = "";
            try
            {
                var dp = new PyLiteralParser(text, bodyStart);
                dp.SkipAllWs();
                if (dp.Position < text.Length && dp.IsStringStart(dp.Position)) classDoc = dp.ParseStrings();
            }
            catch (Exception) { }

            // module docstring (fallback)
            string moduleDoc = "";
            try
            {
                var mp = new PyLiteralParser(text, 0);
                mp.SkipAllWs();
                if (mp.Position < text.Length && mp.IsStringStart(mp.Position)) moduleDoc = mp.ParseStrings();
            }
            catch (Exception) { }

            // description
            string desc = null;
            var dm = DescRx.Match(text, bodyStart);
            if (dm.Success && dm.Index < bodyEnd)
            {
                try
                {
                    object v = new PyLiteralParser(text, dm.Index + dm.Length).ParseValue();
                    if (v is string) desc = (string)v;
                }
                catch (Exception) { }
            }
            if (string.IsNullOrWhiteSpace(desc)) desc = classDoc;
            if (string.IsNullOrWhiteSpace(desc)) desc = moduleDoc;
            pi.Description = Formatting.CleanDoc(desc);

            // input variables (own, inherited from a base class in the same folder, or modified copies)
            PyDict inputs = null;
            try
            {
                inputs = ResolveInputs(text, bodyStart, bodyEnd, cls.Groups[3].Value, Path.GetDirectoryName(path), 0, warnings);
            }
            catch (Exception ex) { warnings.Add("input_variables: " + ex.Message); }
            if (inputs != null)
                foreach (var kv in inputs)
                {
                    var iv = new InputVar();
                    iv.Name = kv.Key;
                    var spec = kv.Value as PyDict;
                    if (spec != null)
                    {
                        object r = spec.Get("required");
                        iv.Required = r is bool && (bool)r;
                        iv.HasDefault = spec.Has("default");
                        iv.Default = spec.Get("default");
                        object ds = spec.Get("description");
                        iv.Description = Formatting.CleanDoc(ds == null ? "" : ds.ToString());
                    }
                    else iv.Description = "";
                    pi.Inputs.Add(iv);
                }

            // output variables
            var om = OutputsRx.Match(text, bodyStart);
            if (om.Success && om.Index < bodyEnd)
            {
                try
                {
                    var d = new PyLiteralParser(text, om.Index + om.Length).ParseValue() as PyDict;
                    if (d != null)
                        foreach (var kv in d)
                        {
                            var ov = new OutputVar();
                            ov.Name = kv.Key;
                            var spec = kv.Value as PyDict;
                            object ds = spec != null ? spec.Get("description") : null;
                            ov.Description = Formatting.CleanDoc(ds == null ? "" : ds.ToString());
                            pi.Outputs.Add(ov);
                        }
                }
                catch (Exception) { }
            }

            pi.Warning = string.Join("; ", warnings.ToArray());
            var st = new StringBuilder();
            st.Append(pi.Name).Append(' ').Append(pi.Identifier).Append(' ').Append(pi.Description).Append(' ').Append(sourceName);
            foreach (var i in pi.Inputs) st.Append(' ').Append(i.Name);
            pi.SearchText = st.ToString().ToLowerInvariant();
            return pi;
        }
    }

    // ------------------------------------------------------------------ Recipe editing

    public class StepInfo
    {
        public int Index { get; set; }
        public string Processor { get; set; }
        public int Line { get; set; }           // 0-based line of the step start
        public int StartOffset { get; set; }
        public int InsertAfterOffset { get; set; }
        public bool NeedsNewlineBefore { get; set; }
    }

    public class RecipeLayout
    {
        public bool IsYaml { get; set; }
        public string Newline { get; set; }
        public List<StepInfo> Steps { get; set; }
        public bool HasProcess { get; set; }
        public int BeginOffset { get; set; }
        public bool BeginNeedsNewline { get; set; }
        public string BeginSuffix { get; set; }
        public bool InlineEmpty { get; set; }
        public int InlineStart { get; set; }
        public int InlineLength { get; set; }
        public string ItemIndent { get; set; }
        public string IndentUnit { get; set; }
        public string BaseIndent { get; set; }
        public bool BlankLineBetween { get; set; }
        public int MissingOffset { get; set; }
        public string Error { get; set; }
        public RecipeLayout() { Steps = new List<StepInfo>(); ItemIndent = ""; IndentUnit = "  "; BaseIndent = ""; BeginSuffix = ""; Newline = "\n"; }
    }

    public class InsertPlan
    {
        public int Offset { get; set; }
        public int RemoveLength { get; set; }
        public string Text { get; set; }
        public int SelectStart { get; set; }
        public int SelectLength { get; set; }
        public int NewStepIndex { get; set; }
    }

    public class SnippetOptions
    {
        /// <summary>"omit", "comment" or "include"</summary>
        public string OptionalMode { get; set; }
        public bool AddComment { get; set; }
        public SnippetOptions() { OptionalMode = "comment"; }
    }

    public static class RecipeEditor
    {
        private struct LineSpan
        {
            public int Start, ContentEnd, End;
            public bool HasNewline;
        }

        private static List<LineSpan> GetLines(string text)
        {
            var lines = new List<LineSpan>();
            int i = 0;
            while (i < text.Length)
            {
                int nl = text.IndexOf('\n', i);
                var ls = new LineSpan();
                ls.Start = i;
                if (nl < 0) { ls.End = text.Length; ls.ContentEnd = text.Length; ls.HasNewline = false; i = text.Length; }
                else
                {
                    ls.End = nl + 1;
                    ls.ContentEnd = (nl > i && text[nl - 1] == '\r') ? nl - 1 : nl;
                    ls.HasNewline = true;
                    i = nl + 1;
                }
                lines.Add(ls);
            }
            return lines;
        }

        private static string Content(string text, LineSpan l) { return text.Substring(l.Start, l.ContentEnd - l.Start); }

        private static string LeadingWs(string s)
        {
            int i = 0;
            while (i < s.Length && (s[i] == ' ' || s[i] == '\t')) i++;
            return s.Substring(0, i);
        }

        public static bool LooksLikeYaml(string text)
        {
            string t = (text ?? "").TrimStart('\uFEFF', ' ', '\t', '\r', '\n');
            return !(t.StartsWith("<?xml") || t.StartsWith("<plist") || t.StartsWith("<!DOCTYPE"));
        }

        public static RecipeLayout Analyze(string text)
        {
            text = text ?? "";
            var lay = LooksLikeYaml(text) ? AnalyzeYaml(text) : AnalyzePlist(text);
            lay.Newline = text.Contains("\r\n") ? "\r\n" : "\n";
            return lay;
        }

        // ---------- YAML

        private static readonly Regex YamlProcRx = new Regex(@"^Process[ \t]*:[ \t]*(.*?)[ \t]*$");
        private static readonly Regex YamlStepProcRx = new Regex(@"^[ \t]*(-[ \t]+)?Processor[ \t]*:[ \t]*['""]?(.*?)['""]?[ \t]*(#.*)?$");

        private static RecipeLayout AnalyzeYaml(string text)
        {
            var lay = new RecipeLayout();
            lay.IsYaml = true;
            lay.BlankLineBetween = true;
            var lines = GetLines(text);
            int pl = -1;
            for (int i = 0; i < lines.Count; i++)
            {
                var m = YamlProcRx.Match(Content(text, lines[i]));
                if (m.Success) { pl = i; break; }
            }
            if (pl < 0)
            {
                lay.HasProcess = false;
                lay.MissingOffset = text.Length;
                return lay;
            }
            lay.HasProcess = true;
            string rest = YamlProcRx.Match(Content(text, lines[pl])).Groups[1].Value;
            if (rest.StartsWith("#")) rest = "";
            if (Regex.IsMatch(rest, @"^\[\s*\]\s*(#.*)?$"))
            {
                lay.InlineEmpty = true;
                lay.InlineStart = lines[pl].Start;
                lay.InlineLength = lines[pl].ContentEnd - lines[pl].Start;
                return lay;
            }
            if (rest.Length > 0)
            {
                lay.Error = L.T("Die Process-Liste ist inline geschrieben (Process: [...]) - das wird nicht unterstützt.", "The Process list is written inline (Process: [...]) - this is not supported.");
                return lay;
            }

            int blockEnd = lines.Count;
            for (int i = pl + 1; i < lines.Count; i++)
            {
                string c = Content(text, lines[i]);
                if (c.Length == 0) continue;
                char f = c[0];
                if (f != ' ' && f != '\t' && f != '#' && f != '-') { blockEnd = i; break; }
            }

            string listIndent = null;
            for (int i = pl + 1; i < blockEnd; i++)
            {
                string c = Content(text, lines[i]);
                string t = c.TrimStart();
                if (t.StartsWith("#") || t.Length == 0) continue;
                if (t == "-" || t.StartsWith("- ") || t.StartsWith("-\t")) { listIndent = LeadingWs(c); break; }
            }
            lay.ItemIndent = listIndent ?? "";
            lay.BeginOffset = lines[pl].End;
            lay.BeginNeedsNewline = !lines[pl].HasNewline;
            if (listIndent == null) return lay;

            var starts = new List<int>();
            for (int i = pl + 1; i < blockEnd; i++)
            {
                string c = Content(text, lines[i]);
                if (c.Length <= listIndent.Length) { if (c == listIndent + "-") starts.Add(i); continue; }
                if (LeadingWs(c) != listIndent) continue;
                if (c[listIndent.Length] != '-') continue;
                char after = c.Length > listIndent.Length + 1 ? c[listIndent.Length + 1] : ' ';
                if (after == ' ' || after == '\t') starts.Add(i);
            }

            bool sawBlank = false;
            for (int k = 0; k < starts.Count; k++)
            {
                int a = starts[k];
                int b = k + 1 < starts.Count ? starts[k + 1] : blockEnd;
                var st = new StepInfo();
                st.Index = k;
                st.Line = a;
                st.StartOffset = lines[a].Start;
                st.Processor = "?";
                for (int i = a; i < b; i++)
                {
                    string c = Content(text, lines[i]);
                    if (c.TrimStart().StartsWith("#")) continue;
                    var m = YamlStepProcRx.Match(c);
                    if (m.Success) { st.Processor = m.Groups[2].Value.Trim(); break; }
                }
                // The step ends at its last content line or indented comment (e.g. a commented-out
                // optional argument). A comment at list level ("# - Processor: ...") ends the step.
                int last = a;
                for (int i = a + 1; i < b; i++)
                {
                    string c = Content(text, lines[i]);
                    string t = c.Trim();
                    if (t.Length == 0) continue;
                    if (t.StartsWith("#") && LeadingWs(c).Length <= listIndent.Length) break;
                    last = i;
                }
                if (k + 1 < starts.Count)
                    for (int i = last + 1; i < b; i++) if (Content(text, lines[i]).Trim().Length == 0) sawBlank = true;
                st.InsertAfterOffset = lines[last].End;
                st.NeedsNewlineBefore = !lines[last].HasNewline;
                lay.Steps.Add(st);
            }
            if (starts.Count > 1) lay.BlankLineBetween = sawBlank;
            lay.BeginOffset = lines[starts[0]].Start;
            lay.BeginNeedsNewline = false;
            return lay;
        }

        private static readonly Regex YamlPlainRx = new Regex(@"^[A-Za-z_/\\][A-Za-z0-9_./\\-]*$");
        private static readonly Regex YamlReservedRx = new Regex(@"^(true|false|yes|no|on|off|null|y|n)$", RegexOptions.IgnoreCase);

        public static string YamlScalar(object v)
        {
            if (v == null || v is PyRaw) return "''";
            if (v is bool) return ((bool)v) ? "true" : "false";
            if (v is long || v is int || v is double) return Convert.ToString(v, CultureInfo.InvariantCulture);
            if (v is PyDict) return "{}";
            if (v is IList && !(v is string)) return "[]";
            string s = v.ToString();
            if (s.Length == 0) return "''";
            if (s.IndexOf('\n') >= 0 || s.IndexOf('\t') >= 0)
                return "\"" + s.Replace("\\", "\\\\").Replace("\"", "\\\"").Replace("\r", "\\r").Replace("\n", "\\n").Replace("\t", "\\t") + "\"";
            if (IsPlainSafe(s)) return s;
            return "'" + s.Replace("'", "''") + "'";
        }

        private static readonly Regex YamlNumberLikeRx = new Regex(@"^([-+]?(\d[\d_]*(\.\d*)?|\.\d+)([eE][-+]?\d+)?|0[xXoO].*|\d{4}-\d\d?-\d\d?.*|[-+]?\.(inf|nan))$", RegexOptions.IgnoreCase);

        /// <summary>True if the string can be written as a plain (unquoted) YAML block scalar and reads back as the same string.</summary>
        private static bool IsPlainSafe(string s)
        {
            if (s.Length == 0) return false;
            if ("-?:,[]{}#&*!|>'\"%@`".IndexOf(s[0]) >= 0) return false;
            if (char.IsWhiteSpace(s[0]) || char.IsWhiteSpace(s[s.Length - 1])) return false;
            if (s.Contains(": ") || s.Contains(" #") || s.EndsWith(":")) return false;
            if (s.IndexOfAny(new[] { '\n', '\r', '\t' }) >= 0) return false;
            if (YamlReservedRx.IsMatch(s) || s == "~" || YamlNumberLikeRx.IsMatch(s)) return false;
            return true;
        }

        private static void EmitYaml(List<string> outLines, string indent, string key, object value, bool comment)
        {
            string pre = indent + (comment ? "# " : "");
            var d = value as PyDict;
            var l = (value is string) ? null : value as IList;
            if (d != null && d.Count > 0)
            {
                outLines.Add(pre + YamlKey(key) + ":");
                foreach (var kv in d) EmitYaml(outLines, indent + "  ", kv.Key, kv.Value, comment);
            }
            else if (l != null && l.Count > 0)
            {
                outLines.Add(pre + YamlKey(key) + ":");
                foreach (var item in l)
                {
                    var di = item as PyDict;
                    if (di != null && di.Count > 0)
                    {
                        bool first = true;
                        foreach (var kv in di)
                        {
                            string lead = indent + (comment ? "# " : "") + (first ? "- " : "  ");
                            outLines.Add(lead + YamlKey(kv.Key) + ": " + YamlScalar(kv.Value));
                            first = false;
                        }
                    }
                    else outLines.Add(indent + (comment ? "# " : "") + "- " + YamlScalar(item));
                }
            }
            else outLines.Add(pre + YamlKey(key) + ": " + YamlScalar(value));
        }

        private static string YamlKey(string k)
        {
            if (YamlPlainRx.IsMatch(k) && !YamlReservedRx.IsMatch(k)) return k;
            return "'" + k.Replace("'", "''") + "'";
        }

        private static object ValueFor(InputVar iv)
        {
            if (iv.HasDefault && iv.Default != null && !(iv.Default is PyRaw)) return iv.Default;
            return "";
        }

        public static string BuildYamlSnippet(ProcInfo proc, string itemIndent, SnippetOptions opt, string nl)
        {
            var lines = new List<string>();
            string k = itemIndent + "  ";
            string a = k + "  ";
            lines.Add(itemIndent + "- Processor: " + YamlScalar(proc.Identifier));
            if (opt.AddComment) lines.Add(k + "Comment: ''");
            var argLines = new List<string>();
            bool anyActive = false;
            foreach (var iv in proc.Inputs)
            {
                bool active = iv.Required || opt.OptionalMode == "include";
                bool commented = !active && opt.OptionalMode == "comment";
                if (active) { EmitYaml(argLines, a, iv.Name, ValueFor(iv), false); anyActive = true; }
                else if (commented) EmitYaml(argLines, a, iv.Name, ValueFor(iv), true);
            }
            if (argLines.Count > 0)
            {
                lines.Add(k + (anyActive ? "" : "# ") + "Arguments:");
                lines.AddRange(argLines);
            }
            var sb = new StringBuilder();
            foreach (var l in lines) sb.Append(l).Append(nl);
            return sb.ToString();
        }

        // ---------- plist

        private static string MaskComments(string text)
        {
            var sb = new StringBuilder(text);
            int i = 0;
            while (true)
            {
                int a = text.IndexOf("<!--", i, StringComparison.Ordinal);
                if (a < 0) break;
                int b = text.IndexOf("-->", a + 4, StringComparison.Ordinal);
                b = b < 0 ? text.Length : b + 3;
                for (int j = a; j < b; j++) if (sb[j] != '\n' && sb[j] != '\r') sb[j] = ' ';
                i = b;
            }
            return sb.ToString();
        }

        private static int LineStartOf(string text, int pos) { int i = text.LastIndexOf('\n', Math.Max(0, pos - 1)); return pos == 0 ? 0 : i + 1; }

        private static string LineIndentAt(string text, int pos)
        {
            int ls = LineStartOf(text, pos);
            return LeadingWs(text.Substring(ls, pos - ls));
        }

        /// <summary>Offset right after the line containing pos, or -1 if more content follows on that line.</summary>
        private static int EndOfLineIfOnlyWs(string text, int pos)
        {
            int i = pos;
            while (i < text.Length && (text[i] == ' ' || text[i] == '\t' || text[i] == '\r')) i++;
            if (i >= text.Length) return -2; // end of file
            if (text[i] == '\n') return i + 1;
            return -1;
        }

        private static readonly Regex PlistProcRx = new Regex(@"<key>\s*Process\s*</key>\s*<array\s*(/?)>");
        private static readonly Regex PlistTagRx = new Regex(@"<(/?)(dict|array)\b[^>]*?(/?)>");
        private static readonly Regex PlistStepProcRx = new Regex(@"<key>\s*Processor\s*</key>\s*<string>\s*(.*?)\s*</string>", RegexOptions.Singleline);

        private static RecipeLayout AnalyzePlist(string text)
        {
            var lay = new RecipeLayout();
            lay.IsYaml = false;
            string masked = MaskComments(text);
            var m = PlistProcRx.Match(masked);
            if (!m.Success)
            {
                lay.HasProcess = false;
                int close = masked.LastIndexOf("</dict>", StringComparison.Ordinal);
                if (close < 0) { lay.Error = L.T("Kein <dict> im Plist gefunden.", "No <dict> found in the plist."); return lay; }
                lay.MissingOffset = LineStartOf(text, close);
                string closeIndent = LineIndentAt(text, close);
                lay.IndentUnit = "\t";
                var km = Regex.Match(masked, @"\n([ \t]+)<key>");
                if (km.Success) lay.IndentUnit = km.Groups[1].Value.Substring(closeIndent.Length);
                if (lay.IndentUnit.Length == 0) lay.IndentUnit = "\t";
                lay.BaseIndent = closeIndent + lay.IndentUnit;
                lay.ItemIndent = lay.BaseIndent + lay.IndentUnit;
                return lay;
            }
            lay.HasProcess = true;
            lay.BaseIndent = LineIndentAt(text, m.Index);
            lay.IndentUnit = lay.BaseIndent.Length > 0 ? lay.BaseIndent : "\t";
            lay.ItemIndent = lay.BaseIndent + lay.IndentUnit;
            int arrayTag = masked.IndexOf("<array", m.Index, StringComparison.Ordinal);
            if (m.Groups[1].Value == "/")
            {
                lay.InlineEmpty = true;
                lay.InlineStart = arrayTag;
                lay.InlineLength = m.Index + m.Length - arrayTag;
                return lay;
            }
            int afterArray = m.Index + m.Length;
            int eol = EndOfLineIfOnlyWs(text, afterArray);
            if (eol >= 0) { lay.BeginOffset = eol; lay.BeginNeedsNewline = false; }
            else { lay.BeginOffset = afterArray; lay.BeginNeedsNewline = true; }

            int depth = 0, stepStart = -1;
            bool closed = false;
            foreach (Match t in PlistTagRx.Matches(masked, afterArray))
            {
                bool closing = t.Groups[1].Value == "/";
                bool selfClosing = t.Groups[3].Value == "/";
                string name = t.Groups[2].Value;
                if (selfClosing)
                {
                    if (depth == 0 && name == "dict") AddPlistStep(text, lay, t.Index, t.Index + t.Length);
                    continue;
                }
                if (!closing)
                {
                    if (depth == 0 && name == "dict") stepStart = t.Index;
                    depth++;
                }
                else
                {
                    depth--;
                    if (depth < 0)
                    {
                        closed = true;
                        if (lay.BeginNeedsNewline) lay.BeginSuffix = lay.BaseIndent;
                        break;
                    }
                    if (depth == 0 && name == "dict" && stepStart >= 0)
                    {
                        AddPlistStep(text, lay, stepStart, t.Index + t.Length);
                        stepStart = -1;
                    }
                }
            }
            if (!closed) lay.Error = L.T("Die Process-Liste (<array>) ist nicht geschlossen.", "The Process list (<array>) is not closed.");
            if (lay.Steps.Count > 0)
            {
                string ind = LineIndentAt(text, lay.Steps[0].StartOffset);
                if (LineStartOf(text, lay.Steps[0].StartOffset) + ind.Length == lay.Steps[0].StartOffset) lay.ItemIndent = ind;
            }
            return lay;
        }

        private static void AddPlistStep(string text, RecipeLayout lay, int start, int end)
        {
            var st = new StepInfo();
            st.Index = lay.Steps.Count;
            st.StartOffset = start;
            int line = 0;
            for (int i = 0; i < start; i++) if (text[i] == '\n') line++;
            st.Line = line;
            var pm = PlistStepProcRx.Match(text.Substring(start, end - start));
            st.Processor = pm.Success ? System.Net.WebUtility.HtmlDecode(pm.Groups[1].Value) : "?";
            int eol = EndOfLineIfOnlyWs(text, end);
            if (eol >= 0) { st.InsertAfterOffset = eol; st.NeedsNewlineBefore = false; }
            else { st.InsertAfterOffset = end; st.NeedsNewlineBefore = true; }
            lay.Steps.Add(st);
        }

        private static string X(string s) { return System.Security.SecurityElement.Escape(s ?? ""); }

        private static void EmitPlistValue(List<string> outLines, string indent, string unit, object v)
        {
            if (v == null || v is PyRaw) { outLines.Add(indent + "<string></string>"); return; }
            if (v is bool) { outLines.Add(indent + (((bool)v) ? "<true/>" : "<false/>")); return; }
            if (v is long || v is int) { outLines.Add(indent + "<integer>" + Convert.ToString(v, CultureInfo.InvariantCulture) + "</integer>"); return; }
            if (v is double) { outLines.Add(indent + "<real>" + Convert.ToString(v, CultureInfo.InvariantCulture) + "</real>"); return; }
            var d = v as PyDict;
            if (d != null)
            {
                if (d.Count == 0) { outLines.Add(indent + "<dict/>"); return; }
                outLines.Add(indent + "<dict>");
                foreach (var kv in d)
                {
                    outLines.Add(indent + unit + "<key>" + X(kv.Key) + "</key>");
                    EmitPlistValue(outLines, indent + unit, unit, kv.Value);
                }
                outLines.Add(indent + "</dict>");
                return;
            }
            var l = (v is string) ? null : v as IList;
            if (l != null)
            {
                if (l.Count == 0) { outLines.Add(indent + "<array/>"); return; }
                outLines.Add(indent + "<array>");
                foreach (var o in l) EmitPlistValue(outLines, indent + unit, unit, o);
                outLines.Add(indent + "</array>");
                return;
            }
            // XML parsers normalise CR LF to LF, so a CR inside a value must be a character reference
            outLines.Add(indent + "<string>" + X(v.ToString()).Replace("\r", "&#13;") + "</string>");
        }

        public static string BuildPlistSnippet(ProcInfo proc, string itemIndent, string unit, SnippetOptions opt, string nl)
        {
            var lines = new List<string>();
            string j = itemIndent + unit;
            string k = j + unit;
            lines.Add(itemIndent + "<dict>");
            var argLines = new List<string>();
            foreach (var iv in proc.Inputs)
            {
                bool active = iv.Required || opt.OptionalMode == "include";
                bool commented = !active && opt.OptionalMode == "comment";
                if (active)
                {
                    argLines.Add(k + "<key>" + X(iv.Name) + "</key>");
                    EmitPlistValue(argLines, k, unit, ValueFor(iv));
                }
                else if (commented)
                {
                    var tmp = new List<string>();
                    EmitPlistValue(tmp, "", "", ValueFor(iv));
                    string inner = "<key>" + X(iv.Name) + "</key> " + string.Join("", tmp.ToArray());
                    argLines.Add(k + "<!-- " + inner.Replace("--", "- -") + " -->");
                }
            }
            if (argLines.Count > 0)
            {
                lines.Add(j + "<key>Arguments</key>");
                lines.Add(j + "<dict>");
                lines.AddRange(argLines);
                lines.Add(j + "</dict>");
            }
            if (opt.AddComment)
            {
                lines.Add(j + "<key>Comment</key>");
                lines.Add(j + "<string></string>");
            }
            lines.Add(j + "<key>Processor</key>");
            lines.Add(j + "<string>" + X(proc.Identifier) + "</string>");
            lines.Add(itemIndent + "</dict>");
            var sb = new StringBuilder();
            foreach (var l in lines) sb.Append(l).Append(nl);
            return sb.ToString();
        }

        // ---------- insertion

        /// <param name="afterIndex">-1 = at the beginning, otherwise index of the step after which to insert</param>
        public static InsertPlan PlanInsert(string text, RecipeLayout lay, int afterIndex, ProcInfo proc, SnippetOptions opt)
        {
            if (lay.Error != null) throw new InvalidOperationException(lay.Error);
            if (opt == null) opt = new SnippetOptions();
            string snippet = lay.IsYaml
                ? BuildYamlSnippet(proc, lay.ItemIndent, opt, lay.Newline)
                : BuildPlistSnippet(proc, lay.ItemIndent, lay.IndentUnit, opt, lay.Newline);
            return PlanInsertSnippet(text, lay, afterIndex, snippet);
        }

        /// <summary>Inserts a step taken from a real recipe (converted to the format of this recipe if necessary).</summary>
        public static InsertPlan PlanInsertExample(string text, RecipeLayout lay, int afterIndex, ExampleUse ex)
        {
            if (lay.Error != null) throw new InvalidOperationException(lay.Error);
            return PlanInsertSnippet(text, lay, afterIndex, BuildExampleSnippet(ex, lay));
        }

        /// <summary>The step as text in the format and indentation of the target recipe.</summary>
        public static string BuildExampleSnippet(ExampleUse ex, RecipeLayout lay)
        {
            string nl = lay.Newline;
            if (ex.IsYaml == lay.IsYaml)
            {
                var sb = new StringBuilder();
                foreach (var raw in ex.Snippet.Split('\n'))
                {
                    string line = raw.TrimEnd('\r', ' ', '\t');
                    if (line.Length == 0) { sb.Append(nl); continue; }
                    if (!lay.IsYaml && ex.IndentUnit.Length > 0 && ex.IndentUnit != lay.IndentUnit)
                    {
                        string ws = LeadingWs(line);
                        int levels = 0, p = 0;
                        while (p + ex.IndentUnit.Length <= ws.Length && ws.Substring(p, ex.IndentUnit.Length) == ex.IndentUnit) { levels++; p += ex.IndentUnit.Length; }
                        var ind = new StringBuilder();
                        for (int i = 0; i < levels; i++) ind.Append(lay.IndentUnit);
                        line = ind + ws.Substring(p) + line.Substring(ws.Length);
                    }
                    sb.Append(lay.ItemIndent).Append(line).Append(nl);
                }
                return sb.ToString();
            }
            if (ex.Step == null) throw new InvalidOperationException(L.T("Das Beispiel konnte nicht in das Format dieses Rezepts umgewandelt werden.", "The example could not be converted to the format of this recipe."));
            var lines = new List<string>();
            if (lay.IsYaml) EmitYamlItem(lines, lay.ItemIndent, OrderStep(ex.Step, true));
            else EmitPlistValue(lines, lay.ItemIndent, lay.IndentUnit, OrderStep(ex.Step, false));
            var res = new StringBuilder();
            foreach (var l in lines) res.Append(l).Append(nl);
            return res.ToString();
        }

        /// <summary>YAML: Processor, Comment, Arguments first; plist: Arguments, Comment, Processor (like plutil).</summary>
        private static PyDict OrderStep(PyDict step, bool yaml)
        {
            var order = yaml ? new[] { "Processor", "Comment", "Arguments" } : new[] { "Arguments", "Comment", "Processor" };
            var d = new PyDict();
            foreach (var k in order) if (step.Has(k)) d.Set(k, step.Get(k));
            foreach (var kv in step) if (!d.Has(kv.Key)) d.Set(kv.Key, kv.Value);
            return d;
        }

        private static void EmitYamlKV(List<string> o, string ind, string key, object v)
        {
            var d = v as PyDict;
            var l = (v is string) ? null : v as IList;
            if (d != null && d.Count > 0)
            {
                o.Add(ind + YamlKey(key) + ":");
                foreach (var kv in d) EmitYamlKV(o, ind + "  ", kv.Key, kv.Value);
            }
            else if (l != null && l.Count > 0)
            {
                o.Add(ind + YamlKey(key) + ":");
                foreach (var item in l) EmitYamlItem(o, ind, item);
            }
            else o.Add(ind + YamlKey(key) + ": " + YamlScalar(v));
        }

        private static void EmitYamlItem(List<string> o, string ind, object item)
        {
            var d = item as PyDict;
            var l = (item is string) ? null : item as IList;
            if (d != null && d.Count > 0)
            {
                var tmp = new List<string>();
                foreach (var kv in d) EmitYamlKV(tmp, ind + "  ", kv.Key, kv.Value);
                tmp[0] = ind + "- " + tmp[0].Substring(ind.Length + 2);
                o.AddRange(tmp);
            }
            else if (l != null && l.Count > 0)
            {
                o.Add(ind + "-");
                foreach (var x in l) EmitYamlItem(o, ind + "  ", x);
            }
            else o.Add(ind + "- " + YamlScalar(item));
        }

        /// <summary>Text of step <paramref name="index"/>, without the list indentation, "\n" line endings.</summary>
        public static string GetStepText(string text, RecipeLayout lay, int index)
        {
            var st = lay.Steps[index];
            int a = BlockStart(text, st);
            string block = text.Substring(a, st.InsertAfterOffset - a).Replace("\r\n", "\n").TrimEnd('\n', ' ', '\t');
            string ind = lay.ItemIndent ?? "";
            var sb = new StringBuilder();
            bool first = true;
            foreach (var line in block.Split('\n'))
            {
                if (!first) sb.Append('\n');
                first = false;
                if (ind.Length > 0 && line.StartsWith(ind)) sb.Append(line.Substring(ind.Length));
                else sb.Append(line.TrimStart(' ', '\t').Length == 0 ? "" : line.Substring(Math.Min(LeadingWs(line).Length, ind.Length)));
            }
            return sb.ToString();
        }

        private static InsertPlan PlanInsertSnippet(string text, RecipeLayout lay, int afterIndex, string snippet)
        {
            string nl = lay.Newline;
            if (afterIndex >= lay.Steps.Count) afterIndex = lay.Steps.Count - 1;
            var plan = new InsertPlan();
            plan.NewStepIndex = afterIndex + 1;
            string pre = "", post = "";

            if (!lay.HasProcess)
            {
                plan.Offset = lay.MissingOffset;
                plan.NewStepIndex = 0;
                if (lay.IsYaml)
                {
                    if (text.Length > 0 && !text.EndsWith("\n")) pre += nl;
                    if (text.Length > 0) pre += nl;
                    pre += "Process:" + nl;
                }
                else
                {
                    pre = lay.BaseIndent + "<key>Process</key>" + nl + lay.BaseIndent + "<array>" + nl;
                    post = lay.BaseIndent + "</array>" + nl;
                }
            }
            else if (lay.InlineEmpty)
            {
                plan.Offset = lay.InlineStart;
                plan.RemoveLength = lay.InlineLength;
                plan.NewStepIndex = 0;
                if (lay.IsYaml)
                {
                    pre = "Process:" + nl;
                    snippet = snippet.Substring(0, snippet.Length - nl.Length);
                }
                else
                {
                    pre = "<array>" + nl;
                    post = lay.BaseIndent + "</array>";
                }
            }
            else if (lay.Steps.Count == 0 || afterIndex < 0)
            {
                plan.Offset = lay.BeginOffset;
                plan.NewStepIndex = 0;
                if (lay.BeginNeedsNewline) pre = nl;
                if (lay.IsYaml && lay.Steps.Count > 0 && lay.BlankLineBetween) post = nl;
                post += lay.BeginSuffix;
            }
            else
            {
                var st = lay.Steps[afterIndex];
                plan.Offset = st.InsertAfterOffset;
                if (st.NeedsNewlineBefore) pre = nl;
                if (lay.IsYaml && lay.BlankLineBetween) pre += nl;
                if (!lay.IsYaml && st.NeedsNewlineBefore) post = lay.BaseIndent;
            }

            plan.Text = pre + snippet + post;
            plan.SelectStart = pre.Length;
            plan.SelectLength = snippet.TrimEnd('\r', '\n').Length;
            return plan;
        }

        private static int BlockStart(string text, StepInfo st)
        {
            int ls = LineStartOf(text, st.StartOffset);
            return text.Substring(ls, st.StartOffset - ls).Trim().Length == 0 ? ls : st.StartOffset;
        }

        /// <summary>Removes step <paramref name="index"/> (incl. one following blank line).</summary>
        public static InsertPlan PlanDelete(string text, RecipeLayout lay, int index)
        {
            if (lay.Error != null) throw new InvalidOperationException(lay.Error);
            var st = lay.Steps[index];
            int a = BlockStart(text, st), b = st.InsertAfterOffset;
            if (st.NeedsNewlineBefore)
            {
                // last line of the file: also remove the newline before the block
                while (a > 0 && (text[a - 1] == '\n' || text[a - 1] == '\r')) a--;
            }
            else if (index + 1 < lay.Steps.Count)
            {
                int e = EndOfLineIfOnlyWs(text, b);
                if (lay.IsYaml && e >= 0 && e - b <= 2) b = e; // one blank separator line
            }
            else if (index > 0)
            {
                // last step: also remove the blank separator lines before it
                int prevEnd = lay.Steps[index - 1].InsertAfterOffset;
                if (prevEnd <= a && text.Substring(prevEnd, a - prevEnd).Trim().Length == 0) a = prevEnd;
            }
            var plan = new InsertPlan();
            plan.Offset = a;
            plan.RemoveLength = b - a;
            plan.Text = "";
            plan.NewStepIndex = Math.Min(index, lay.Steps.Count - 2);
            return plan;
        }

        /// <summary>Swaps step <paramref name="index"/> with its neighbour (direction -1 = up, +1 = down).</summary>
        public static InsertPlan PlanMove(string text, RecipeLayout lay, int index, int direction)
        {
            if (lay.Error != null) throw new InvalidOperationException(lay.Error);
            int i = direction < 0 ? index - 1 : index;
            if (i < 0 || i + 1 >= lay.Steps.Count) return null;
            var s1 = lay.Steps[i];
            var s2 = lay.Steps[i + 1];
            int a1 = BlockStart(text, s1), e1 = s1.InsertAfterOffset;
            int a2 = BlockStart(text, s2), e2 = s2.InsertAfterOffset;
            if (s1.NeedsNewlineBefore || a2 < e1) return null;
            string nl = lay.Newline;
            string A = text.Substring(a1, e1 - a1);
            string between = text.Substring(e1, a2 - e1);
            string B = text.Substring(a2, e2 - a2);
            bool bHasNl = B.EndsWith("\n");
            if (!bHasNl) { B += nl; A = A.Substring(0, A.Length - (A.EndsWith("\r\n") ? 2 : 1)); }
            var plan = new InsertPlan();
            plan.Offset = a1;
            plan.RemoveLength = e2 - a1;
            plan.Text = B + between + A;
            plan.NewStepIndex = direction < 0 ? index - 1 : index + 1;
            plan.SelectStart = direction < 0 ? 0 : B.Length + between.Length;
            plan.SelectLength = (direction < 0 ? B : A).TrimEnd('\r', '\n').Length;
            return plan;
        }

        public static string ApplyPlan(string text, InsertPlan plan)
        {
            return text.Substring(0, plan.Offset) + plan.Text + text.Substring(plan.Offset + plan.RemoveLength);
        }
    }

    // ------------------------------------------------------------------ Examples from real recipes

    /// <summary>One use of a processor in a real recipe.</summary>
    public class ExampleUse
    {
        public string SourceName { get; set; }
        public string RecipePath { get; set; }
        public string RelPath { get; set; }
        public string WebUrl { get; set; }
        public string RecipeIdentifier { get; set; }
        public string Processor { get; set; }
        public int StepIndex { get; set; }
        public int StepCount { get; set; }
        public int Line { get; set; }
        public bool IsYaml { get; set; }
        public string IndentUnit { get; set; }
        /// <summary>Step text without list indentation, "\n" line endings.</summary>
        public string Snippet { get; set; }
        /// <summary>Parsed step, null if it could not be parsed.</summary>
        public PyDict Step { get; set; }
        public List<string> ArgNames { get; set; }
        /// <summary>Number of uses of the same processor with exactly the same argument names.</summary>
        public int Typicality { get; set; }
        public string RecipeFile { get { return Path.GetFileName(RecipePath ?? ""); } }

        public string Display
        {
            get
            {
                int n = ArgNames == null ? 0 : ArgNames.Count;
                return RecipeFile + L.T("  –  Schritt ", "  –  step ") + (StepIndex + 1) + "/" + StepCount + ", " + n + (n == 1 ? " Argument" : L.T(" Argumente", " arguments"));
            }
        }

        public PyDict Arguments { get { return Step == null ? null : Step.Get("Arguments") as PyDict; } }
    }

    public class ExampleIndex
    {
        private readonly Dictionary<string, List<ExampleUse>> byProc = new Dictionary<string, List<ExampleUse>>(StringComparer.OrdinalIgnoreCase);
        public int RecipeCount { get; private set; }
        public int UseCount { get; private set; }
        public List<string> Errors { get; private set; }

        private readonly HashSet<string> identifiers = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

        public ExampleIndex() { Errors = new List<string>(); }

        /// <summary>Identifiers of all indexed recipes, sorted (candidates for ParentRecipe).</summary>
        public List<string> RecipeIdentifiers
        {
            get
            {
                var l = new List<string>(identifiers);
                l.Sort(StringComparer.OrdinalIgnoreCase);
                return l;
            }
        }

        public static bool IsRecipeFile(string path)
        {
            string n = Path.GetFileName(path).ToLowerInvariant();
            return n.EndsWith(".recipe") || n.EndsWith(".recipe.yaml") || n.EndsWith(".recipe.plist");
        }

        /// <param name="webBase">e.g. https://github.com/owner/repo/blob/branch/ (or null)</param>
        public void AddFolder(string root, string sourceName, string webBase)
        {
            if (!Directory.Exists(root)) return;
            string full = Path.GetFullPath(root).TrimEnd('\\', '/') + Path.DirectorySeparatorChar;
            foreach (var f in Directory.EnumerateFiles(root, "*", SearchOption.AllDirectories))
            {
                if (!IsRecipeFile(f)) continue;
                string rel = Path.GetFullPath(f).Substring(full.Length).Replace('\\', '/');
                if (rel.StartsWith(".") || rel.Contains("/.")) continue;
                try { AddRecipe(f, File.ReadAllText(f), sourceName, rel, webBase); }
                catch (Exception e) { Errors.Add(rel + ": " + e.Message); }
            }
        }

        public void AddRecipe(string path, string text, string sourceName, string relPath, string webBase)
        {
            text = text.TrimStart('﻿');
            var lay = RecipeEditor.Analyze(text);
            if (lay.Error != null) return;
            RecipeCount++;
            string ident = null;
            var im = Regex.Match(text, lay.IsYaml ? @"(?m)^Identifier[ \t]*:[ \t]*['""]?([^'""\r\n#]+?)['""]?[ \t]*(#.*)?\r?$" : @"<key>\s*Identifier\s*</key>\s*<string>\s*([^<]+?)\s*</string>");
            if (im.Success) { ident = im.Groups[1].Value.Trim(); identifiers.Add(ident); }
            for (int i = 0; i < lay.Steps.Count; i++)
            {
                var st = lay.Steps[i];
                if (string.IsNullOrEmpty(st.Processor) || st.Processor == "?") continue;
                var u = new ExampleUse();
                u.SourceName = sourceName;
                u.RecipePath = path;
                u.RelPath = relPath;
                u.RecipeIdentifier = ident;
                u.Processor = st.Processor;
                u.StepIndex = i;
                u.StepCount = lay.Steps.Count;
                u.Line = st.Line;
                u.IsYaml = lay.IsYaml;
                u.IndentUnit = lay.IndentUnit ?? "";
                u.Snippet = RecipeEditor.GetStepText(text, lay, i);
                if (webBase != null) u.WebUrl = webBase + EscapePath(relPath) + "#L" + (st.Line + 1);
                try { u.Step = (lay.IsYaml ? FirstItem(MiniYaml.Parse(u.Snippet)) : PlistReader.ParseFragment(u.Snippet)) as PyDict; }
                catch (Exception) { u.Step = null; }
                u.ArgNames = new List<string>();
                var args = u.Arguments;
                if (args != null) foreach (var kv in args) u.ArgNames.Add(kv.Key);
                List<ExampleUse> list;
                if (!byProc.TryGetValue(u.Processor, out list)) { list = new List<ExampleUse>(); byProc[u.Processor] = list; }
                list.Add(u);
                UseCount++;
            }
        }

        private static object FirstItem(object o)
        {
            var l = o as IList;
            return (l != null && !(o is string) && l.Count > 0) ? l[0] : o;
        }

        private static string EscapePath(string rel)
        {
            var parts = rel.Split('/');
            for (int i = 0; i < parts.Length; i++) parts[i] = Uri.EscapeDataString(parts[i]);
            return string.Join("/", parts);
        }

        /// <summary>Computes typicality and sorts every list (most typical first).</summary>
        public void Finish()
        {
            foreach (var list in byProc.Values)
            {
                var sig = new Dictionary<string, int>();
                foreach (var u in list)
                {
                    string s = Signature(u);
                    int c; sig.TryGetValue(s, out c); sig[s] = c + 1;
                }
                foreach (var u in list) u.Typicality = sig[Signature(u)];
                list.Sort(delegate (ExampleUse a, ExampleUse b)
                {
                    int c = b.Typicality.CompareTo(a.Typicality);
                    if (c == 0) c = b.ArgNames.Count.CompareTo(a.ArgNames.Count);
                    if (c == 0) c = string.Compare(a.RelPath, b.RelPath, StringComparison.OrdinalIgnoreCase);
                    return c;
                });
            }
        }

        private static string Signature(ExampleUse u)
        {
            var n = new List<string>(u.ArgNames);
            n.Sort(StringComparer.Ordinal);
            return string.Join("|", n.ToArray());
        }

        /// <summary>
        /// Uses of exactly this processor identifier. If there are none, uses of a processor with the same
        /// name from another shared-processor repo (e.g. com.github.sebtomasi.SharedProcessors/TextSubstituer).
        /// </summary>
        public List<ExampleUse> For(ProcInfo p)
        {
            List<ExampleUse> list;
            if (p == null) return new List<ExampleUse>();
            if (byProc.TryGetValue(p.Identifier, out list)) return list;
            var res = new List<ExampleUse>();
            if (p.Identifier.IndexOf('/') < 0) return res;
            foreach (var kv in byProc)
            {
                int i = kv.Key.LastIndexOf('/');
                if (i >= 0 && string.Equals(kv.Key.Substring(i + 1), p.Name, StringComparison.OrdinalIgnoreCase)) res.AddRange(kv.Value);
            }
            return res;
        }

        /// <summary>Sets ProcInfo.ExampleCount and per argument how often it is used and its most common value.</summary>
        public void ApplyStats(IEnumerable<ProcInfo> procs)
        {
            foreach (var p in procs)
            {
                var list = For(p);
                p.ExampleCount = list.Count;
                foreach (var iv in p.Inputs)
                {
                    iv.UsedCount = 0;
                    iv.ExampleValue = "";
                    var counts = new Dictionary<string, int>();
                    foreach (var u in list)
                    {
                        var args = u.Arguments;
                        if (args == null || !args.Has(iv.Name)) continue;
                        iv.UsedCount++;
                        string v = ShortValue(args.Get(iv.Name));
                        int c; counts.TryGetValue(v, out c); counts[v] = c + 1;
                    }
                    int best = 0;
                    foreach (var kv in counts) if (kv.Value > best) { best = kv.Value; iv.ExampleValue = kv.Key; }
                    if (best > 1 && counts.Count > 1) iv.ExampleValue += "  (" + best + "×)";
                }
            }
        }

        public static string ShortValue(object v)
        {
            if (v == null) return "''";
            if (v is PyDict) return ((PyDict)v).Count == 0 ? "{}" : "{…}";
            if (v is IList && !(v is string)) return ((IList)v).Count == 0 ? "[]" : "[…]";
            string s = v is bool ? (((bool)v) ? "true" : "false") : Convert.ToString(v, CultureInfo.InvariantCulture);
            s = s.Replace("\r", "").Replace("\n", "⏎");
            return s.Length > 60 ? s.Substring(0, 57) + "…" : s;
        }
    }

    /// <summary>Reads the YAML subset used in AutoPkg recipes (block mappings / sequences, plain, quoted and block scalars).</summary>
    public class MiniYaml
    {
        private readonly List<string> L;
        private int pos;

        private MiniYaml(string text) { L = new List<string>(text.Replace("\r\n", "\n").Replace('\r', '\n').Split('\n')); }

        public static object Parse(string text)
        {
            var y = new MiniYaml(text);
            object r = y.Node(0);
            y.SkipBlank();
            if (y.pos < y.L.Count) throw new FormatException(AutoPkgInserter.L.T("YAML: unerwarteter Inhalt in Zeile ", "YAML: unexpected content in line ") + (y.pos + 1));
            return r;
        }

        private static readonly Regex KeyRx = new Regex(@"^('(?:[^']|'')*'|""(?:[^""\\]|\\.)*""|[^\s'""#\[\]{},&*!|>%@`][^#]*?)[ \t]*:(?:[ \t]+|$)");

        private static int Indent(string s) { int i = 0; while (i < s.Length && s[i] == ' ') i++; return i; }
        private static bool Blank(string s) { string t = s.Trim(); return t.Length == 0 || t.StartsWith("#"); }
        private static bool IsSeq(string t) { return t == "-" || t.StartsWith("- ") || t.StartsWith("-\t"); }
        private void SkipBlank() { while (pos < L.Count && Blank(L[pos])) pos++; }

        private object Node(int minIndent)
        {
            SkipBlank();
            if (pos >= L.Count) return null;
            int ind = Indent(L[pos]);
            if (ind < minIndent) return null;
            string t = L[pos].Substring(ind);
            if (IsSeq(t)) return Seq(ind);
            if (KeyRx.IsMatch(t)) return Map(ind);
            pos++;
            return Scalar(Continue(StripComment(t), ind - 1));
        }

        private List<object> Seq(int ind)
        {
            var list = new List<object>();
            while (true)
            {
                SkipBlank();
                if (pos >= L.Count || Indent(L[pos]) != ind) break;
                string t = L[pos].Substring(ind);
                if (!IsSeq(t)) break;
                string rest = t.Substring(1);
                int restInd = ind + 1 + Indent(rest.Replace('\t', ' '));
                rest = rest.Trim(' ', '\t');
                if (rest.Length == 0 || rest.StartsWith("#")) { pos++; list.Add(Node(ind + 1)); }
                else { L[pos] = new string(' ', restInd) + rest; list.Add(Node(restInd)); }
            }
            return list;
        }

        private PyDict Map(int ind)
        {
            var d = new PyDict();
            while (true)
            {
                SkipBlank();
                if (pos >= L.Count || Indent(L[pos]) != ind) break;
                string t = L[pos].Substring(ind);
                var m = KeyRx.Match(t);
                if (!m.Success) break;
                string key = Unquote(m.Groups[1].Value.Trim());
                string v = StripComment(t.Substring(m.Length)).Trim();
                pos++;
                if (v.Length == 0)
                {
                    SkipBlank();
                    object val = null;
                    if (pos < L.Count)
                    {
                        int ni = Indent(L[pos]);
                        if (ni > ind) val = Node(ind + 1);
                        else if (ni == ind && IsSeq(L[pos].Substring(ni))) val = Seq(ind);
                    }
                    d.Set(key, val);
                }
                else if (v[0] == '|' || v[0] == '>') d.Set(key, BlockScalar(ind, v));
                else d.Set(key, Scalar(Continue(v, ind)));
            }
            return d;
        }

        /// <summary>Joins continuation lines of a multi-line flow scalar (indented deeper than <paramref name="ind"/>).</summary>
        private string Continue(string v, int ind)
        {
            while (pos < L.Count && L[pos].Trim().Length > 0 && Indent(L[pos]) > ind && !L[pos].Trim().StartsWith("#")
                   && (v.StartsWith("'") || v.StartsWith("\"") ? !ClosedQuote(v) : true))
            {
                string t = L[pos].Trim();
                if (!(v.StartsWith("'") || v.StartsWith("\"")) && (KeyRx.IsMatch(t) || IsSeq(t))) break;
                v = v + " " + StripComment(t);
                pos++;
            }
            return v;
        }

        private static bool ClosedQuote(string v)
        {
            if (v.Length < 2) return false;
            char q = v[0];
            if (q == '\'')
            {
                int i = 1;
                while (i < v.Length) { if (v[i] == '\'') { if (i + 1 < v.Length && v[i + 1] == '\'') { i += 2; continue; } return true; } i++; }
                return false;
            }
            for (int i = 1; i < v.Length; i++) { if (v[i] == '\\') { i++; continue; } if (v[i] == '"') return true; }
            return false;
        }

        private string BlockScalar(int ind, string header)
        {
            bool folded = header[0] == '>';
            char chomp = header.IndexOf('-') > 0 ? '-' : header.IndexOf('+') > 0 ? '+' : ' ';
            var lines = new List<string>();
            int contentIndent = -1;
            while (pos < L.Count)
            {
                string s = L[pos];
                if (s.Trim().Length == 0) { lines.Add(""); pos++; continue; }
                int i = Indent(s);
                if (i <= ind) break;
                if (contentIndent < 0) contentIndent = i;
                if (i < contentIndent) break;
                lines.Add(s.Substring(contentIndent));
                pos++;
            }
            int trailing = 0;
            while (lines.Count > 0 && lines[lines.Count - 1].Length == 0) { lines.RemoveAt(lines.Count - 1); trailing++; }
            var sb = new StringBuilder();
            for (int i = 0; i < lines.Count; i++)
            {
                if (i > 0) sb.Append(folded && lines[i].Length > 0 && lines[i - 1].Length > 0 && !lines[i].StartsWith(" ") ? " " : "\n");
                sb.Append(lines[i]);
            }
            if (chomp == '+') { sb.Append('\n'); sb.Append(new string('\n', trailing)); }
            else if (chomp == ' ' && lines.Count > 0) sb.Append('\n');
            return sb.ToString();
        }

        private static string StripComment(string s)
        {
            char q = '\0';
            for (int i = 0; i < s.Length; i++)
            {
                char c = s[i];
                if (q != '\0')
                {
                    if (q == '"' && c == '\\') { i++; continue; }
                    if (c == q) q = '\0';
                    continue;
                }
                if ((c == '\'' || c == '"') && (i == 0 || s[i - 1] == ' ' || s[i - 1] == '\t' || s[i - 1] == '[' || s[i - 1] == ',' || s[i - 1] == '{')) { q = c; continue; }
                if (c == '#' && (i == 0 || s[i - 1] == ' ' || s[i - 1] == '\t')) return s.Substring(0, i).TrimEnd();
            }
            return s.TrimEnd();
        }

        private static string Unquote(string s)
        {
            if (s.Length >= 2 && s[0] == '\'' && s[s.Length - 1] == '\'') return s.Substring(1, s.Length - 2).Replace("''", "'");
            if (s.Length >= 2 && s[0] == '"' && s[s.Length - 1] == '"') return Unescape(s.Substring(1, s.Length - 2));
            return s;
        }

        private static string Unescape(string s)
        {
            var sb = new StringBuilder();
            for (int i = 0; i < s.Length; i++)
            {
                char c = s[i];
                if (c != '\\' || i + 1 >= s.Length) { sb.Append(c); continue; }
                char n = s[++i];
                switch (n)
                {
                    case 'n': sb.Append('\n'); break;
                    case 't': sb.Append('\t'); break;
                    case 'r': sb.Append('\r'); break;
                    case '0': sb.Append('\0'); break;
                    case 'u':
                        if (i + 4 < s.Length) { sb.Append((char)Convert.ToInt32(s.Substring(i + 1, 4), 16)); i += 4; }
                        break;
                    default: sb.Append(n); break;
                }
            }
            return sb.ToString();
        }

        private static readonly Regex IntRx = new Regex(@"^[-+]?\d+$");
        private static readonly Regex FloatRx = new Regex(@"^[-+]?(\d+\.\d*|\.\d+|\d+)([eE][-+]?\d+)?$");

        private static object Scalar(string v)
        {
            v = v.Trim();
            if (v.Length == 0 || v == "~" || v == "null" || v == "Null" || v == "NULL") return null;
            if (v[0] == '\'' || v[0] == '"') return Unquote(v);
            if (v == "[]") return new List<object>();
            if (v == "{}") return new PyDict();
            if (v[0] == '[' && v[v.Length - 1] == ']')
            {
                var l = new List<object>();
                foreach (var part in SplitFlow(v.Substring(1, v.Length - 2))) l.Add(Scalar(part));
                return l;
            }
            if (v[0] == '{' && v[v.Length - 1] == '}')
            {
                var d = new PyDict();
                foreach (var part in SplitFlow(v.Substring(1, v.Length - 2)))
                {
                    int c = part.IndexOf(':');
                    if (c < 0) d.Set(Unquote(part.Trim()), null);
                    else d.Set(Unquote(part.Substring(0, c).Trim()), Scalar(part.Substring(c + 1)));
                }
                return d;
            }
            switch (v.ToLowerInvariant())
            {
                case "true": case "yes": case "on": return true;
                case "false": case "no": case "off": return false;
            }
            long n;
            if (IntRx.IsMatch(v) && long.TryParse(v, NumberStyles.Integer, CultureInfo.InvariantCulture, out n)) return n;
            double dbl;
            if (FloatRx.IsMatch(v) && v.IndexOf('.') >= 0 && double.TryParse(v, NumberStyles.Float, CultureInfo.InvariantCulture, out dbl)) return dbl;
            return v;
        }

        private static List<string> SplitFlow(string s)
        {
            var parts = new List<string>();
            int depth = 0; char q = '\0'; int start = 0;
            for (int i = 0; i < s.Length; i++)
            {
                char c = s[i];
                if (q != '\0') { if (c == q) q = '\0'; continue; }
                if (c == '\'' || c == '"') q = c;
                else if (c == '[' || c == '{') depth++;
                else if (c == ']' || c == '}') depth--;
                else if (c == ',' && depth == 0) { parts.Add(s.Substring(start, i - start)); start = i + 1; }
            }
            string last = s.Substring(start);
            if (last.Trim().Length > 0 || parts.Count > 0) parts.Add(last);
            parts.RemoveAll(delegate (string p) { return p.Trim().Length == 0; });
            return parts;
        }
    }

    /// <summary>Reads plist values (dict, array, string, integer, real, true/false, date, data).</summary>
    public static class PlistReader
    {
        public static object ParseFragment(string xml)
        {
            var settings = new System.Xml.XmlReaderSettings();
            settings.DtdProcessing = System.Xml.DtdProcessing.Ignore;
            settings.XmlResolver = null;
            settings.ConformanceLevel = System.Xml.ConformanceLevel.Fragment;
            var doc = new System.Xml.XmlDocument();
            doc.XmlResolver = null;
            doc.PreserveWhitespace = true;   // keep <string> </string>
            using (var r = System.Xml.XmlReader.Create(new StringReader("<root>" + xml + "</root>"), settings)) doc.Load(r);
            foreach (System.Xml.XmlNode n in doc.DocumentElement.ChildNodes)
                if (n is System.Xml.XmlElement) return Value((System.Xml.XmlElement)n);
            return null;
        }

        private static object Value(System.Xml.XmlElement e)
        {
            switch (e.Name)
            {
                case "dict":
                    var d = new PyDict();
                    string key = null;
                    foreach (System.Xml.XmlNode n in e.ChildNodes)
                    {
                        var c = n as System.Xml.XmlElement;
                        if (c == null) continue;
                        if (c.Name == "key") key = c.InnerText;
                        else if (key != null) { d.Set(key, Value(c)); key = null; }
                    }
                    return d;
                case "array":
                    var l = new List<object>();
                    foreach (System.Xml.XmlNode n in e.ChildNodes)
                        if (n is System.Xml.XmlElement) l.Add(Value((System.Xml.XmlElement)n));
                    return l;
                case "integer":
                    long v;
                    return long.TryParse(e.InnerText.Trim(), NumberStyles.Integer, CultureInfo.InvariantCulture, out v) ? (object)v : e.InnerText;
                case "real":
                    double dv;
                    return double.TryParse(e.InnerText.Trim(), NumberStyles.Float, CultureInfo.InvariantCulture, out dv) ? (object)dv : e.InnerText;
                case "true": return true;
                case "false": return false;
                default: return e.InnerText;
            }
        }
    }

    /// <summary>Downloads many small files in parallel (used for the example recipes).</summary>
    public static class ParallelDownloader
    {
        // number of finished files (ok or failed) of the running download, for the progress display
        private static int completed;
        public static int Completed { get { return System.Threading.Thread.VolatileRead(ref completed); } }

        // runs Download in the background so the UI can show progress
        public static System.Threading.Tasks.Task<string[]> DownloadAsync(string[] urls, string[] targets, string userAgent, int parallel)
        {
            System.Threading.Interlocked.Exchange(ref completed, 0);
            return System.Threading.Tasks.Task.Run(() => Download(urls, targets, userAgent, parallel));
        }

        public static string[] Download(string[] urls, string[] targets, string userAgent, int parallel)
        {
            System.Net.ServicePointManager.DefaultConnectionLimit = Math.Max(System.Net.ServicePointManager.DefaultConnectionLimit, parallel);
            var errors = new System.Collections.Concurrent.ConcurrentBag<string>();
            var po = new System.Threading.Tasks.ParallelOptions();
            po.MaxDegreeOfParallelism = parallel;
            System.Threading.Tasks.Parallel.For(0, urls.Length, po, delegate (int i)
            {
                try
                {
                    Directory.CreateDirectory(Path.GetDirectoryName(targets[i]));
                    using (var wc = new System.Net.WebClient())
                    {
                        wc.Headers.Add("User-Agent", userAgent);
                        wc.DownloadFile(urls[i], targets[i]);
                    }
                }
                catch (Exception e)
                {
                    errors.Add(urls[i] + ": " + e.Message);
                    try { if (File.Exists(targets[i])) File.Delete(targets[i]); } catch (Exception) { }
                }
                finally { System.Threading.Interlocked.Increment(ref completed); }
            });
            return errors.ToArray();
        }
    }
}
