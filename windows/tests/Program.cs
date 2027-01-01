using System.Diagnostics;
using System.Globalization;
using System.Text.Json;
using Larkhand;

// The same case files as linux/tests/run.py.
int passed = 0;
var failed = new List<string>();
void Check(string name, object got, object want)
{
    string g = JsonSerializer.Serialize(got), w = JsonSerializer.Serialize(want);
    if (g == w) passed++; else failed.Add($"{name}\n   wanted {w}\n   got    {g}");
}
void Close(string name, double? got, JsonElement want)
{
    bool ok = want.ValueKind switch
    {
        JsonValueKind.Null => got == null,
        JsonValueKind.String => got is double d && double.IsNaN(d),
        _ => got is double v && Math.Abs(v - want.GetDouble()) < 1e-9,
    };
    if (ok) passed++; else failed.Add($"{name}\n   wanted {want}\n   got    {got}");
}
string[] Words(string s) => new Utterance(s).Keys;
string[] List(JsonElement e) => e.EnumerateArray().Select(x => x.GetString()).ToArray();
bool Calculator(string n) => Wording.BestName(n, new[] { "Calculator" }) != null;
Interpreter New(string system) => new(new WakeWord(threshold: 0.75), Calculator, system: system);

var clock = Stopwatch.StartNew();

// Plans
var main = New("linux");
foreach (var c in Shared.Load("cases.json").GetProperty("cases").EnumerateArray())
    Check("plan: " + c[0], main.Understand(c[0].GetString()).Line, c[1].GetString());
foreach (var c in main.Commands.Where(c => c.Id != "app.bare"))
    foreach (var e in c.Examples.Where(e => !e.Contains('\u2026')))
        Check("example: " + e, main.Understand(e).Steps.Any(s => s.Command.Id == c.Id), true);

// Helpers
var h = Shared.Load("helper-cases.json");
IEnumerable<JsonElement> Cases(string name) => h.GetProperty(name).EnumerateArray();
foreach (var c in Cases("calculate")) Close("calculate " + c[0], Helpers.Calculate(Words(c[0].GetString())), c[1]);
foreach (var c in Cases("show")) Check("show " + c[0], Helpers.Show(c[0].GetDouble()), c[1]);
foreach (var c in Cases("convert"))
    Check($"convert {c[0]} to {c[1]}", Helpers.Conversion(Words(c[0].GetString()), Words(c[1].GetString())) is { } v ? Helpers.Show(Helpers.Convert(v.N, v.From, v.To)) : null, c[2]);
foreach (var c in Cases("seconds")) Close("seconds " + c[0], Helpers.Seconds(Words(c[0].GetString())), c[1]);
foreach (var c in Cases("spokenTime")) Check("spoken time " + c[0], Helpers.SpokenTime(c[0].GetDouble()), c[1]);
foreach (var c in Cases("keys")) Check("keys " + c[0], Helpers.KeyCombo(c[0].GetString()) is { } k ? string.Join("+", k.Mods.Append(k.Key)) : null, c[1]);
foreach (var (name, f) in new (string, Func<string, object>)[]
{
    ("punctuate", Helpers.Punctuate), ("cleanName", Helpers.CleanName), ("address", Helpers.Address), ("host", Helpers.Host), ("percent", Helpers.Percent),
    ("program", s => Helpers.RunsAsProgram(s)), ("risky", s => Helpers.RiskyLabel(s)), ("messaging", s => Helpers.IsMessaging(s)),
})
    foreach (var c in Cases(name)) Check($"{name} {c[0]}", f(c[0].GetString()), c[1]);
