// Syntax highlighting for a plain WPF TextBox (YAML and plist/XML).
// The TextBox keeps doing all editing (undo, selection, caret); its own text is made transparent and an
// adorner draws the coloured text on top, every run exactly at the position the TextBox reports for it.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Text.RegularExpressions;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Documents;
using System.Windows.Media;
using System.Windows.Threading;

namespace AutoPkgInserter
{
    public enum HlKind : byte { Text, Key, Str, Num, Comment, Var, Punct, Proc, Tag, Attr, Meta }

    public static class SyntaxTokenizer
    {
        static readonly Regex VarRx = new Regex(@"%[A-Za-z_][A-Za-z0-9_]*%", RegexOptions.Compiled);
        static readonly Regex NumRx = new Regex(@"^(?:[-+]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][-+]?\d+)?|0x[0-9a-fA-F]+|true|false|True|False|TRUE|FALSE|yes|no|Yes|No|null|Null|NULL|~)$", RegexOptions.Compiled);

        public static bool LooksLikeXml(string t)
        {
            int i = 0;
            while (i < t.Length && (char.IsWhiteSpace(t[i]) || t[i] == '﻿')) i++;
            return i < t.Length && t[i] == '<';
        }

        /// <summary>One kind per character of the text.</summary>
        public static HlKind[] Tokenize(string t)
        {
            var k = new HlKind[t.Length];
            if (LooksLikeXml(t)) Xml(t, k); else Yaml(t, k);
            return k;
        }

        static void Fill(HlKind[] k, int s, int e, HlKind kind)
        {
            if (s < 0) s = 0;
            if (e > k.Length) e = k.Length;
            for (int i = s; i < e; i++) k[i] = kind;
        }

        static void Vars(string t, HlKind[] k, int s, int e)
        {
            if (e <= s) return;
            foreach (Match m in VarRx.Matches(t.Substring(s, e - s))) Fill(k, s + m.Index, s + m.Index + m.Length, HlKind.Var);
        }

        static bool At(string t, int i, string what)
        {
            return string.CompareOrdinal(t, i, what, 0, what.Length) == 0;
        }

        // ------------------------------------------------------------------ YAML

        static void Yaml(string t, HlKind[] k)
        {
            int pos = 0, blockIndent = -1, pendingIndent = 0;
            bool pending = false;
            while (true)
            {
                int eol = t.IndexOf('\n', pos);
                if (eol < 0) eol = t.Length;
                int end = eol;
                if (end > pos && t[end - 1] == '\r') end--;
                YamlLine(t, k, pos, end, ref blockIndent, ref pending, ref pendingIndent);
                if (eol >= t.Length) break;
                pos = eol + 1;
            }
        }

        static void YamlLine(string t, HlKind[] k, int s, int e, ref int blockIndent, ref bool pending, ref int pendingIndent)
        {
            int i = s;
            while (i < e && (t[i] == ' ' || t[i] == '\t')) i++;
            int indent = i - s;
            bool blank = i >= e;
            if (pending && !blank) { pending = false; if (indent > pendingIndent) blockIndent = pendingIndent; }
            if (blockIndent >= 0)
            {
                if (blank) return;
                if (indent > blockIndent) { Fill(k, i, e, HlKind.Str); Vars(t, k, i, e); return; }
                blockIndent = -1;
            }
            if (blank) return;
            if (t[i] == '#') { Fill(k, i, e, HlKind.Comment); return; }
            if (indent == 0 && (At(t, i, "---") || At(t, i, "...")) && (i + 3 >= e || t[i + 3] == ' '))
            {
                Fill(k, i, i + 3, HlKind.Meta);
                i += 3;
                while (i < e && t[i] == ' ') i++;
                if (i < e) YamlValue(t, k, i, e, null, indent, ref pending, ref pendingIndent);
                return;
            }
            int keyIndent = indent;
            while (i < e && t[i] == '-' && (i + 1 >= e || t[i + 1] == ' ' || t[i + 1] == '\t'))
            {
                k[i] = HlKind.Punct;
                i++;
                while (i < e && (t[i] == ' ' || t[i] == '\t')) i++;
                keyIndent = i - s;
            }
            if (i >= e) return;
            if (t[i] == '#') { Fill(k, i, e, HlKind.Comment); return; }
            string key = null;
            int colon = FindKeyColon(t, i, e);
            if (colon >= 0)
            {
                Fill(k, i, colon, HlKind.Key);
                k[colon] = HlKind.Punct;
                key = t.Substring(i, colon - i).Trim().Trim('"', '\'');
                i = colon + 1;
                while (i < e && (t[i] == ' ' || t[i] == '\t')) i++;
                if (i >= e) return;
            }
            YamlValue(t, k, i, e, key, keyIndent, ref pending, ref pendingIndent);
        }

