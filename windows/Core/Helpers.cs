using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;

namespace Larkhand;

public readonly record struct Unit(string Kind, double Size, double Offset);
public readonly record struct Box(int X, int Y, int Width, int Height);

/// <summary>Spoken amounts, arithmetic, units, lengths of time, keys, addresses, folder names. Pure logic.</summary>
public static class Helpers
{
    static readonly CultureInfo Inv = CultureInfo.InvariantCulture;
    static double Parse(string s) => double.Parse(s, NumberStyles.Float, Inv);

    public static double? Amount(IReadOnlyList<string> keys)
    {
        var words = keys.Where(k => k != "").ToList();
        if (words.Count == 0) return null;
        if (words.Count == 1 && Regex.IsMatch(words[0], @"^[+-]?([0-9]{1,15}(\.[0-9]*)?|\.[0-9]+)\z")) return Parse(words[0]);
        var all = string.Join(" ", words);
        if (all is "a half" or "half") return 0.5;
        if (all is "a dozen" or "dozen") return 12;
        if (words.Count >= 3 && words[^3] == "and" && words[^2] == "a" && words[^1] == "half" && words.IndexOf("and") == words.Count - 3
            && Amount(words.GetRange(0, words.Count - 3)) is double most) return most + 0.5;
        int at = words.IndexOf("point");
        if (at >= 0)
        {
            var whole = Amount(words.GetRange(0, at));
            if (whole == null && at > 0) return null;
            var digits = "";
            foreach (var w in words.Skip(at + 1))
            {
                if (Wording.Number(new[] { w }) is long d && d >= 0 && d < 10) digits += d;
                else if (Wording.WholeNumber(w) != null) digits += w;
                else return null;
            }
            return double.TryParse($"{(long)(whole ?? 0)}.{digits}", NumberStyles.AllowDecimalPoint | NumberStyles.AllowLeadingSign, Inv, out var v) ? v : null;
        }
        return Wording.Number(words);
    }

    /// <summary>"5.5 miles" becomes 5.5 and "miles"; the longest number at the start wins.</summary>
    public static (double N, string[] Left)? SplitAmount(string[] keys)
    {
        for (int cut = keys.Length - 1; cut > 0; cut--)
            if (Amount(keys[..cut]) is double n) return (n, keys[cut..]);
        var m = keys.Length > 0 ? Regex.Match(keys[0], @"^[0-9.]+") : Match.Empty;
        if (!m.Success || !double.TryParse(m.Value, NumberStyles.AllowDecimalPoint, Inv, out var v)) return null;
        var unit = keys[0][m.Length..];
        return (v, (unit == "" ? Array.Empty<string>() : new[] { unit }).Concat(keys.Skip(1)).ToArray());
    }

    public static string Show(double x)
    {
        if (double.IsNaN(x) || double.IsInfinity(x)) return "not a number";
        if (Math.Abs(x - Math.Round(x)) < 1e-9 && Math.Abs(x) < 1e15) return ((long)Math.Round(x)).ToString("#,##0", Inv);
        if (Math.Abs(x) >= 1) return Math.Round(x, 2).ToString("#,##0.##", Inv);
        return Parse(x.ToString("G3", Inv)).ToString("0.############", Inv);
    }

    // Arithmetic

    static readonly Dictionary<string, char> Simple = new()
    {
        ["plus"] = '+', ["+"] = '+', ["add"] = '+', ["added"] = '+', ["minus"] = '-', ["-"] = '-', ["less"] = '-', ["subtract"] = '-',
        ["times"] = '*', ["x"] = '*', ["\u00d7"] = '*', ["*"] = '*', ["multiplied"] = '*', ["divided"] = '/', ["over"] = '/', ["/"] = '/', ["\u00f7"] = '/',
    };
    static readonly Dictionary<string, string> Follow = new()
    {
        ["plus"] = "to", ["+"] = "to", ["add"] = "to", ["added"] = "to", ["times"] = "by", ["x"] = "by", ["*"] = "by", ["multiplied"] = "by",
        ["\u00d7"] = "by", ["divided"] = "by", ["over"] = "by", ["/"] = "by", ["\u00f7"] = "by",
    };
    static readonly HashSet<string> Skipped = new() { "what", "what's", "is", "equals", "equal", "the", "calculate", "compute", "how", "much", "?" };

