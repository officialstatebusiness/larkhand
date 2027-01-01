using System.Text.Json;

namespace Larkhand;

/// <summary>A fixed word, or a slot to fill (Slot is then its name).</summary>
public readonly record struct Atom(string Word, string Slot, bool IsNumber);

/// <summary>One phrase, written "(open | launch) [the] {app}", unrolled into every way of saying it.</summary>
public sealed class Phrase
{
    public readonly List<Atom[]> Sequences;
    readonly int[] fixedWords;

    static readonly Dictionary<string, string[]> Same = new()
    {
        ["okay"] = new[] { "ok" }, ["ok"] = new[] { "okay" }, ["volume"] = new[] { "volumes" }, ["window"] = new[] { "windows" }, ["tab"] = new[] { "tabs" },
        ["folder"] = new[] { "folders" }, ["turn"] = new[] { "turned" }, ["web"] = new[] { "website" }, ["site"] = new[] { "sight", "cite" },
        ["two"] = new[] { "2", "to", "too" },
    };

    public Phrase(string pattern)
    {
        Sequences = Unroll(pattern);
        fixedWords = Sequences.Select(s => s.Count(a => a.Word != null)).ToArray();
    }

    static List<string> Tokens(string text)
    {
        var o = new List<string>();
        var word = "";
        foreach (var ch in text + " ")
        {
            if (!"()[]|{} ".Contains(ch)) { word += ch; continue; }
            if (word != "") { o.Add(word); word = ""; }
            if (ch != ' ') o.Add(ch.ToString());
        }
        return o;
    }

    static List<Atom[]> Unroll(string pattern)
    {
        var toks = Tokens(pattern);
        int pos = 0;
        List<Atom[]> Choice(string end)
        {
            var options = Run();
            while (pos < toks.Count && toks[pos] == "|") { pos++; options.AddRange(Run()); }
            if (end == null) return options;
            if (pos >= toks.Count || toks[pos] != end) throw new FormatException("Unclosed bracket in phrase: " + pattern);
            pos++;
            return options;
        }
        List<Atom[]> Run()
        {
            var seqs = new List<Atom[]> { Array.Empty<Atom>() };
            while (pos < toks.Count && toks[pos] is not (")" or "]" or "|"))
            {
                var t = toks[pos++];
                List<Atom[]> parts;
                if (t == "(") parts = Choice(")");
                else if (t == "[") { parts = Choice("]"); parts.Add(Array.Empty<Atom>()); }
                else if (t == "{")
                {
                    var name = toks[pos].Split(':');
                    pos += 2;
                    parts = new() { new[] { new Atom(null, name[0], name.Length > 1 && name[1] == "number") } };
                }
                else parts = new() { new[] { new Atom(t, null, false) } };
                seqs = seqs.SelectMany(a => parts.Select(b => a.Concat(b).ToArray())).ToList();
            }
            return seqs;
        }
        var all = Choice(null);
        if (pos != toks.Count) throw new FormatException("Stray bracket in phrase: " + pattern);
        return all.Where(s => s.Length > 0).ToList();
    }

    /// <summary>The reading with the most fixed words, or null.</summary>
    public (Dictionary<string, (int From, int To)> Slots, int Fixed)? Match(string[] keys)
    {
        Dictionary<string, (int, int)> best = null;
        int top = -1;
        var have = new HashSet<string>(keys);
        for (int i = 0; i < Sequences.Count; i++)
        {
            var seq = Sequences[i];
            if (fixedWords[i] <= top || seq.Length > keys.Length || seq.Any(a => a.Word != null && !have.Contains(a.Word) && !Same.ContainsKey(a.Word))) continue;
            var slots = new Dictionary<string, (int, int)>();
            if (Walk(seq, 0, keys, 0, slots)) (best, top) = (slots, fixedWords[i]);
        }
        return best == null ? null : (best, top);
    }

    static bool Walk(Atom[] atoms, int a, string[] keys, int w, Dictionary<string, (int, int)> slots)
    {
        if (a == atoms.Length) return w == keys.Length;
        var atom = atoms[a];
        if (atom.Word != null)
            return w < keys.Length && (keys[w] == atom.Word || (Same.TryGetValue(atom.Word, out var same) && same.Contains(keys[w])))
                && Walk(atoms, a + 1, keys, w + 1, slots);
        for (int end = w + 1; end <= keys.Length - (atoms.Length - a - 1); end++)
        {
            if (atom.IsNumber && Wording.Number(keys[w..end]) == null) continue;
            bool had = slots.TryGetValue(atom.Slot, out var before);
            slots[atom.Slot] = (w, end);
            if (Walk(atoms, a + 1, keys, end, slots)) return true;
            if (had) slots[atom.Slot] = before; else slots.Remove(atom.Slot);
        }
        return false;
    }
}

