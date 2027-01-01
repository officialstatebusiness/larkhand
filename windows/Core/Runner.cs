using System.Globalization;
using System.Net;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Larkhand;

/// <summary>Something that couldn't be done, in words for the person.</summary>
public sealed class Problem : Exception { public Problem(string words) : base(words) { } }

/// <summary>Acts on the computer. Everything goes through one door, so the rest can be tested with a pretend computer.</summary>
public interface ISystem { string Do(string verb, params string[] words); }

public interface IFront
{
    bool Ask(string question);
    void Tell(string words, bool aloud);
    /// <summary>Larkhand's own windows and switches: "hands.on", "pause", "help", "timers"...</summary>
    void Do(string what);
}

/// <summary>Timers and reminders. Nothing polls: NextDue says when to wake up.</summary>
public sealed class Timers
{
    readonly Func<double> clock;
    readonly List<(double At, string Label, bool Reminder)> items = new();
    readonly object gate = new();
    public Timers(Func<double> clock = null) => this.clock = clock ?? (() => DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() / 1000.0);

    public void Add(double after, string label, bool reminder)
    {
        lock (gate)
        {
            items.Add((clock() + after, label, reminder));
            items.Sort((a, b) => a.At.CompareTo(b.At));
        }
    }
    public int CancelAll() { lock (gate) { var n = items.Count; items.Clear(); return n; } }
    public double? NextDue { get { lock (gate) return items.Count > 0 ? items[0].At : null; } }
    public double? Wait => NextDue is double at ? Math.Max(0, at - clock()) : null;

    public List<string> TakeDue()
    {
        lock (gate)
        {
            var now = clock();
            var due = items.Where(t => t.At <= now).Select(t => t.Reminder ? $"Reminder: {t.Label}." : $"{t.Label} is done.").ToList();
            items.RemoveAll(t => t.At <= now);
            return due;
        }
    }

    public string Summary()
    {
        lock (gate)
        {
            if (items.Count == 0) return "No timers or reminders are running.";
            var now = clock();
            return string.Join(" ", items.Select(t => (t.Reminder ? $"Reminder \u201c{t.Label}\u201d" : t.Label) + $" has {Helpers.SpokenTime(Math.Max(0, t.At - now))} left."));
        }
    }
}

/// <summary>Carries out a plan, one step at a time, and asks first where it must.</summary>
public sealed class Runner
{
    readonly ISystem system;
    readonly IFront ui;
    readonly Settings settings;
    readonly Interpreter interpreter;
    readonly Func<string, string> fetch;
    readonly Action<double> pause;
    readonly Func<int, int, long> roll;
    public readonly Timers Timers;
    public string Last { get; private set; } = "";
    public readonly List<string> History = new();
    volatile bool cancelled;
    string done;

    public Runner(ISystem system, IFront ui, Settings settings, Interpreter interpreter, Func<string, string> fetch = null, Timers timers = null,
        Action<double> pause = null, Func<int, int, long> roll = null)
    {
        (this.system, this.ui, this.settings, this.interpreter, this.fetch) = (system, ui, settings, interpreter, fetch);
        Timers = timers ?? new();
        this.pause = pause ?? (s => Thread.Sleep((int)(s * 1000)));
        this.roll = roll ?? ((a, b) => Random.Shared.NextInt64(a, (long)b + 1));
    }

    public void Cancel() => cancelled = true;

    /// <summary>Understands and does it. Returns the replies; stops at the first thing that doesn't work.</summary>
    public List<string> Run(string sentence)
    {
        cancelled = false;
        var replies = new List<string>();
        var plan = interpreter.Understand(sentence);
        if (plan.Heard != null)
        {
            replies.Add(Tell($"I don't know how to \u201c{plan.Heard}\u201d yet." + (plan.Suggestion != null ? $" Try \u201c{plan.Suggestion}\u201d." : "")));
            return replies;
        }
        if (!plan.Understood) return replies;
        lock (History)
        {
            History.Insert(0, sentence);
            if (History.Count > 30) History.RemoveAt(30);
        }
        for (int i = 0; i < plan.Steps.Count; i++)
        {
            if (i > 0) pause(0.35);
            try
            {
                if (cancelled) throw new Problem("Stopped.");
                var reply = Step(plan.Steps[i]);
                if (!string.IsNullOrEmpty(reply)) replies.Add(plan.Steps[i].Command.Id == "k.repeat" ? reply : Tell(reply));
            }
            catch (Problem p) { replies.Add(Tell(p.Message)); break; }
        }
        return replies;
    }