    readonly record struct Token(double Value, char Op);   // Op '\0' means a number; 'r' is a square root, 'n' a minus sign

    static List<Token> Tokens(IReadOnlyList<string> k)
    {
        var o = new List<Token>();
        var words = new List<string>();
        bool Flush()
        {
            if (words.Count == 0) return true;
            var n = Amount(words);
            words.Clear();
            if (n == null) return false;
            o.Add(new(n.Value, '\0'));
            return true;
        }
        for (int i = 0; i < k.Count;)
        {
            string w = k[i], next = i + 1 < k.Count ? k[i + 1] : "";
            char op = '\0';
            int skip = 1;
            if (Simple.TryGetValue(w, out var s)) { op = s; skip = next != "" && Follow.TryGetValue(w, out var f) && f == next ? 2 : 1; }
            else if (w is "percent" or "%")
            {
                if (next != "of")
                {
                    if (!Flush()) return null;
                    o.Add(new(0.01, '\0'));
                    o.Add(new(0, '*'));
                    i++;
                    continue;
                }
                (op, skip) = ('%', 2);
            }
            else if (w is "squared" or "cubed")
            {
                if (!Flush()) return null;
                o.Add(new(0, '^'));
                o.Add(new(w == "squared" ? 2 : 3, '\0'));
                i++;
                continue;
            }
            else if (w == "power" || (w == "to" && next == "the"))
            {
                int j = i + 1;
                while (j < k.Count && k[j] is "the" or "power" or "of") j++;
                (op, skip) = ('^', j - i);
            }
            else if (w == "square" && next == "root") (op, skip) = ('r', i + 2 < k.Count && k[i + 2] == "of" ? 3 : 2);
            else if (w == "root") (op, skip) = ('r', next == "of" ? 2 : 1);
            else if (w == "negative") op = 'n';
            else if (Skipped.Contains(w)) { i++; continue; }
            if (op != '\0')
            {
                if (!Flush()) return null;
                o.Add(new(0, op));
                i += skip;
            }
            else { words.Add(w); i++; }
        }
        return Flush() && o.Any(t => t.Op == '\0') ? o : null;
    }

    public static double? Calculate(IReadOnlyList<string> keys)
    {
        var t = Tokens(keys);
        if (t == null || t.Count > 400) return null;
        int pos = 0;
        char Op() => pos < t.Count ? t[pos].Op : ' ';
        double? Primary()
        {
            if (pos >= t.Count) return null;
            var tok = t[pos++];
            if (tok.Op == '\0') return tok.Value;
            if (tok.Op is 'r' or 'n' or '-') return Primary() is double v ? tok.Op == 'r' ? (v >= 0 ? Math.Sqrt(v) : double.NaN) : -v : null;
            return null;
        }
        double? Power()
        {
            var v = Primary();
            while (v != null && Op() == '^') { pos++; if (Primary() is not double e) return null; v = Math.Pow(v.Value, e); }
            return v;
        }
        double? Product()
        {
            var v = Power();
            while (v != null && Op() is '*' or '/' or '%')
            {
                var c = Op();
                pos++;
                if (Power() is not double r) return null;
                v = c == '*' ? v * r : c == '%' ? v / 100 * r : r != 0 ? v / r : double.NaN;
            }
            return v;
        }
        var total = Product();
        while (total != null && Op() is '+' or '-')
        {
            var c = Op();
            pos++;
            if (Product() is not double r) return null;
            total = c == '+' ? total + r : total - r;
        }
        return total != null && pos == t.Count ? total : null;
    }

    public static List<string> CalcKeys(IEnumerable<string> keys, string first) =>
        (first == "square" ? new[] { "square", "root", "of" } : Array.Empty<string>()).Concat(keys).ToList();

    // Units and time

    static readonly Dictionary<string, Unit> Units = Shared.Words.GetProperty("units").EnumerateObject()
        .ToDictionary(p => p.Name, p => new Unit(p.Value[0].GetString(), p.Value[1].GetDouble(), p.Value[2].GetDouble()));