public sealed class Command
{
    public readonly string Id, Group, Summary, Accepts;
    public readonly int Risk, Priority;
    public readonly string[] Say, Examples;
    public readonly Phrase[] Phrases;
    readonly string keys;
    readonly Dictionary<string, string> keysOn, unavailable;

    public Command(JsonElement d)
    {
        string Text(string n) => d.TryGetProperty(n, out var v) ? v.GetString() : null;
        Dictionary<string, string> Map(string n) =>
            d.TryGetProperty(n, out var v) ? v.EnumerateObject().ToDictionary(p => p.Name, p => p.Value.GetString()) : new();
        (Id, Group, Summary, Accepts, keys) = (Text("id"), Text("group"), Text("summary"), Text("accepts"), Text("keys"));
        Risk = Text("risk") switch { null or "harmless" => 0, "changes" => 1, _ => 2 };
        Priority = d.TryGetProperty("priority", out var p) ? p.GetInt32() : 0;
        Say = d.GetProperty("say").EnumerateArray().Select(e => e.GetString()).ToArray();
        Phrases = Say.Select(s => new Phrase(s)).ToArray();
        (keysOn, unavailable) = (Map("keysOn"), Map("unavailable"));
        Examples = d.TryGetProperty("examples", out var ex) && ex.ValueKind == JsonValueKind.Array && ex.GetArrayLength() > 0
            ? ex.EnumerateArray().Select(e => e.GetString()).ToArray()
            : new[] { string.Join(" ", Phrases[0].Sequences[^1].Select(a => a.Word ?? "\u2026")) };
    }

    /// <summary>The shortcut this command presses, which differs a little between systems.</summary>
    public string KeysOn(string system) => keysOn.GetValueOrDefault(system, keys);
    public string Unavailable(string system) => unavailable.GetValueOrDefault(system);
}

public sealed class Invocation
{
    public readonly Command Command;
    public readonly Utterance Utterance;
    public readonly Dictionary<string, (int From, int To)> Slots;
    public readonly int Fixed;

    public Invocation(Command c, Utterance u, Dictionary<string, (int, int)> slots, int fixedWords) => (Command, Utterance, Slots, Fixed) = (c, u, slots, fixedWords);
    public string Text(string name) => Slots.TryGetValue(name, out var s) ? Utterance.Original(s.From, s.To) : null;
    public string[] Keys(string name) => Slots.TryGetValue(name, out var s) ? Utterance.Keys[s.From..s.To] : Array.Empty<string>();
    public long? Number(string name) => Slots.ContainsKey(name) ? Wording.Number(Keys(name)) : null;
    public string Line => Slots.Count == 0 ? Command.Id
        : $"{Command.Id}({string.Join(", ", Slots.Keys.OrderBy(n => n, StringComparer.Ordinal).Select(n => $"{n}={Text(n)}"))})";
}

/// <summary>Steps to run, or what wasn't understood (with the nearest example), or nothing at all.</summary>
public sealed record Plan(List<Invocation> Steps, string Heard = null, string Suggestion = null)
{
    public static readonly Plan Nothing = new(new List<Invocation>());
    public bool Understood => Steps.Count > 0;
    public string Line => Understood ? string.Join(" \u2192 ", Steps.Select(s => s.Line)) : Heard != null ? "?" : "nothing";

    /// <summary>What --plan prints: the plan in one line, then each step in words. Does nothing.</summary>
    public string Describe(string system)
    {
        var lines = new List<string> { Line };
        if (Heard != null) lines.Add($"I don't know how to \u201c{Heard}\u201d yet." + (Suggestion != null ? $" Try \u201c{Suggestion}\u201d." : ""));
        for (int i = 0; i < Steps.Count; i++)
        {
            var s = Steps[i];
            var words = string.Join(", ", s.Slots.OrderBy(x => x.Key, StringComparer.Ordinal).Select(x => $"{x.Key}: {s.Text(x.Key)}"));
            lines.Add($"{i + 1}. {s.Command.Summary}{(words != "" ? $" ({words})" : "")}" + (s.Command.Unavailable(system) is string no ? " - not available: " + no : s.Command.Risk >= 2 ? " - asks first" : ""));
        }
        return string.Join("\n", lines);
    }
}

public sealed class WakeWord
{
    public readonly string Name;
    public readonly bool RequireHey;
    readonly string key;
    readonly double threshold;

    public WakeWord(string name = "larkhand", double sensitivity = 0.55, bool requireHey = false, double? threshold = null)
    {
        (Name, RequireHey, key) = (name, requireHey, Key(name));
        this.threshold = threshold ?? 0.95 - sensitivity * 0.25;
    }

