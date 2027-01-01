using System.Xml.Linq;

namespace Larkhand;

/// <summary>What to do with words that were heard. Pure logic: the microphone is somewhere else.</summary>
public static class Heard
{
    /// <summary>How much sense a guess makes: 0 when it isn't understood.</summary>
    static double Worth(Interpreter interpreter, string text)
    {
        var plan = interpreter.Understand(text);
        if (!plan.Understood) return 0;
        double total = 2;
        foreach (var s in plan.Steps)
        {
            if (s.Slots.ContainsKey("app")) total += interpreter.AppKnown(s.Text("app")) ? 2 : -1;
            if (s.Slots.ContainsKey("folder") && Helpers.WellKnownFolder(s.Text("folder")) != null) total += 1;
        }
        return total;
    }

    /// <summary>The guess that makes the most sense; the first one wins ties.</summary>
    public static string Pick(Interpreter interpreter, IReadOnlyList<string> guesses)
    {
        string best = guesses.Count > 0 ? guesses[0] : "";
        double top = double.MinValue;
        for (int i = 0; i < guesses.Count; i++)
            if (Worth(interpreter, guesses[i]) + (i == 0 ? 0.5 : 0) is var score && score > top) (best, top) = (guesses[i], score);
        return best;
    }

    /// <summary>"run WORDS", "yes", "no", "awake" (only the name was said) or null.
    /// listening: the talk key is held, or the name was just said. Otherwise only words after the name count.
    /// While a question is open only a plain yes or no counts, and only from the first guess.</summary>
    public static string Decide(Interpreter interpreter, IEnumerable<string> all, bool listening, bool question)
    {
        var guesses = all.Where(g => Wording.Simplify(g) != "").Select(g => g.Trim()).ToList();
        if (guesses.Count == 0) return null;
        if (question)
            return Safety.YesOrNo(string.Join(" ", interpreter.Wake.Strip(new Utterance(guesses[0])).Keys)) switch { true => "yes", false => "no", _ => null };
        if (listening) return "run " + Pick(interpreter, guesses);
        var after = new List<string>();
        bool named = false;
        foreach (var u in guesses.Select(g => new Utterance(g)))
        {
            if (interpreter.Wake.Locate(u.Keys) is not int at) continue;
            var rest = u.Original(at, u.Keys.Length);
            if (rest == "") named = true;
            else if (interpreter.Understand(rest).Understood) after.Add(rest);
        }
        return after.Count > 0 ? "run " + Pick(interpreter, after) : named ? "awake" : null;
    }

    static readonly XNamespace Srgs = "http://www.w3.org/2001/06/grammar";

    /// <summary>Every phrase as a speech grammar (a W3C standard), so the recogniser expects commands and the names of your apps.</summary>
    public static string Grammar(Interpreter interpreter, IEnumerable<string> apps, string language)
    {
        XElement E(string name, params object[] inside) => new(Srgs + name, inside);
        XElement Ref(string uri) => E("ruleref", new XAttribute("uri", uri));
        XElement Rule(string id, params object[] inside) => E("rule", new XAttribute("id", id), inside);
        XElement Words(IEnumerable<string> list) => E("one-of", list.Select(w => E("item", w)));
        var free = Ref("grammar:dictation");
        free.Add(new XAttribute("type", "application/srgs+xml"));
        var names = apps.Select(Wording.Simplify).Where(n => n != "" && n.Length < 40).Distinct().Take(400).ToList();
        var commands = interpreter.Commands.Where(c => c.Id != "app.bare").SelectMany(c => c.Say).Select(say => E("item", Say(say)));
        object Public() => new XAttribute("scope", "public");
        object Maybe() => new XAttribute("repeat", "0-1");
        return new XDocument(E("grammar", new XAttribute("version", "1.0"), new XAttribute(XNamespace.Xml + "lang", language), new XAttribute("root", "plain"),
            // "plain" is for the talk key, "named" needs the name first, "answer" is for an open question
            Rule("plain", Public(), Ref("#command"), E("item", new XAttribute("repeat", "0-2"), Words(new[] { "then", "and", "and then" }), Ref("#command"))),
            Rule("named", Public(), E("item", Maybe(), Words(Interpreter.Hellos)), Words(new[] { interpreter.Wake.Name, "lark hand" }.Distinct()), E("item", Maybe(), Ref("#plain"))),
            Rule("answer", Public(), E("item", Maybe(), Words(new[] { interpreter.Wake.Name })), Words(Shared.List("yes").Concat(Shared.List("no")))),
            Rule("free", free),
            Rule("app", E("one-of", names.Select(n => E("item", n)), E("item", Ref("#free")))),
            Rule("command", E("one-of", commands)))).ToString();

        object[] Say(string pattern)
        {
            var toks = System.Text.RegularExpressions.Regex.Matches(pattern, @"[()\[\]|]|\{[^}]*\}|[^()\[\]|{}\s]+").Select(m => m.Value).ToList();
            int pos = 0;
            object[] Choice(string end)
            {
                var options = new List<object[]> { Run() };
                while (pos < toks.Count && toks[pos] == "|") { pos++; options.Add(Run()); }
                if (end != null) pos++;
                return options.Count == 1 ? options[0] : new object[] { E("one-of", options.Select(o => E("item", o))) };
            }
            object[] Run()
            {
                var o = new List<object>();
                while (pos < toks.Count && toks[pos] is not (")" or "]" or "|"))
                {
                    var t = toks[pos++];
                    if (t == "(") o.Add(E("item", Choice(")")));
                    else if (t == "[") o.Add(E("item", new XAttribute("repeat", "0-1"), Choice("]")));
                    else if (t[0] == '{') o.Add(Ref(t == "{app}" ? "#app" : "#free"));
                    else o.Add(E("token", t));
                }
                return o.ToArray();
            }
            return Choice(null);
        }
    }
}