    static Unit? FindUnit(IEnumerable<string> words)
    {
        var w = words.Where(x => x is not ("degree" or "degrees" or "a" or "an" or "the")).ToList();
        if (w.Count > 0 && w[0] == "per") w.RemoveAt(0);
        return Units.TryGetValue(string.Join(" ", w), out var u) ? u : null;
    }

    public static string UnitName(IEnumerable<string> words) => string.Join(" ", words.Where(w => w is not ("degree" or "degrees")));

    public static double Convert(double n, Unit a, Unit b) => (n * a.Size + a.Offset - b.Offset) / b.Size;

    /// <summary>Amount, from, to and the words of "from", or null when the words aren't two units of the same kind.</summary>
    public static (double N, Unit From, Unit To, string[] Words)? Conversion(string[] what, string[] target)
    {
        var parts = SplitAmount(what);
        if (parts == null && what.Length > 0 && what[0] is "a" or "an" or "one") parts = (1, what[1..]);
        if (parts == null || FindUnit(parts.Value.Left) is not Unit a || FindUnit(target) is not Unit b || a.Kind != b.Kind) return null;
        return (parts.Value.N, a, b, parts.Value.Left);
    }

    static int TimeWord(string w) => w switch
    {
        "second" or "seconds" or "sec" or "secs" => 1,
        "minute" or "minutes" or "min" or "mins" => 60,
        "hour" or "hours" or "hr" or "hrs" => 3600,
        _ => 0,
    };

    public static double? Seconds(IEnumerable<string> keys)
    {
        var k = keys.Where(w => w is not ("and" or "for" or "the")).ToList();
        var all = string.Join(" ", k);
        if (all is "half an hour" or "half hour") return 1800;
        if (all is "quarter of an hour" or "quarter hour" or "a quarter of an hour") return 900;
        var tail = k.LastOrDefault(w => w.StartsWith("hour", StringComparison.Ordinal) || w.StartsWith("min", StringComparison.Ordinal));
        double last = tail == null ? 0 : tail.StartsWith("hour", StringComparison.Ordinal) ? 3600 : 60, total = 0;
        var pending = new List<string>();
        bool saw = false;
        foreach (var w in k)
        {
            if (TimeWord(w) is int size && size > 0)
            {
                var n = pending.Count > 0 ? Amount(pending) : 1;
                if (n == null) return null;
                total += n.Value * size;
                pending.Clear();
                saw = true;
            }
            else if (w == "half" && saw && pending.Count == 0 && last > 0) total += 0.5 * last;
            else if (w is "a" or "an" && pending.Count == 0) continue;
            else pending.Add(w);
        }
        return saw && total > 0 && pending.Count == 0 ? total : null;
    }

    public static string SpokenTime(double secs)
    {
        long s = (long)Math.Round(secs), h = s / 3600, m = s % 3600 / 60, x = h == 0 ? s % 60 : 0;
        var parts = new[] { (h, "hour"), (m, "minute"), (x, "second") }.Where(p => p.Item1 > 0).Select(p => $"{p.Item1} {p.Item2}{(p.Item1 == 1 ? "" : "s")}");
        var all = string.Join(" and ", parts);
        return all == "" ? "0 seconds" : all;
    }

    // Keys, dictation, addresses, folders

    static readonly Dictionary<string, string> Modifiers = Shared.Map("modifiers"), NamedKeys = Shared.Map("namedKeys"), LetterNames = Shared.Map("letterNames"),
        Folders = Shared.Map("folders"), Placements = Shared.Map("placements");

    /// <summary>"command shift t" becomes ctrl, shift and t. Null when it isn't a key name.</summary>
    public static (List<string> Mods, string Key)? KeyCombo(string spoken)
    {
        var words = Wording.Simplify(spoken).Replace("+", " ").Split(' ', StringSplitOptions.RemoveEmptyEntries)
            .Where(w => w is not ("key" or "the" or "button" or "plus" or "and")).ToList();
        var mods = new List<string>();
        while (words.Count > 0 && Modifiers.ContainsKey(words[0]) && !(words.Count == 1 && words[0] is "windows" or "super" or "start"))
        {
            if (!mods.Contains(Modifiers[words[0]])) mods.Add(Modifiers[words[0]]);
            words.RemoveAt(0);
        }
        var rest = string.Join(" ", words);
        if (rest == "") return null;
        if (rest is "windows" or "super" or "start") return (mods, "win");
        if (NamedKeys.TryGetValue(rest, out var named)) return (mods, named);
        if (rest.Length == 1 && char.IsAsciiLetterOrDigit(rest[0])) return (mods, rest);
        return LetterNames.TryGetValue(rest, out var letter) ? (mods, letter) : null;
    }