    static string Key(string s)
    {
        var t = s.ToLowerInvariant().Replace("ph", "f").Replace("ch", "k").Replace("ck", "k").Replace("c", "k").Replace("q", "k").Replace("y", "i").Replace("z", "s");
        var o = "";
        foreach (var ch in t) if (char.IsLetter(ch) && (o == "" || o[^1] != ch)) o += ch;
        return o.Length > 3 && o.EndsWith('e') ? o[..^1] : o;
    }

    bool IsName(string word) => Wording.Closeness(Key(word), key) >= threshold;

    int Length(string[] k, int i)
    {
        if (i + 1 < k.Length && k[i].Length is >= 3 and <= 6 && k[i + 1].Length >= 3 && IsName(k[i] + k[i + 1])) return 2;
        return i < k.Length && IsName(k[i]) ? 1 : 0;
    }

    /// <summary>Where the command starts after the name, or null when the name wasn't said.</summary>
    public int? Locate(string[] keys)
    {
        for (int i = 0; i < keys.Length; i++)
            if (Length(keys, i) is int n && n > 0 && (!RequireHey || (i > 0 && Interpreter.Hellos.Contains(keys[i - 1])))) return i + n;
        return null;
    }

    public Utterance Strip(Utterance u)
    {
        int start = u.Keys.Length > 0 && Interpreter.Hellos.Contains(u.Keys[0]) ? 1 : 0, n = Length(u.Keys, start);
        return u.Slice(n > 0 ? start + n : 0, u.Keys.Length);
    }
}

/// <summary>Turns a sentence into a plan of commands. Pure logic: reads shared/commands.json and touches nothing else.</summary>
public sealed class Interpreter
{
    public static readonly HashSet<string> Hellos = new() { "hey", "hi", "ok", "okay", "hello", "yo" };
    static readonly HashSet<string> KeepsAnd = new() { "type.text", "web.search", "find.text", "folder.create", "win.switchTitle", "my.teach", "ai.ask", "say" };
    static readonly HashSet<string> Dictating = new() { "type", "write", "dictate", "enter", "search", "google", "look" };
    static readonly string[][] Leading = Split("hey", "ok", "okay", "um", "uh", "so", "please", "can you", "could you", "would you", "will you",
        "i want you to", "i'd like you to", "i need you to", "go ahead and", "just", "now", "kindly");
    static readonly string[][] Trailing = Split("please", "for me", "thanks", "thank you", "now", "right now", "okay", "ok");
    static string[][] Split(params string[] s) => s.Select(x => x.Split(' ')).ToArray();

    public readonly Command[] Commands = Shared.Load("commands.json").GetProperty("commands").EnumerateArray().Select(c => new Command(c)).ToArray();
    public WakeWord Wake;
    public readonly Func<string, bool> AppKnown;
    public Dictionary<string, string> MyCommands;
    public string System;

    public Interpreter(WakeWord wake = null, Func<string, bool> appKnown = null, Dictionary<string, string> myCommands = null, string system = "windows") =>
        (Wake, AppKnown, MyCommands, System) = (wake ?? new WakeWord(), appKnown ?? (_ => false), myCommands ?? new(), system);

    public static Utterance Trim(Utterance u)
    {
        int lo = 0, hi = u.Keys.Length;
        bool Has(int at, string[] f) => at >= 0 && at + f.Length <= u.Keys.Length && u.Keys.AsSpan(at, f.Length).SequenceEqual(f);
        for (bool again = true; again;)
        {
            again = false;
            foreach (var f in Leading) if (lo + f.Length <= hi && Has(lo, f)) { lo += f.Length; again = true; break; }
        }
        for (bool again = !(lo < hi && u.Keys[lo] is "type" or "write" or "dictate"); again;)
        {
            again = false;
            foreach (var f in Trailing) if (hi - f.Length >= lo && Has(hi - f.Length, f)) { hi -= f.Length; again = true; break; }
        }
        return u.Slice(lo, hi);
    }

    bool Accepted(Command c, Utterance u, Dictionary<string, (int From, int To)> slots)
    {
        string[] Keys(string n) => slots.TryGetValue(n, out var s) ? u.Keys[s.From..s.To] : Array.Empty<string>();
        switch (c.Accepts)
        {
            case "installedApp": return AppKnown(u.Original(slots["app"].From, slots["app"].To));
            case "duration": return Helpers.Seconds(Keys("d")) != null;
            case "calculation":
                var k = Helpers.CalcKeys(Keys("expr"), u.Keys[0]);
                return k.Count > 1 && Helpers.Calculate(k) != null;
            case "units": return Helpers.Conversion(Keys("what"), Keys("target")) != null;
            default: return true;
        }
    }