    string Tell(string words, bool aloud = false)
    {
        Last = words;
        ui.Tell(words, aloud);
        return words;
    }

    void Approve(int risk, string question)
    {
        if (cancelled) throw new Problem("Stopped.");
        if (!Safety.LevelAsks(settings.Confirm, risk)) return;
        if (!ui.Ask(question)) throw new Problem("OK, I didn't do it.");
        if (cancelled) throw new Problem("Stopped.");
    }

    /// <summary>Carries out a safety rule; anything not already asked about falls to the chosen level.</summary>
    void Obey((Safety.Answer What, string Words) rule, int risk, string question)
    {
        if (rule.What == Safety.Answer.Refuse) throw new Problem(rule.Words);
        Approve(rule.What == Safety.Answer.Ask ? 2 : risk, rule.Words != "" ? rule.Words : question);
    }

    (string State, string Label) Focus()
    {
        var parts = (system.Do("focus") ?? "").Split('\t');
        return (parts[0] is "password" or "text" or "other" ? parts[0] : "unknown", parts.Length > 1 ? parts[1] : "");
    }

    string Front() => (system.Do("front") ?? "").Split('\t')[0];

    void Press(List<string> mods, string key, int risk = 0, string name = null)
    {
        var (state, label) = Focus();
        var combo = string.Join("+", mods.Append(key));
        Obey(Safety.KeyRule(mods, key, Front(), state, label), risk, $"Press {name ?? combo}?");
        system.Do("keys", combo);
    }

    void Type(string text)
    {
        var (state, _) = Focus();
        Obey(Safety.TypeRule(text, Front(), state), 1, $"Type \u201c{(text.Length <= 60 ? text : text[..60] + "\u2026")}\u201d?");
        system.Do("type", text);
    }

    void Click(string spoken)
    {
        var (target, nth) = Helpers.ClickTarget(spoken);
        if (target == "") throw new Problem("Click what?");
        Activate(system.Do("find", target, nth.ToString(CultureInfo.InvariantCulture)), target);
    }

    void Activate(string found, string wanted)
    {
        if (string.IsNullOrEmpty(found)) throw new Problem($"I couldn't find \u201c{wanted}\u201d in the front window.");
        var parts = found.Split('\t', 2);
        var label = parts.Length > 1 && parts[1] != "" ? parts[1] : wanted;
        Approve(Helpers.RiskyLabel(label) || Helpers.RiskyLabel(wanted) ? 2 : 1, $"Click \u201c{label}\u201d?");
        system.Do("press", parts[0]);
        done = $"Clicked \u201c{label}\u201d.";
    }

    void GoOnline(string host)
    {
        if (fetch == null) throw new Problem("Going online isn't available here.");
        if (!settings.Online && !ui.Ask($"Go online to {host}?")) throw new Problem("OK, I stayed offline.");
    }

    static string Name(string path) => Regex.Split(path.TrimEnd('/', '\\'), @"[/\\]")[^1];
    static string Need(string found, string words) => string.IsNullOrEmpty(found) ? throw new Problem(words) : found;