        static int QuoteEnd(string t, int i, int e)
        {
            char q = t[i];
            int j = i + 1;
            while (j < e)
            {
                if (q == '"' && t[j] == '\\') { j += 2; continue; }
                if (t[j] == q)
                {
                    if (q == '\'' && j + 1 < e && t[j + 1] == '\'') { j += 2; continue; }
                    return j + 1;
                }
                j++;
            }
            return e;
        }

        static int FindKeyColon(string t, int i, int e)
        {
            char c = t[i];
            if (c == '"' || c == '\'')
            {
                int j = QuoteEnd(t, i, e);
                while (j < e && t[j] == ' ') j++;
                return j < e && t[j] == ':' && (j + 1 >= e || t[j + 1] == ' ' || t[j + 1] == '\t') ? j : -1;
            }
            if ("[{|>&*!%@`".IndexOf(c) >= 0) return -1;
            for (int j = i; j < e; j++)
            {
                if (t[j] == '#' && j > i && (t[j - 1] == ' ' || t[j - 1] == '\t')) return -1;
                if (t[j] == ':' && (j + 1 >= e || t[j + 1] == ' ' || t[j + 1] == '\t')) return j;
            }
            return -1;
        }

        static void TrailingComment(string t, HlKind[] k, int i, int e)
        {
            for (int j = i; j < e; j++)
                if (t[j] == '#' && (j == i || t[j - 1] == ' ' || t[j - 1] == '\t')) { Fill(k, j, e, HlKind.Comment); return; }
        }

        static void YamlValue(string t, HlKind[] k, int i, int e, string key, int keyIndent, ref bool pending, ref int pendingIndent)
        {
            char c = t[i];
            if (c == '"' || c == '\'')
            {
                int q = QuoteEnd(t, i, e);
                Fill(k, i, q, HlKind.Str);
                Vars(t, k, i, q);
                TrailingComment(t, k, q, e);
                return;
            }
            if (c == '|' || c == '>')
            {
                int j = i;
                while (j < e && t[j] != ' ' && t[j] != '\t' && t[j] != '#') j++;
                Fill(k, i, j, HlKind.Punct);
                TrailingComment(t, k, j, e);
                pending = true;
                pendingIndent = keyIndent;
                return;
            }
            if (c == '[' || c == '{')
            {
                int j = i;
                while (j < e)
                {
                    char d = t[j];
                    if (d == '"' || d == '\'') { int q = QuoteEnd(t, j, e); Fill(k, j, q, HlKind.Str); j = q; continue; }
                    if (d == '#' && j > i && t[j - 1] == ' ') { Fill(k, j, e, HlKind.Comment); break; }
                    if ("[]{},:".IndexOf(d) >= 0) k[j] = HlKind.Punct;
                    j++;
                }
                Vars(t, k, i, e);
                return;
            }
            int ve = e;
            for (int j = i; j < e; j++)
                if (t[j] == '#' && j > i && (t[j - 1] == ' ' || t[j - 1] == '\t')) { ve = j; break; }
            if (ve < e) Fill(k, ve, e, HlKind.Comment);
            int vt = ve;
            while (vt > i && (t[vt - 1] == ' ' || t[vt - 1] == '\t')) vt--;
            string v = t.Substring(i, vt - i);
            if (NumRx.IsMatch(v)) Fill(k, i, vt, HlKind.Num);
            else if (key == "Processor") Fill(k, i, vt, HlKind.Proc);
            else Vars(t, k, i, vt);
        }

        // ------------------------------------------------------------------ plist / XML