    public Invocation Best(Utterance u)
    {
        if (u.Keys.Length == 0) return null;
        Invocation win = null;
        foreach (var c in Commands)
            foreach (var p in c.Phrases)
                if (p.Match(u.Keys) is var m && m != null && Accepted(c, u, m.Value.Slots)
                    && (win == null || m.Value.Fixed > win.Fixed || (m.Value.Fixed == win.Fixed && c.Priority > win.Command.Priority)))
                    win = new Invocation(c, u, m.Value.Slots, m.Value.Fixed);
        return win;
    }

    public Plan Understand(string text)
    {
        var u = Trim(Wake.Strip(new Utterance(text)));
        if (u.Keys.Length == 0) return Plan.Nothing;
        if (u.Keys.Length > 2 && u.Keys[0] == "when" && u.Keys[1] == "i")
        {
            if (Best(u) is { } b && b.Command.Id == "my.teach") return new(new() { b });
        }
        else if (MyCommands.TryGetValue(string.Join(" ", u.Keys), out var action)) u = Trim(new Utterance(action));
        var steps = new List<Invocation>();
        foreach (var piece in SplitThen(u))
        {
            var part = Trim(piece);
            if (part.Keys.Length == 0) continue;
            var found = WithAnd(part);
            if (found == null) return new(new(), part.Original(0, part.Keys.Length), Suggest(part.Keys));
            steps.AddRange(found);
        }
        return new(steps);
    }

    static bool At(Utterance u, int i, string a, string b) => i + 1 < u.Keys.Length && u.Keys[i] == a && u.Keys[i + 1] == b;

    (int End, int Next)? DictationEnd(Utterance u, int start)
    {
        for (int i = start + 1; i < u.Keys.Length; i++)
        {
            int skip = u.Keys[i] == "then" ? 1 : At(u, i, "and", "then") ? 2 : 0;
            if (skip > 0 && i + skip < u.Keys.Length && Best(new Utterance(string.Join(" ", u.Keys[(i + skip)..]))) != null) return (i, i + skip);
        }
        return null;
    }

    List<Utterance> SplitThen(Utterance u)
    {
        var parts = new List<Utterance>();
        int start = 0, i = 0, n = u.Keys.Length;
        while (i < n)
        {
            if (i == start && Dictating.Contains(u.Keys[i]))
            {
                if (DictationEnd(u, i + 1) is not { } end) break;
                parts.Add(u.Slice(start, end.End));
                start = i = end.Next;
                continue;
            }
            int skip = u.Keys[i] == "then" ? 1 : At(u, i, "and", "then") || At(u, i, "after", "that") ? 2 : 0;
            if (skip > 0 && i > start)
            {
                parts.Add(u.Slice(start, i));
                start = i += skip;
                continue;
            }
            i++;
        }
        if (start < n) parts.Add(u.Slice(start, n));
        return parts;
    }

    List<Invocation> WithAnd(Utterance u)
    {
        var whole = Best(u);
        if (whole != null && (KeepsAnd.Contains(whole.Command.Id) || !whole.Slots.Keys.Any(s => whole.Keys(s).Contains("and")))) return new() { whole };
        return SplitAnd(u) ?? (whole != null ? new() { whole } : null);
    }

    List<Invocation> SplitAnd(Utterance u)
    {
        for (int i = 1; i < u.Keys.Length - 1; i++)
            if (u.Keys[i] == "and" && Best(Trim(u.Slice(0, i))) is { } left && WithAnd(Trim(u.Slice(i + 1, u.Keys.Length))) is { } right)
            {
                right.Insert(0, left);
                return right;
            }
        return null;
    }

    string Suggest(string[] keys)
    {
        var heard = string.Join(" ", keys);
        string best = null;
        double top = 0.5;
        foreach (var c in Commands.Where(c => c.Unavailable(System) == null))
            foreach (var e in c.Examples)
                if (Wording.Closeness(heard, Wording.Simplify(e)) is var score && score > top) (best, top) = (e, score);
        return best;
    }

    /// <summary>Saves "when I say X, do Y". Returns a problem in plain words, or null when saved.</summary>
    public string AddMyCommand(string trigger, string action)
    {
        string t = string.Join(" ", Trim(new Utterance(trigger)).Keys), a = action.Trim();
        if (t == "" || a == "") return "Say what the command is called and what it should do.";
        if (t == string.Join(" ", Trim(new Utterance(a)).Keys)) return "A command can't run itself.";
        var kept = MyCommands;
        MyCommands = new();
        bool known;
        try { known = Understand(a).Understood; } finally { MyCommands = kept; }
        if (!known) return $"I don't understand \u201c{a}\u201d, so I can't save it.";
        MyCommands[t] = a;
        return null;
    }

    public bool RemoveMyCommand(string trigger) => MyCommands.Remove(string.Join(" ", Trim(new Utterance(trigger)).Keys));
}