    public string Step(Invocation s)
    {
        var c = s.Command;
        if (c.Unavailable(interpreter.System) is string reason) throw new Problem(reason);
        if (c.KeysOn(interpreter.System) is string keys)
        {
            var parts = keys.Split('+').ToList();
            Press(parts.GetRange(0, parts.Count - 1), parts[^1], c.Risk, c.Summary);
            return c.Summary + ".";
        }
        int dot = c.Id.IndexOf('.');
        string area = dot < 0 ? c.Id : c.Id[..dot], name = dot < 0 ? "" : c.Id[(dot + 1)..];
        switch (area)
        {
            case "zoom": Press(new() { "ctrl" }, name == "in" ? "=" : name == "out" ? "-" : "0"); return null;
            case "app": return App(name, s, c);
            case "win": return Window(name, s, c);
            case "missionControl": system.Do("win", "showAll"); return null;
            case "where":
                var front = system.Do("front").Split('\t', 2);
                return front[0] == "" ? "No window is in front." : front.Length > 1 && front[1] != "" && front[1] != front[0] ? $"{front[0]}, {front[1]}." : front[0] + ".";
            case "vol":
                if (name is "mute" or "unmute") { system.Do("vol." + name); return name == "mute" ? "Muted." : "Sound on."; }
                if (name == "get") return system.Do("vol.get") is var now && now == "muted" ? "The sound is muted." : $"The volume is {now}.";
                return $"Volume {Level("vol", name, s)}.";
            case "bright": return $"Brightness {Level("bright", name, s)}.";
            case "media": system.Do("media", name); return null;
            case "info": return Info(name);
            case "sys": return SystemThing(name, s, c);
            case "folder": return Folder(name, s, c);
            case "finder": system.Do("folder.open", "home"); return null;
            case "files": return TrashFiles();
            case "file": return OpenFile(name, s);
            case "type":
                var text = s.Text("text") ?? "";
                if (s.Utterance.Keys[0] != "type" || settings.Punctuation) text = Helpers.Punctuate(text);
                if (s.Slots["text"].To == s.Utterance.Keys.Length)
                {
                    var tail = s.Utterance.Text[(s.Utterance.Words[^1].End - 1)..].Trim();
                    if (tail is "!" or "?" && !text.EndsWith(tail, StringComparison.Ordinal)) text += tail;
                }
                Type(text);
                return null;
            case "key":
                if (Helpers.KeyCombo(s.Text("keys")) is not { } combo) { Click(s.Text("keys")); return done; }
                Press(combo.Mods, combo.Key, c.Risk);
                return null;
            case "click":
                if (name == "here") return ClickHere("left", "Click");
                Click(s.Text("target"));
                return done;
            case "mouse": return name == "right" ? ClickHere("right", "Right-click") : ClickHere("double", "Double-click");
            case "menu":
                string item = Regex.Replace(s.Text("item"), "^the ", "", RegexOptions.IgnoreCase), menu = Regex.Replace(s.Text("menu"), "^the | menu$", "", RegexOptions.IgnoreCase);
                Activate(system.Do("menu.find", item, menu), s.Text("item"));
                return done;
            case "scroll":
                var k = s.Utterance.Keys;
                int amount = k.Contains("lot") || k[0] == "page" ? 8 : k.Contains("bit") || k.Contains("little") ? 2 : 4;
                system.Do("scroll", k.Contains("up") ? "up" : "down", amount.ToString(CultureInfo.InvariantCulture));
                return null;
            case "find":
                Press(new() { "ctrl" }, "f");
                pause(0.3);
                Type(s.Text("text"));
                return null;
            case "tab":
                var n = s.Number("n");
                if (n is not (>= 1 and <= 9)) throw new Problem("Tabs 1 to 9 can be opened by number.");
                Press(new() { interpreter.System == "windows" || !Front().ToLowerInvariant().Contains("firefox") ? "ctrl" : "alt" }, n.Value.ToString(CultureInfo.InvariantCulture));
                return null;
            case "web": return Web(name, s);
            case "read": Read("selection", "Nothing is selected that I can read."); return null;
            case "page": Read("page", "I can't read the text of this page."); return null;
            case "screen":
                if (name == "window") { Read("window.text", "This window doesn't share its text."); return null; }
                if (name == "pointer") return system.Do("pointer") is var under && !string.IsNullOrEmpty(under) ? under : "Nothing there has a name.";
                var names = system.Do("controls").Split('\n', StringSplitOptions.RemoveEmptyEntries);
                if (names.Length == 0) throw new Problem("This window doesn't share its buttons.");
                return $"You can click: {string.Join(", ", names.Take(25))}.";
            case "clip":
                if (name == "read") { Read("clipboard", "There is no text on the clipboard."); return null; }
                Approve(2, "Empty the clipboard?");
                system.Do("clipboard.clear");
                return "The clipboard is empty.";
            case "timer": return Timer(name, s);
            case "calc": return $"That's {Helpers.Show(Helpers.Calculate(Helpers.CalcKeys(s.Keys("expr"), s.Utterance.Keys[0])).Value)}.";
            case "convert":
                var v = Helpers.Conversion(s.Keys("what"), s.Keys("target")).Value;
                return $"{Helpers.Show(v.N)} {Helpers.UnitName(v.Words)} is {Helpers.Show(Helpers.Convert(v.N, v.From, v.To))} {Helpers.UnitName(s.Keys("target"))}.";
            case "say": Tell(s.Text("text"), true); return null;
            case "random":
                if (name == "coin") return roll(0, 1) != 0 ? "Heads." : "Tails.";
                int lo = (int)Math.Clamp(s.Number("lo") ?? 1, int.MinValue, int.MaxValue), hi = (int)Math.Clamp(s.Number("hi") ?? 6, int.MinValue, int.MaxValue);
                return $"{roll(Math.Min(lo, hi), Math.Max(lo, hi))}.";
            case "my": return Mine(name, s);
            case "hand": ui.Do("hands." + name); return null;
            case "k":
                if (name == "repeat") { var last = Last != "" ? Last : "I haven't said anything yet."; ui.Tell(last, true); return last; }
                if (name == "hello") return "I'm here.";
                ui.Do(name);
                return null;
            default: throw new Problem("I can't do that here yet.");
        }
    }

