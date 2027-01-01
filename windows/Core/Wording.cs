using System.Globalization;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Larkhand;

/// <summary>The word lists and phrase table in the shared folder, the same files the Linux version reads.</summary>
public static class Shared
{
    public static string Folder { get; } = Find();
    public static readonly JsonElement Words = Load("words.json");

    static string Find()
    {
        for (var d = new DirectoryInfo(AppContext.BaseDirectory); d != null; d = d.Parent)
            if (File.Exists(Path.Combine(d.FullName, "shared", "commands.json"))) return Path.Combine(d.FullName, "shared");
        throw new InvalidOperationException("Larkhand's shared folder is missing. Please install it again.");
    }

    public static JsonElement Load(string name)
    {
        using var doc = JsonDocument.Parse(File.ReadAllText(Path.Combine(Folder, name)));
        return doc.RootElement.Clone();
    }

    public static Dictionary<string, string> Map(string name) =>
        Words.GetProperty(name).EnumerateObject().ToDictionary(p => p.Name, p => p.Value.GetString());

    public static string[] List(string name) => Words.GetProperty(name).EnumerateArray().Select(e => e.GetString()).ToArray();
}

/// <summary>Tidying words, spoken numbers, and how alike two names look or sound. No screen access.</summary>
public static class Wording
{
    public static string Simplify(string s)
    {
        var b = new StringBuilder();
        foreach (var ch in (s ?? "").ToLowerInvariant().Replace('\u2019', '\'').Replace('\u2026', ' '))
            b.Append(char.IsLetterOrDigit(ch) || "'.%&+".Contains(ch) ? ch : ' ');
        return string.Join(" ", b.ToString().Split(' ').Select(t => t.Trim('.', '\'')).Where(t => t.Length > 0));
    }

    public static int EditDistance(string a, string b)
    {
        var row = Enumerable.Range(0, b.Length + 1).ToArray();
        for (int i = 1; i <= a.Length; i++)
        {
            int diagonal = row[0];
            row[0] = i;
            for (int j = 1; j <= b.Length; j++)
            {
                int above = row[j];
                row[j] = Math.Min(Math.Min(above + 1, row[j - 1] + 1), diagonal + (a[i - 1] != b[j - 1] ? 1 : 0));
                diagonal = above;
            }
        }
        return row[b.Length];
    }

    public static double Closeness(string a, string b)
    {
        int longest = Math.Max(a.Length, b.Length);
        return longest == 0 ? 1 : 1 - (double)EditDistance(a, b) / longest;
    }

    static readonly (string, string)[] Sounds =
        { ("ph", "f"), ("gh", ""), ("ck", "k"), ("ch", "k"), ("th", "t"), ("dg", "j"), ("x", "ks"), ("c", "k"), ("q", "k"), ("z", "s"), ("y", "i") };

    public static string SoundKey(string s)
    {
        var t = new string(s.ToLowerInvariant().Where(char.IsLetterOrDigit).ToArray());
        foreach (var (a, b) in Sounds) t = t.Replace(a, b);
        if (t.Length > 3 && t.EndsWith('e')) t = t[..^1];
        var o = new StringBuilder();
        foreach (var ch in t)
        {
            var c = "aeiou".Contains(ch) ? 'a' : ch;
            if (o.Length == 0 || o[^1] != c) o.Append(c);
        }
        return o.ToString();
    }

    static string Skeleton(string key)
    {
        var o = new StringBuilder();
        for (int i = 0; i < key.Length; i++)
        {
            var ch = key[i];
            if (ch == 'a' || (i > 1 && "whi".Contains(ch))) continue;
            if (o.Length == 0 || o[^1] != ch) o.Append(ch);
        }
        return o.ToString();
    }

    public static double SoundsLike(string a, string b)
    {
        string x = SoundKey(a), y = SoundKey(b);
        if (x.Length < 3 || y.Length < 3) return x == y ? 1 : 0;
        if (x[0] != y[0]) return 0;
        string sx = Skeleton(x), sy = Skeleton(y);
        double bones = 0;
        if (sx.Length >= 3 && sy.Length >= 3) bones = sx == sy ? 1 : Closeness(sx, sy) * 0.9;
        return Math.Max(Closeness(x, y), bones);
    }

    /// <summary>How well a spoken name fits an installed or on-screen name, 0 to 1.</summary>
    public static double Fit(string spoken, string name)
    {
        string s = Simplify(spoken), n = Simplify(name);
        if (s == "" || n == "") return 0;
        if (s == n) return 1;
        string cs = s.Replace(" ", ""), cn = n.Replace(" ", "");
        if (cs == cn) return 0.97;
        string[] sw = s.Split(' '), nw = n.Split(' ');
        double best = 0;
        if (n.StartsWith(s + " ", StringComparison.Ordinal) || (s.Length >= 3 && n.StartsWith(s, StringComparison.Ordinal)))
            best = Math.Max(best, 0.86 - 0.02 * Math.Max(0, nw.Length - sw.Length));
        if (s.StartsWith(n + " ", StringComparison.Ordinal)) best = Math.Max(best, 0.7);
        int shared = sw.Intersect(nw).Count();
        if (shared == sw.Length) best = Math.Max(best, 0.82 - 0.03 * (nw.Length - shared));
        else if (shared > 0) best = Math.Max(best, 0.7 * shared / sw.Union(nw).Count());
        return Math.Max(best, 0.78 * Closeness(cs, cn));
    }