foreach (var c in Cases("clickTarget")) Check("click target " + c[0], Helpers.ClickTarget(c[0].GetString()) is var t ? $"{t.Words}|{t.Nth}" : "", $"{c[1]}|{c[2]}");
foreach (var c in Cases("number")) Check("number " + c[0], Wording.Number(Words(c[0].GetString())), c[1]);
foreach (var c in Cases("best")) Check("best " + c[0], Wording.BestName(c[0].GetString(), List(c[1])), c[2]);
foreach (var c in Cases("wake")) Check("wake " + c[0], new WakeWord(threshold: 0.8).Locate(Words(c[0].GetString())), c[1]);
foreach (var c in Cases("pick")) Check("pick " + c[0], Helpers.Pick(c[0].GetString(), c[1].GetInt32(), List(c[2])), c[3]);
foreach (var c in Cases("freeName")) Check("free name " + c[2], Helpers.FreeName(c[0].GetString(), List(c[1]).Contains), c[2]);
foreach (var c in Cases("place"))
{
    var (x, y, w, t) = Helpers.Place(c[0].GetString(), new(0, 0, 1920, 1040), new(5, 5, 800, 600));
    Check("place " + c[0], new[] { x, y, w, t }, c[1]);
}

// Runs against a pretend computer
foreach (var c in Shared.Load("run-cases.json").EnumerateArray())
{
    JsonElement? Get(string n) => c.TryGetProperty(n, out var v) ? v : null;
    var fake = new FakeSystem(Get("answers")?.EnumerateObject().ToDictionary(p => p.Name, p => p.Value.GetString()) ?? new());
    var ui = new FakeFront(Get("yes")?.GetBoolean() ?? true);
    var settings = new Settings { Confirm = Get("confirm")?.GetString() ?? "standard", Search = "https://find.example/?q=" };
    new Runner(fake, ui, settings, New("linux"), u => fake.Do("fetch", u), pause: _ => { }, roll: (_, b) => b).Run(c.GetProperty("say").GetString());
    var say = c.GetProperty("say").GetString();
    Check("run calls: " + say, fake.Calls, c.GetProperty("calls"));
    Check("run questions: " + say, ui.Asks, c.GetProperty("asks"));
    Check("run says: " + say, ui.Tells, c.GetProperty("tells"));
    Check("run windows: " + say, ui.Done, Get("ui") is JsonElement e ? e : Array.Empty<string>());
}

// Each command acts, answers or says plainly why it can't; risky ones always ask first
var fills = new Dictionary<string, string>
{
    ["app"] = "calculator", ["n"] = "5", ["where"] = "left", ["folder"] = "documents", ["name"] = "taxes", ["text"] = "hello", ["keys"] = "return", ["item"] = "save",
    ["menu"] = "file", ["site"] = "example.com", ["query"] = "tea", ["place"] = "Springfield", ["d"] = "5 minutes", ["task"] = "tea", ["expr"] = "2 plus 2",
    ["what"] = "5 miles", ["title"] = "tea", ["trigger"] = "tea time", ["action"] = "mute", ["target"] = "save",
};
var answers = new Dictionary<string, string>
{
    ["app.find"] = "Calculator", ["app.running"] = "Calculator", ["app.switch"] = "Calculator", ["app.hide"] = "Calculator", ["find"] = "1\tSave", ["menu.find"] = "1\tSave",
    ["files.selected"] = "/x/a", ["file.find"] = "/x/a", ["file.latest"] = "/x/a", ["folder.find"] = "/x", ["win.title"] = "Tea", ["selection"] = "x", ["page"] = "x",
    ["window.text"] = "x", ["clipboard"] = "x", ["controls"] = "x", ["focus"] = "text", ["vol.get"] = "5", ["bright.get"] = "5", ["folder.create"] = "Taxes",
    ["files.trash"] = "1 item", ["screenshot"] = "ok", ["battery"] = "ok",
};
foreach (var system in new[] { "windows", "linux" })
{
    var i = New(system);
    foreach (var c in i.Commands)
    {
        var parts = new List<string>();
        var slots = new Dictionary<string, (int, int)>();
        foreach (var a in c.Phrases[0].Sequences.MaxBy(s => s.Length))
        {
            var words = (a.Word ?? (c.Id == "convert" && a.Slot == "target" ? "kilometers" : fills.GetValueOrDefault(a.Slot, "5"))).Split(' ');
            if (a.Slot != null) slots[a.Slot] = (parts.Count, parts.Count + words.Length);
            parts.AddRange(words);
        }
        foreach (var yes in new[] { true, false })
        {
            var fake = new FakeSystem(answers);
            var ui = new FakeFront(yes);
            var said = "";
            try { new Runner(fake, ui, new Settings { Search = "https://find.example/?q=" }, i, _ => "{}", pause: _ => { }).Step(new(c, new(string.Join(" ", parts)), slots, 0)); }
            catch (Problem p) { said = p.Message; }
            Check($"handler: {c.Id} on {system}", said != "I can't do that here yet.", true);
            if (c.Risk < 2 || c.Unavailable(system) != null) continue;
            Check($"risky asks: {c.Id}", ui.Asks.Count, 1);
            Check($"risky acts only after yes: {c.Id}", fake.Calls.Any(x => x.Split(' ')[0] is not ("app.running" or "files.selected" or "focus" or "front")), yes);
        }
    }
}