    string App(string name, Invocation s, Command c)
    {
        var app = s.Text("app");
        switch (name)
        {
            case "list":
                var names = system.Do("app.list").Split('\n', StringSplitOptions.RemoveEmptyEntries);
                return names.Length > 0 ? $"Open now: {string.Join(", ", names)}." : "No apps are open.";
            case "open" or "bare":
                if (system.Do("app.find", app) is var found && !string.IsNullOrEmpty(found)) { system.Do("app.open", found); return $"Opened {found}."; }
                if (Helpers.WellKnownFolder(app) is string folder) { system.Do("folder.open", folder); return $"Opened {folder}."; }
                if (Helpers.LooksLikeAddress(app)) return OpenSite(app);
                throw new Problem($"I couldn't find an app called \u201c{app}\u201d.");
            case "switch":
                var shown = system.Do("app.switch", app);
                if (string.IsNullOrEmpty(shown))
                {
                    shown = Need(system.Do("app.find", app), $"I couldn't find an app called \u201c{app}\u201d.");
                    system.Do("app.open", shown);
                }
                return $"Switched to {shown}.";
            case "hide":
                var key = Wording.Simplify(app);
                if (key is "everything else" or "others" or "other apps" or "all others" or "the others") { system.Do("app.hideOthers"); return "Hid everything else."; }
                return $"Hid {Need(system.Do("app.hide", key is "this app" or "this" or "app" or "it" ? "" : app), $"\u201c{app}\u201d isn't open.")}.";
        }
        var running = Need(system.Do("app.running", Wording.Simplify(app) is "this app" or "this" or "it" ? "" : app), $"\u201c{app}\u201d isn't open.");
        if (name == "quit")
        {
            Approve(c.Risk, $"Close {running}?");
            system.Do("app.quit", running);
            return $"Asked {running} to close.";
        }
        Approve(2, $"Force {running} to close? Unsaved work in it will be lost.");
        system.Do("app.force", running);
        return $"Forced {running} to close.";
    }