    static readonly (Regex, string)[] Marks = Shared.Words.GetProperty("dictationMarks").EnumerateArray()
        .Select(m => (new Regex($@"\s*\b{m[0].GetString()}\b", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant), m[1].GetString())).ToArray();

    public static string Punctuate(string s)
    {
        foreach (var (word, mark) in Marks) s = word.Replace(s, _ => mark);
        var b = new StringBuilder();
        bool capital = false;
        foreach (var ch in s)
        {
            if (capital && char.IsLetter(ch)) { b.Append(char.ToUpperInvariant(ch)); capital = false; continue; }
            if (".?!\n".Contains(ch)) capital = true;
            else if (!char.IsWhiteSpace(ch) && !",:;'\"-\u2013\u201c\u201d()&@".Contains(ch)) capital = false;
            b.Append(ch);
        }
        return b.ToString().Replace("\n ", "\n");
    }

    public static bool LooksLikeAddress(string s)
    {
        s = s.ToLowerInvariant();
        return s.Contains(" dot ") || Regex.IsMatch(s, @"^[a-z0-9-]+(\.[a-z0-9-]+)*\.[a-z]{2,}(/.*)?\z");
    }

    public static string Address(string spoken)
    {
        var s = spoken.ToLowerInvariant().Replace(" dot ", ".").Replace(" slash ", "/").Replace(" colon ", ":").Replace(" dash ", "-")
            .Replace(" hyphen ", "-").Replace("dot com", ".com").Trim(' ', '.', ',', '!', '?');
        foreach (var p in new[] { "the website ", "website ", "the site ", "site ", "the page " })
            if (s.StartsWith(p, StringComparison.Ordinal)) s = s[p.Length..];
        s = s.Replace(" ", "");
        if (s == "") return null;
        if (!s.Contains('.')) s += ".com";
        if (!s.StartsWith("http://", StringComparison.Ordinal) && !s.StartsWith("https://", StringComparison.Ordinal)) s = "https://" + s;
        var host = Regex.Match(s, @"^https?://([^/:?#]+)(:[0-9]{1,5})?(?=[/?#]|\z)").Groups[1].Value;
        return Regex.IsMatch(host, @"^[a-z0-9-]+(\.[a-z0-9-]+)+\z") && !Regex.IsMatch(s, "[\\s\"<>\\\\^`{|}]") ? s : null;
    }

    public static string Host(string url) => Regex.Replace(url, "^https?://", "").Split('/', '?', '#', ':')[0];

    static readonly string[] Programs = (".exe .com .bat .cmd .ps1 .vbs .vbe .js .jse .wsf .wsh .msi .msp .scr .pif .hta .cpl .reg .lnk .jar .msix .appx " +
        ".appinstaller .application .appref-ms .url .chm .sh .run .bin .desktop .appimage .py .pl .deb .rpm .flatpakref .iso .inf").Split(' ');

    /// <summary>Opening this runs something, instead of showing it, so it is always asked about.</summary>
    public static bool RunsAsProgram(string name)
    {
        var n = name.ToLowerInvariant().TrimEnd('.', ' ');
        return Programs.Any(p => n.EndsWith(p, StringComparison.Ordinal));
    }

    /// <summary>Safe to put in a web address.</summary>
    public static string Percent(string s) => Uri.EscapeDataString(s);

    public static string WellKnownFolder(string spoken) =>
        Folders.GetValueOrDefault(Wording.Simplify(spoken).Replace("my ", "").Replace(" folder", ""));