// Safety rules
foreach (var level in Safety.Levels.Concat(new[] { "", "off", "never" })) Check("risky always asks at " + level, Safety.LevelAsks(level, 2), true);
Check("harmless is not asked", Safety.LevelAsks("standard", 0), false);
Check("everything asks", Safety.LevelAsks("everything", 0), true);
foreach (var (s, want) in new (string, bool?)[] { ("yes", true), ("Yes please.", true), ("no", false), ("cancel", false), ("maybe", null), ("yes no", null) })
    Check("answer " + s, Safety.YesOrNo(s), want);
foreach (var (mod, key, focus, want) in new[]
{
    ("shift", "delete", "text", "Refuse"), ("", "delete", "text", "Ok"), ("", "delete", "unknown", "Ask"), ("ctrl", "v", "password", "Refuse"),
    ("shift", "insert", "password", "Refuse"), ("", "tab", "password", "Ok"), ("ctrl", "d", "other", "Ask"), ("alt", "f4", "text", "Ask"),
})
    Check($"key {mod}+{key} in {focus}", Safety.KeyRule(mod == "" ? Array.Empty<string>() : new[] { mod }, key, "Notes", focus, "").Item1.ToString(), want);

// Timers
double now = 1000;
var timers = new Timers(() => now);
Check("nothing due", timers.NextDue, null);
timers.Add(300, "The 5 minutes timer", false);
timers.Add(60, "check the oven", true);
Check("soonest first", timers.NextDue, 1060.0);
Check("summary", timers.Summary(), "Reminder \u201ccheck the oven\u201d has 1 minute left. The 5 minutes timer has 5 minutes left.");
now = 1061;
Check("due", timers.TakeDue(), new[] { "Reminder: check the oven." });
Check("cancel", timers.CancelAll(), 1);
Check("none left", timers.NextDue, null);

// What was heard, and the grammar the recogniser is given
foreach (var c in Shared.Load("heard-cases.json").EnumerateArray())
    Check("heard " + c.GetProperty("guesses"), Heard.Decide(main, List(c.GetProperty("guesses")), c.GetProperty("open").GetBoolean(), c.GetProperty("question").GetBoolean()), c.GetProperty("expect"));
var grammar = System.Xml.Linq.XDocument.Parse(Heard.Grammar(main, new[] { "Calculator", "R&D <Notes>" }, "en-US"));
System.Xml.Linq.XNamespace srgs = "http://www.w3.org/2001/06/grammar";
var rules = grammar.Root.Elements(srgs + "rule").Select(r => (string)r.Attribute("id")).ToHashSet();
Check("every grammar reference exists", grammar.Descendants(srgs + "ruleref").Select(r => (string)r.Attribute("uri")).Where(u => u[0] == '#' && !rules.Contains(u[1..])), Array.Empty<string>());
Check("no empty grammar parts", grammar.Descendants(srgs + "item").Count(i => i.IsEmpty || i.Value == "" && !i.Descendants(srgs + "ruleref").Any()), 0);