    string Window(string name, Invocation s, Command c)
    {
        switch (name)
        {
            case "place":
                var where = s.Text("where");
                var kind = where == null ? "center" : Helpers.Placement(where)
                    ?? throw new Problem($"I don't know where \u201c{where}\u201d is. Try left, right, top, bottom, a corner or the middle.");
                system.Do("win", "place", kind);
                return "Moved the window.";
            case "close": Approve(c.Risk, "Close the front window?"); break;
            case "switchTitle": return $"Switched to {Need(system.Do("win.title", s.Text("title")), $"I couldn't find a window called \u201c{s.Text("title")}\u201d.")}.";
            case "next" when s.Utterance.Keys[0] is "previous" or "last": name = "previous"; break;
        }
        system.Do("win", name);
        return name switch { "minimize" => "Minimised.", "restore" => "Brought back.", "maximize" => "Filled the screen.", "close" => "Closed the window.", "sideBySide" => "Side by side.", _ => null };
    }

    long Level(string what, string name, Invocation s)
    {
        var n = s.Number("n");
        if (name != "set") n = (int.TryParse(system.Do(what + ".get"), NumberStyles.None, CultureInfo.InvariantCulture, out var now) ? now : 0) + (name == "up" ? 1 : -1) * (n ?? 10);
        n = Math.Clamp(n ?? 0, 0, 100);
        system.Do(what + ".set", n.Value.ToString(CultureInfo.InvariantCulture));
        return n.Value;
    }

    string Info(string name)
    {
        if (name == "battery") return system.Do("battery");
        var now = DateTime.Now;
        return name == "time" ? now.ToString(settings.Clock24 ? "'It''s 'HH:mm'.'" : "'It''s 'h:mm tt'.'", CultureInfo.InvariantCulture)
            : now.ToString("'It''s 'dddd, d MMMM yyyy'.'", CultureInfo.InvariantCulture);
    }

    string SystemThing(string name, Invocation s, Command c)
    {
        if (name == "screenshot") return system.Do("screenshot");
        if (name == "dark")
        {
            var words = s.Utterance.Keys;
            var way = words.Contains("toggle") ? "toggle" : words.Any(w => w is "light" or "off" or "disable") ? "off" : "on";
            Approve(c.Risk, way == "toggle" ? "Switch dark mode?" : $"Turn dark mode {way}?");
            system.Do("dark", way);
            return null;
        }
        Approve(name == "lock" ? 1 : 2, name switch
        {
            "lock" => "Lock the screen?",
            "sleep" => "Put the computer to sleep?",
            "restart" => "Restart the computer? Save your work first.",
            "shutdown" => "Shut down the computer? Save your work first.",
            _ => "Sign out? Save your work first.",
        });
        system.Do("power", name);
        return null;
    }

    string Folder(string name, Invocation s, Command c)
    {
        if (name == "open")
        {
            var spoken = s.Text("folder");
            var path = Need(system.Do("folder.find", Helpers.WellKnownFolder(spoken) ?? "", spoken), $"I couldn't find a folder called \u201c{spoken}\u201d.");
            system.Do("path.open", path);
            return $"Opened {Name(path)}.";
        }
        var where = Helpers.WellKnownFolder(s.Text("place") ?? "desktop")
            ?? throw new Problem("I can make folders on the desktop or in documents, downloads, pictures, music or videos.");
        var wanted = Need(Helpers.CleanName(s.Text("name") ?? "New folder"), "That name can't be used for a folder.");
        Approve(c.Risk, $"Make a folder called \u201c{wanted}\u201d?");
        return $"Made \u201c{system.Do("folder.create", where, wanted)}\u201d in {where}.";
    }

    string TrashFiles()
    {
        var files = system.Do("files.selected").Split('\n', StringSplitOptions.RemoveEmptyEntries);
        if (files.Length == 0) throw new Problem("No files are selected.");
        var shown = string.Join(", ", files.Take(5).Select(Name)) + (files.Length > 5 ? $" and {files.Length - 5} more" : "");
        var bin = interpreter.System == "windows" ? "Recycle Bin" : "Trash";
        Approve(2, $"Move {(files.Length == 1 ? "1 item" : $"{files.Length} items")} to the {bin}: {shown}?");
        return $"Moved {system.Do("files.trash", files)} to the {bin}.";
    }