        static void Xml(string t, HlKind[] k)
        {
            int n = t.Length, i = 0;
            string open = null, lastKey = null;
            while (i < n)
            {
                if (t[i] == '<')
                {
                    if (At(t, i, "<!--"))
                    {
                        int c = t.IndexOf("-->", i + 4, StringComparison.Ordinal);
                        int end = c < 0 ? n : c + 3;
                        Fill(k, i, end, HlKind.Comment);
                        i = end;
                        continue;
                    }
                    if (At(t, i, "<![CDATA["))
                    {
                        int c = t.IndexOf("]]>", i, StringComparison.Ordinal);
                        int end = c < 0 ? n : c + 3;
                        Fill(k, i, end, HlKind.Str);
                        Fill(k, i, Math.Min(i + 9, n), HlKind.Punct);
                        if (c >= 0) Fill(k, c, end, HlKind.Punct);
                        i = end;
                        continue;
                    }
                    if (At(t, i, "<?") || At(t, i, "<!"))
                    {
                        int c = t.IndexOf('>', i);
                        int end = c < 0 ? n : c + 1;
                        Fill(k, i, end, HlKind.Meta);
                        i = end;
                        continue;
                    }
                    int j = i;
                    k[j++] = HlKind.Punct;
                    bool closing = false, selfClose = false;
                    if (j < n && t[j] == '/') { k[j++] = HlKind.Punct; closing = true; }
                    int ns = j;
                    while (j < n && !char.IsWhiteSpace(t[j]) && t[j] != '>' && t[j] != '/') j++;
                    string name = t.Substring(ns, j - ns);
                    Fill(k, ns, j, name == "true" || name == "false" ? HlKind.Num : HlKind.Tag);
                    while (j < n && t[j] != '>')
                    {
                        char c = t[j];
                        if (c == '"' || c == '\'')
                        {
                            int q = t.IndexOf(c, j + 1);
                            int qe = q < 0 ? n : q + 1;
                            Fill(k, j, qe, HlKind.Str);
                            j = qe;
                            continue;
                        }
                        if (c == '/') { k[j] = HlKind.Punct; selfClose = true; }
                        else if (c == '=') k[j] = HlKind.Punct;
                        else if (!char.IsWhiteSpace(c)) k[j] = HlKind.Attr;
                        j++;
                    }
                    if (j < n) k[j++] = HlKind.Punct;
                    open = closing || selfClose ? null : name;
                    if (!closing && !selfClose && name != "string") lastKey = name == "key" ? lastKey : null;
                    i = j;
                    continue;
                }
                int nx = t.IndexOf('<', i);
                if (nx < 0) nx = n;
                bool hasText = false;
                for (int j = i; j < nx; j++) if (!char.IsWhiteSpace(t[j])) { hasText = true; break; }
                if (hasText)
                {
                    HlKind kind = HlKind.Text;
                    if (open == "key") { kind = HlKind.Key; lastKey = t.Substring(i, nx - i).Trim(); }
                    else if (open == "string") { kind = lastKey == "Processor" ? HlKind.Proc : HlKind.Str; lastKey = null; }
                    else if (open == "integer" || open == "real" || open == "date") kind = HlKind.Num;
                    Fill(k, i, nx, kind);
                    if (kind != HlKind.Proc) Vars(t, k, i, nx);
                    for (int j = i; j < nx; j++)
                    {
                        if (t[j] != '&') continue;
                        int sc = t.IndexOf(';', j, Math.Min(12, nx - j));
                        if (sc > j) { Fill(k, j, sc + 1, HlKind.Meta); j = sc; }
                    }
                }
                i = nx;
            }
        }
    }

    public class SyntaxHighlightAdorner : Adorner
    {
        static readonly Brush[] Palette = MakePalette();

        static Brush[] MakePalette()
        {
            string[] hex = {
                "#1F1F1F", // Text
                "#0451A5", // Key
                "#A31515", // Str
                "#098658", // Num
                "#008000", // Comment
                "#AF00DB", // Var  (%NAME%)
                "#808080", // Punct
                "#B05A00", // Proc (Processor name)
                "#800000", // Tag
                "#C50F1F", // Attr
                "#7F7F7F", // Meta
            };
            var b = new Brush[hex.Length];
            for (int i = 0; i < hex.Length; i++)
            {
                b[i] = new SolidColorBrush((Color)ColorConverter.ConvertFromString(hex[i]));
                b[i].Freeze();
            }
            return b;
        }

        readonly TextBox tb;
        string text;
        HlKind[] kinds;
        bool dirty = true;
        readonly Dictionary<string, FormattedText> cache = new Dictionary<string, FormattedText>();
        double cacheDip;

        SyntaxHighlightAdorner(TextBox tb) : base(tb)
        {
            this.tb = tb;
            IsHitTestVisible = false;
            tb.TextChanged += delegate { dirty = true; Refresh(); };
            tb.AddHandler(ScrollViewer.ScrollChangedEvent, new ScrollChangedEventHandler(delegate { InvalidateVisual(); }));
            tb.SizeChanged += delegate { InvalidateVisual(); };
        }

        void Refresh()
        {
            InvalidateVisual();
            // the TextBox lays out the new text in the same pass; draw again once that is surely done
            Dispatcher.BeginInvoke(DispatcherPriority.Loaded, new Action(InvalidateVisual));
        }