    /// <summary>Spelling fit or sound-alike fit, whichever is better.</summary>
    public static double NameScore(string spoken, string name)
    {
        double sounds = SoundsLike(spoken, name), needed = SoundKey(name).Length <= 6 ? 0.9 : 0.84;
        return Math.Max(Fit(spoken, name), sounds >= needed ? sounds * 0.95 : 0);
    }

    /// <summary>The installed name that fits what was said, or null when nothing is close enough.</summary>
    public static string BestName(string spoken, IEnumerable<string> names)
    {
        var s = Simplify(spoken);
        if (s.EndsWith(" app", StringComparison.Ordinal)) s = s[..^4];
        if (s.StartsWith("the ", StringComparison.Ordinal)) s = s[4..];
        string best = null;
        double top = 0;
        foreach (var n in names)
        {
            var score = NameScore(s, n);
            if (score > top) (best, top) = (n, score);
        }
        return top >= 0.72 ? best : null;
    }

    static readonly Dictionary<string, long> Small = MakeSmall();
    static Dictionary<string, long> MakeSmall()
    {
        var d = new Dictionary<string, long>();
        foreach (var w in ("zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen " +
                           "seventeen eighteen nineteen").Split(' ')) d[w] = d.Count;
        foreach (var (w, n) in new[] { ("oh", 0), ("a", 1), ("an", 1), ("won", 1), ("to", 2), ("too", 2), ("for", 4), ("ate", 8) }) d[w] = n;
        return d;
    }
    static readonly Dictionary<string, long> Tens = new()
        { ["twenty"] = 20, ["thirty"] = 30, ["forty"] = 40, ["fourty"] = 40, ["fifty"] = 50, ["sixty"] = 60, ["seventy"] = 70, ["eighty"] = 80, ["ninety"] = 90 };
    static readonly Dictionary<string, long> Whole = new()
        { ["half"] = 50, ["halfway"] = 50, ["max"] = 100, ["maximum"] = 100, ["full"] = 100, ["all"] = 100, ["quarter"] = 25, ["minimum"] = 0, ["nothing"] = 0, ["none"] = 0 };
    static readonly HashSet<string> Noise = new() { "and", "percent", "per", "cent", "%", "the", "way", "of", "it", "level" };
    static readonly HashSet<string> Lenient = new() { "a", "an", "won", "to", "too", "for", "ate" };
    const long Limit = 1_000_000_000_000_000;

    public static readonly Dictionary<string, int> Ordinals = new()
    {
        ["first"] = 1, ["1st"] = 1, ["second"] = 2, ["2nd"] = 2, ["third"] = 3, ["3rd"] = 3, ["fourth"] = 4, ["4th"] = 4, ["fifth"] = 5,
        ["5th"] = 5, ["sixth"] = 6, ["6th"] = 6, ["seventh"] = 7, ["eighth"] = 8, ["ninth"] = 9, ["tenth"] = 10, ["last"] = -1,
    };

    /// <summary>Plain digits only, with an optional sign, and not absurdly long.</summary>
    public static long? WholeNumber(string w) => Regex.IsMatch(w, @"^[+-]?[0-9]{1,15}\z") ? long.Parse(w, NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture) : null;

    public static long? Number(IEnumerable<string> keys)
    {
        var words = keys.Select(k => k.EndsWith('%') ? k[..^1] : k).SelectMany(k => k.Split('-', StringSplitOptions.RemoveEmptyEntries))
            .Where(w => !Noise.Contains(w)).ToList();
        if (words.Count == 0) return null;
        if (words.Count == 1)
        {
            if (WholeNumber(words[0]) is long one) return one;
            if (Whole.TryGetValue(words[0], out var whole)) return whole;
        }
        if (words.All(Lenient.Contains)) return null;
        long total = 0, current = 0;
        foreach (var w in words)
        {
            if (WholeNumber(w) is long n) current += n;
            else if (Small.TryGetValue(w, out var s)) current += s;
            else if (Tens.TryGetValue(w, out var t)) current += t;
            else if (w == "hundred") current = Math.Max(current, 1) * 100;
            else if (w == "thousand") { total += Math.Max(current, 1) * 1000; current = 0; }
            else return null;
            if (total + current > Limit) return null;
        }
        return total + current;
    }
}

/// <summary>A sentence split into words that remembers the original spelling.</summary>
public sealed class Utterance
{
    public readonly string Text;
    public readonly (string Key, int Start, int End)[] Words;
    public readonly string[] Keys;

    public Utterance(string text, (string, int, int)[] words = null)
    {
        Text = text;
        Words = words ?? Regex.Matches(text, @"\S+").Select(m => (Wording.Simplify(m.Value).Replace(" ", ""), m.Index, m.Index + m.Length))
            .Where(w => w.Item1 != "").ToArray();
        Keys = Words.Select(w => w.Key).ToArray();
    }

    public string Original(int lo, int hi) =>
        lo >= hi || lo < 0 || hi > Words.Length ? "" : Text[Words[lo].Start..Words[hi - 1].End].Trim(' ', ',', ';', ':', '!', '?');

    public Utterance Slice(int lo, int hi) => new(Text, Words[lo..hi]);
}