    string OpenFile(string name, Invocation s)
    {
        string path;
        if (name == "latestDownload")
        {
            path = Need(system.Do("file.latest"), "Your Downloads folder is empty.");
            if (s.Utterance.Keys[0] is "show" or "reveal") { system.Do("path.show", path); return $"Here is {Name(path)}."; }
        }
        else path = Need(system.Do("file.find", s.Text("name")), $"I couldn't find a file called \u201c{s.Text("name")}\u201d in your own folders.");
        if (Helpers.RunsAsProgram(Name(path))) Approve(2, $"{Name(path)} is a program. Run it?");
        system.Do("path.open", path);
        return $"Opened {Name(path)}.";
    }

    string ClickHere(string button, string verb)
    {
        var label = system.Do("pointer") ?? "";
        if (Helpers.RiskyLabel(label) && button != "right") Approve(2, $"{verb} \u201c{label}\u201d?");
        else Approve(1, verb + " here?");
        system.Do("click", button);
        return null;
    }

    string OpenSite(string spoken)
    {
        var url = Helpers.Address(spoken) ?? throw new Problem($"\u201c{spoken}\u201d doesn't look like a web address.");
        system.Do("url", url);
        return $"Opened {Helpers.Host(url)}.";
    }

    string Web(string name, Invocation s)
    {
        switch (name)
        {
            case "open": return OpenSite(s.Text("site") + (s.Text("tld") is string tld ? " dot " + tld : ""));
            case "search":
                if (!Regex.IsMatch(settings.Search, @"^https://[A-Za-z0-9.-]+\.[A-Za-z]{2,}/")) throw new Problem("The search address in Settings isn't a web address.");
                system.Do("url", settings.Search + Helpers.Percent(s.Text("query")));
                return $"Searching for \u201c{s.Text("query")}\u201d.";
            case "read":
                var url = Helpers.Address(s.Text("site")) ?? throw new Problem($"\u201c{s.Text("site")}\u201d doesn't look like a web address.");
                GoOnline(Helpers.Host(url));
                var words = PageWords(fetch(url));
                Tell(words != "" ? words : "That page has no text I can read.", true);
                return null;
        }
        var place = s.Text("place") ?? settings.Place;
        if (string.IsNullOrEmpty(place)) throw new Problem("Say a place, like \u201cweather in Chicago\u201d, or set your usual place in Settings.");
        GoOnline("open-meteo.com");
        try
        {
            using var found = JsonDocument.Parse(fetch("https://geocoding-api.open-meteo.com/v1/search?count=1&name=" + Helpers.Percent(place)));
            if (!found.RootElement.TryGetProperty("results", out var spots) || spots.GetArrayLength() == 0) throw new Problem($"I couldn't find a place called \u201c{place}\u201d.");
            var spot = spots[0];
            string At(string n) => spot.GetProperty(n).GetDouble().ToString("F3", CultureInfo.InvariantCulture);
            using var w = JsonDocument.Parse(fetch($"https://api.open-meteo.com/v1/forecast?latitude={At("latitude")}&longitude={At("longitude")}&current=temperature_2m,weather_code" +
                "&daily=temperature_2m_max,temperature_2m_min,precipitation_probability_max&forecast_days=1&timezone=auto" +
                $"&temperature_unit={(settings.Fahrenheit ? "fahrenheit" : "celsius")}"));
            JsonElement now = w.RootElement.GetProperty("current"), day = w.RootElement.GetProperty("daily");
            string Round(JsonElement e) => Math.Round(e.GetDouble()).ToString("0", CultureInfo.InvariantCulture);
            var rain = day.GetProperty("precipitation_probability_max")[0];
            return $"{spot.GetProperty("name").GetString()}: {Round(now.GetProperty("temperature_2m"))} degrees and {Sky(now.GetProperty("weather_code").GetInt32())}. " +
                $"Today {Round(day.GetProperty("temperature_2m_min")[0])} to {Round(day.GetProperty("temperature_2m_max")[0])}" +
                (rain.ValueKind == JsonValueKind.Number ? $", {Round(rain)} percent chance of rain" : "") + ". Weather data by Open-Meteo.com.";
        }
        catch (Exception e) when (e is JsonException or KeyNotFoundException or InvalidOperationException or FormatException or IndexOutOfRangeException)
        {
            throw new Problem("The weather service sent something I couldn't read.");
        }
    }