        /// <summary>Colours the text of the TextBox. Safe to call before the TextBox is shown.</summary>
        public static void Attach(TextBox tb)
        {
            tb.Foreground = Brushes.Transparent;
            tb.CaretBrush = Brushes.Black;
            var ad = new SyntaxHighlightAdorner(tb);
            RoutedEventHandler ensure = delegate
            {
                var layer = AdornerLayer.GetAdornerLayer(tb);
                if (layer == null) return;
                var existing = layer.GetAdorners(tb);
                if (existing != null && Array.IndexOf(existing, ad) >= 0) return;
                layer.Add(ad);
                ad.Refresh();
            };
            tb.Loaded += ensure;
            if (tb.IsLoaded) ensure(tb, null);
        }

        static T FindChild<T>(DependencyObject o) where T : DependencyObject
        {
            for (int i = 0; i < VisualTreeHelper.GetChildrenCount(o); i++)
            {
                var c = VisualTreeHelper.GetChild(o, i);
                var r = c as T ?? FindChild<T>(c);
                if (r != null) return r;
            }
            return null;
        }

        Rect Viewport()
        {
            var p = FindChild<ScrollContentPresenter>(tb);
            if (p != null && p.IsVisible)
            {
                try { return p.TransformToAncestor(tb).TransformBounds(new Rect(p.RenderSize)); } catch (InvalidOperationException) { }
            }
            return new Rect(tb.RenderSize);
        }

        FormattedText Ft(string s, HlKind kind, Typeface tf, double size, TextFormattingMode mode, double dip)
        {
            if (dip != cacheDip || cache.Count > 4000) { cache.Clear(); cacheDip = dip; }
            string key = (char)('A' + (int)kind) + s;
            FormattedText ft;
            if (!cache.TryGetValue(key, out ft))
            {
                ft = new FormattedText(s, CultureInfo.InvariantCulture, FlowDirection.LeftToRight, tf, size,
                                       Palette[(int)kind], new NumberSubstitution(), mode, dip);
                cache[key] = ft;
            }
            return ft;
        }

        protected override void OnRender(DrawingContext dc)
        {
            if (!tb.IsVisible) return;
            if (dirty)
            {
                text = tb.Text ?? "";
                kinds = SyntaxTokenizer.Tokenize(text);
                dirty = false;
            }
            if (text.Length == 0) return;
            int first = tb.GetFirstVisibleLineIndex(), last = Math.Min(tb.GetLastVisibleLineIndex(), tb.LineCount - 1);
            if (first < 0 || last < first) return;
            var tf = new Typeface(tb.FontFamily, tb.FontStyle, tb.FontWeight, tb.FontStretch);
            double size = tb.FontSize;
            var mode = TextOptions.GetTextFormattingMode(tb);
            double dip = VisualTreeHelper.GetDpi(this).PixelsPerDip;
            if (tf.FontFamily != lastFamily || size != lastSize) { cache.Clear(); lastFamily = tf.FontFamily; lastSize = size; }

            dc.PushClip(new RectangleGeometry(Viewport()));
            try { DrawLines(dc, first, last, tf, size, mode, dip); }
            catch (ArgumentOutOfRangeException) { Dispatcher.BeginInvoke(DispatcherPriority.Background, new Action(InvalidateVisual)); }   // layout not up to date yet
            dc.Pop();
        }

        void DrawLines(DrawingContext dc, int first, int last, Typeface tf, double size, TextFormattingMode mode, double dip)
        {
            for (int line = first; line <= last; line++)
            {
                int start = tb.GetCharacterIndexFromLineIndex(line);
                if (start < 0 || start > text.Length) continue;
                int end = start + tb.GetLineLength(line);
                if (end > text.Length) end = text.Length;
                while (end > start && (text[end - 1] == '\n' || text[end - 1] == '\r')) end--;
                int i = start;
                while (i < end)
                {
                    char c = text[i];
                    if (c == ' ' || c == '\t') { i++; continue; }
                    // a run: same kind, no tab, no leading/trailing blanks
                    int j = i + 1;
                    while (j < end && kinds[j] == kinds[i] && text[j] != '\t') j++;
                    int je = j;
                    while (je > i && text[je - 1] == ' ') je--;
                    Rect r = tb.GetRectFromCharacterIndex(i);
                    if (!r.IsEmpty && !double.IsInfinity(r.X))
                        dc.DrawText(Ft(text.Substring(i, je - i), kinds[i], tf, size, mode, dip), new Point(r.X, r.Y));
                    i = j;
                }
            }
        }

        FontFamily lastFamily;
        double lastSize;
    }
}