// Hands
foreach (var c in Shared.Load("hand-cases.json").EnumerateArray())
{
    var set = c.GetProperty("settings");
    var core = new HandCore(set.Deserialize<Settings>(Settings.Json), c.GetProperty("words").Deserialize<Dictionary<string, string>>())
    {
        Question = set.TryGetProperty("question", out _), Talking = set.TryGetProperty("talking", out _),
    };
    var got = new List<List<string>>();
    foreach (var e in c.GetProperty("events").EnumerateArray())
    {
        var mouse = (e[3][0].GetDouble(), e[3][1].GetDouble());
        got.Add(e[1].GetString() == "take" ? core.Take(e[2], e[0].GetDouble(), mouse) : core.Step(e[0].GetDouble(), mouse));
    }
    Check("hands: " + c.GetProperty("name"), got, c.GetProperty("expect"));
}
foreach (var c in Shared.Load("start-cases.json").EnumerateArray())
    Check("tracker start " + c.GetProperty("settings"), HandCore.StartScript(c.GetProperty("settings").Deserialize<Settings>(Settings.Json), c.GetProperty("check").GetBoolean()), c.GetProperty("expect").GetString());
var wheel = new Notches();
Check("wheel clicks", string.Join(" ", new[] { wheel.Read(0, 30), wheel.Read(0, 30), wheel.Read(0, -45), wheel.Read(120, 0) }), "(0, 0) (0, 1) (0, -1) (3, 0)");

// What --plan prints, word for word the same on both systems
foreach (var c in Shared.Load("describe-cases.json").EnumerateArray())
    foreach (var system in new[] { "windows", "linux" })
        Check($"--plan {system} {c.GetProperty("say")}", New(system).Understand(c.GetProperty("say").GetString()).Describe(system), c.GetProperty(system).GetString());

// Settings survive a round trip, and a broken file falls back to safe ones
var file = Path.Combine(Path.GetTempPath(), $"larkhand-test-{Environment.ProcessId}", "settings.json");
new Settings { Confirm = "careful", Shortcuts = { ["tea"] = "mute" } }.Save(file);
Check("settings kept", Settings.Load(file) is var kept ? kept.Confirm + kept.Shortcuts["tea"] : "", "carefulmute");
File.WriteAllText(file, "{\"confirm\":\"never\",\"gestures\":null}");
Check("unknown level becomes standard", Settings.Load(file).Confirm, "standard");
File.WriteAllText(file, "not json");
Check("broken file", Settings.Load(file).Confirm, "standard");
Directory.Delete(Path.GetDirectoryName(file), true);

foreach (var f in failed.Take(25)) Console.WriteLine("FAILED " + f);
Console.WriteLine(string.Create(CultureInfo.InvariantCulture, $"{passed} passed, {failed.Count} failed, {clock.Elapsed.TotalSeconds:F1} s"));
return failed.Count > 0 ? 1 : 0;

sealed class FakeSystem : ISystem
{
    readonly Dictionary<string, string> answers;
    public readonly List<string> Calls = new();
    public FakeSystem(Dictionary<string, string> answers) => this.answers = answers;
    public string Do(string verb, params string[] words)
    {
        var line = (verb + " " + string.Join("\t", words)).Trim();
        Calls.Add(line);
        return answers.TryGetValue(line, out var a) || answers.TryGetValue(verb, out a) ? a : "";
    }
}

sealed class FakeFront : IFront
{
    readonly bool yes;
    public readonly List<string> Asks = new(), Tells = new(), Done = new();
    public FakeFront(bool yes) => this.yes = yes;
    public bool Ask(string q) { Asks.Add(q); return yes; }
    public void Tell(string words, bool aloud) => Tells.Add(words);
    public void Do(string what) => Done.Add(what);
}