    static string Sky(int code) => code switch
    {
        0 => "clear", 1 => "mostly clear", 2 => "partly cloudy", 3 => "cloudy", 45 or 48 => "foggy", 51 => "light drizzle", 53 => "drizzle", 55 => "heavy drizzle",
        56 or 57 => "freezing drizzle", 61 => "light rain", 63 => "rain", 65 => "heavy rain", 66 or 67 => "freezing rain", 71 => "light snow", 73 => "snow",
        75 => "heavy snow", 77 => "snow grains", 80 => "light showers", 81 => "showers", 82 => "heavy showers", 85 => "snow showers", 86 => "heavy snow showers",
        95 => "thunderstorms", 96 or 99 => "thunderstorms with hail", _ => "mixed weather",
    };

    /// <summary>Title and opening paragraphs of a web page, as plain text.</summary>
    public static string PageWords(string html)
    {
        const RegexOptions All = RegexOptions.IgnoreCase | RegexOptions.Singleline;
        string Clean(string s) => string.Join(" ", WebUtility.HtmlDecode(Regex.Replace(s, "<[^>]*>", " ", All)).Split((char[])null, StringSplitOptions.RemoveEmptyEntries));
        html = Regex.Replace(html, @"<(script|style|noscript|svg)\b.*?</\1\s*>", " ", All);
        var title = Clean(Regex.Match(html, @"<title[^>]*>(.*?)</title>", All).Groups[1].Value);
        var text = string.Join(" ", Regex.Matches(html, @"<p\b[^>]*>(.*?)</p>", All).Select(m => Clean(m.Groups[1].Value)).Where(p => p.Length > 40));
        if (text.Length > 900) text = text[..text.LastIndexOf(' ', 900)] + "\u2026";
        return string.Join(". ", new[] { title, text }.Where(x => x != ""));
    }

    void Read(string verb, string nothing) => Tell(Need((system.Do(verb) ?? "").Trim(), nothing), true);

    string Timer(string name, Invocation s)
    {
        if (name == "status") return Timers.Summary();
        if (name == "cancel")
        {
            var n = Timers.CancelAll();
            ui.Do("timers");
            return n > 0 ? "Cancelled." : "No timers were running.";
        }
        var secs = Helpers.Seconds(s.Keys("d")).Value;
        if (secs > 7 * 86400) throw new Problem("The longest timer is a week.");
        var spoken = Helpers.SpokenTime(secs);
        bool remind = name == "remind";
        Timers.Add(secs, remind ? s.Text("task") : $"The {spoken} timer", remind);
        ui.Do("timers");
        return remind ? $"I'll remind you in {spoken}." : $"Timer set for {spoken}.";
    }

    string Mine(string name, Invocation s)
    {
        if (name == "list")
            return interpreter.MyCommands.Count == 0 ? "You haven't made any shortcuts yet."
                : $"Your shortcuts: {string.Join("; ", interpreter.MyCommands.OrderBy(t => t.Key, StringComparer.Ordinal).Select(t => $"{t.Key}: {t.Value}"))}.";
        var trigger = s.Text("trigger");
        if (name == "forget")
        {
            if (!interpreter.RemoveMyCommand(trigger)) throw new Problem($"You have no shortcut called \u201c{trigger}\u201d.");
            ui.Do("shortcuts");
            return "Forgotten.";
        }
        var (from, to) = s.Slots["action"];
        if (interpreter.AddMyCommand(trigger, s.Utterance.Text[s.Utterance.Words[from].Start..s.Utterance.Words[to - 1].End]) is string problem) throw new Problem(problem);
        ui.Do("shortcuts");
        return $"Saved. Say \u201c{trigger}\u201d to use it.";
    }
}