    /// <summary>A safe folder name: no slashes, nothing either system refuses, first letter capital.</summary>
    public static string CleanName(string s)
    {
        s = new string(s.Where(c => !":/\\<>\"|?*".Contains(c) && c >= 32).ToArray()).Trim(' ', '.');
        if (s.Length > 120) s = s[..120].Trim(' ', '.');
        if (Regex.IsMatch(s.Split('.')[0], @"^(con|prn|aux|nul|com[1-9]|lpt[1-9])\z", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant)) s += " folder";
        return s == "" ? "" : char.ToUpperInvariant(s[0]) + s[1..];
    }

    public static string Placement(string spoken) =>
        Placements.GetValueOrDefault(Wording.Simplify(spoken).Replace(" of the screen", "").Replace(" side", "").Replace("the ", ""));

    /// <summary>Target place inside the usable screen area; y grows downward.</summary>
    public static Box Place(string kind, Box area, Box now)
    {
        var (x, y, w, h) = area;
        int hw = w / 2, hh = h / 2;
        if (kind == "fill") return area;
        if (kind == "center")
        {
            int cw = Math.Min(now.Width, w), ch = Math.Min(now.Height, h);
            return new(x + (w - cw) / 2, y + (h - ch) / 2, cw, ch);
        }
        bool left = kind is "left" or "topLeft" or "bottomLeft", wide = kind is "top" or "bottom", tall = kind is "left" or "right",
            low = kind is "bottom" or "bottomLeft" or "bottomRight";
        return new(left || wide ? x : x + hw, low ? y + hh : y, wide ? w : hw, tall ? h : hh);
    }

    static readonly string[] Risky = Shared.List("riskyWords"), Messaging = Shared.List("messagingApps");

    public static bool RiskyLabel(string label)
    {
        var s = $" {Wording.Simplify(label)} ";
        return Risky.Any(w => s.Contains($" {w} "));
    }

    public static HashSet<string> AppWords(string app, bool dropExe = false)
    {
        var s = Wording.Simplify(app);
        if (dropExe && s.EndsWith(".exe", StringComparison.Ordinal)) s = s[..^4];
        return new HashSet<string>(Regex.Split(s, @"[\s.]+")) { s };
    }

    /// <summary>Return usually sends in these apps. Matches whole words of the program's name.</summary>
    public static bool IsMessaging(string app)
    {
        var words = AppWords(app, true);
        var s = Wording.Simplify(app);
        if (s.EndsWith(".exe", StringComparison.Ordinal)) s = s[..^4];
        return Messaging.Any(a => words.Contains(a) || Wording.Simplify(a) == s);
    }

    /// <summary>"the second Edit button" becomes "edit", 2. Zero means no number was said, -1 the last.</summary>
    public static (string Words, int Nth) ClickTarget(string text)
    {
        var words = Wording.Simplify(text).Split(' ', StringSplitOptions.RemoveEmptyEntries).ToList();
        int nth = 0;
        if (words.Count > 0 && words[0] == "the") words.RemoveAt(0);
        if (words.Count > 1 && Wording.Ordinals.TryGetValue(words[0], out nth)) words.RemoveAt(0);
        foreach (var tail in new[] { "button", "link", "tab", "checkbox", "item", "field", "box", "icon" })
            if (words.Count > 1 && words[^1] == tail) words.RemoveAt(words.Count - 1);
        return (string.Join(" ", words), nth);
    }

    /// <summary>Which on-screen name was meant: labels are in reading order. Null when none fits.</summary>
    public static int? Pick(string target, int nth, IReadOnlyList<string> labels)
    {
        var scores = labels.Select(n => string.IsNullOrEmpty(n) ? 0 : Wording.NameScore(target, n)).ToList();
        var top = scores.DefaultIfEmpty(0).Max();
        if (top < 0.72) return null;
        if (nth == 0) return scores.IndexOf(top);
        var close = Enumerable.Range(0, scores.Count).Where(i => scores[i] >= top - 0.03).ToList();
        return nth < 0 ? close[^1] : nth <= close.Count ? close[nth - 1] : null;
    }

    /// <summary>Never writes over anything: "Taxes", then "Taxes 2".</summary>
    public static string FreeName(string wanted, Func<string, bool> taken)
    {
        if (!taken(wanted)) return wanted;
        for (int i = 2; ; i++) if (!taken($"{wanted} {i}")) return $"{wanted} {i}";
    }
}
