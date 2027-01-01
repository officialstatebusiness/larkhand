using System.Text.Json;

namespace Larkhand;

/// <summary>Steady when still, quick when moving.</summary>
sealed class Smoothed
{
    double? last;
    double speed, at;

    public double Read(double x, double now)
    {
        if (last == null) { last = x; at = now; return x; }
        double dt = Math.Max(now - at, 0.001);
        at = now;
        double Share(double cutoff) { var r = 2 * Math.PI * cutoff * dt; return r / (r + 1); }
        speed += Share(1) * ((x - last.Value) / dt - speed);
        last += Share(1.2 + 6 * Math.Abs(speed)) * (x - last.Value);
        return last.Value;
    }
}

sealed class HeadPointer
{
    (double Yaw, double Pitch)? neutral;
    readonly Smoothed x = new(), y = new();

    public (double X, double Y) Read(double yaw, double pitch, double now)
    {
        neutral ??= (yaw, pitch);
        return (x.Read(Math.Clamp(0.5 - (yaw - neutral.Value.Yaw) / 0.60, 0, 1), now), y.Read(Math.Clamp(0.5 + (pitch - neutral.Value.Pitch) / 0.40, 0, 1), now));
    }
}

sealed class TiltScroll
{
    double? neutral, since;

    public int Read(double roll, double now)
    {
        neutral ??= roll;
        double tilt = roll - neutral.Value;
        if (Math.Abs(tilt) <= 0.21) { since = null; return 0; }
        since ??= now;
        if (now - since < 0.35) return 0;
        int pixels = (int)(8 + Math.Min((Math.Abs(tilt) - 0.21) / 0.25, 1) * 32);
        return tilt < 0 ? -pixels : pixels;
    }
}

/// <summary>Hand and head control without a camera or a screen: tracker messages in, pointer actions out. Pure logic.
/// Actions are short lines: "move X Y", "down", "up", "click left N", "click right 1", "scroll DX DY" (above zero means up or
/// left), "run WORDS", "listen", "yes", "no", "stop WORDS". The app carries them out in order.</summary>
public sealed class HandCore
{
    static readonly Dictionary<string, string> Poses = new()
    {
        ["Open_Palm"] = "Open hand", ["Closed_Fist"] = "Fist", ["Victory"] = "Two fingers", ["Thumb_Up"] = "Thumbs up", ["Thumb_Down"] = "Thumbs down",
        ["Pointing_Up"] = "Pointing",
    };

    readonly Settings settings;
    readonly IReadOnlyDictionary<string, string> words;
    readonly double doubleClick;
    readonly HeadPointer head = new();
    readonly TiltScroll tilt = new();
    public Box Screen;
    public bool Question, Talking;
    public bool Paused { get; private set; }
    public string Last { get; private set; } = "";
    string seen = "";
    bool dragging, aiming;
    (double X, double Y)? target;
    (double X, double Y) pointer;
    List<(double X, double Y)> posted = new();
    double yieldUntil = -1e9, heardAt = -1e9;
    ((double X, double Y) Place, double Since, bool Done) dwell = ((0, 0), -1e9, true);
    (double At, (double X, double Y) Place, int Count) lastClick = (-1e9, (0, 0), 0);
    List<string> o = new();

    public HandCore(Settings settings, IReadOnlyDictionary<string, string> words, Box? screen = null, double doubleClick = 0.5) =>
        (this.settings, this.words, Screen, this.doubleClick) = (settings, words, screen ?? new(0, 0, 1920, 1080), doubleClick);

    public string Status => (settings.Practice ? "Practice \u00b7 " : "") + (Paused ? "Paused \u00b7 " : "") + seen + (Last != "" ? " \u00b7 last: " + Last : "");

    /// <summary>True while the 60-a-second pointer clock is needed. Otherwise it should be off.</summary>
    public bool Moving => target != null || dragging;

    /// <summary>Call when stopping for any reason, so a button is never left held.</summary>
    public List<string> LetGo()
    {
        o = new();
        Release();
        target = null;
        posted.Clear();
        return o;
    }

    /// <summary>What the tracker page is started with. The face is only looked at when something needs it.</summary>
    public static string StartScript(Settings s, bool check = false)
    {
        string B(bool b) => b ? "true" : "false";
        return $"start({{reach: {s.Reach.ToString(System.Globalization.CultureInfo.InvariantCulture)}, face: {B(check || s.HeadPointer || s.TiltScroll || s.MouthClick)}, " +
            $"extras: {{clutch: {B(s.RaiseToStart)}, drag: {B(s.Drag)}, edges: {B(s.EdgeScroll)}, mouth: {B(s.MouthClick)}}}, eyes: null, check: {B(check)}}})";
    }

    static double? Num(JsonElement m, string a, string b = null)
    {
        if (!m.TryGetProperty(a, out var v)) return null;
        if (b != null && (v.ValueKind != JsonValueKind.Object || !v.TryGetProperty(b, out v))) return null;
        return v.ValueKind == JsonValueKind.Number ? v.GetDouble() : null;
    }
    static bool Flag(JsonElement m, string a) => m.TryGetProperty(a, out var v) && v.ValueKind == JsonValueKind.True;

    /// <summary>One message from the tracker page. mouse is where the real pointer is.</summary>
    public List<string> Take(JsonElement m, double now, (double X, double Y) mouse)
    {
        o = new();
        if (m.ValueKind != JsonValueKind.Object) return o;
        if (m.TryGetProperty("error", out var error) && error.ValueKind != JsonValueKind.Null)
        {
            Release();
            target = null;
            var text = error.ToString();
            o.Add($"stop Hand tracking stopped ({(text.Length > 200 ? text[..200] : text)}).");
            return o;
        }
        if (!m.TryGetProperty("t", out _)) return o;
        heardAt = now;
        var pose = m.TryGetProperty("pose", out var ps) && ps.ValueKind == JsonValueKind.String ? ps.GetString() : "";
        bool pinched = Flag(m, "pinched"), hand = Flag(m, "hand"), pointing = settings.HeadPointer;
        (double X, double Y)? aim = Num(m, "aim", "x") is double ax && Num(m, "aim", "y") is double ay ? (ax, ay) : null;
        aiming = aim != null;
        seen = !hand ? "No hand" : m.TryGetProperty("armed", out var armed) && armed.ValueKind == JsonValueKind.False ? "Hold an open hand still to start"
            : pinched ? "Pinch" : aiming ? "Pointing" : Poses.GetValueOrDefault(pose, "Hand");
        var acts = m.TryGetProperty("acts", out var list) && list.ValueKind == JsonValueKind.Array
            ? list.EnumerateArray().Where(a => a.ValueKind == JsonValueKind.String).Select(a => a.GetString()).ToList() : new();
        if (acts.Contains("back"))
        {
            Paused = !Paused;
            if (Paused) { Release(); target = null; }
            Last = Paused ? "Fist: paused" : "Fist: working again";
            return o;
        }
        if (Paused) return o;
        if (aim != null) Move(aim.Value, now, mouse);
        else if (!pointing && !dragging) target = null;
        if (aiming && !pinched && settings.HoldClick) CheckDwell(now, 0.9);
        else if (!pointing || aiming || pinched) dwell = ((0, 0), now, true);
        foreach (var act in acts) Act(act, pose, pinched, now, mouse);
        if (pointing && !aiming && !pinched && Num(m, "head", "yaw") is double yaw && Num(m, "head", "pitch") is double pitch)
        {
            Move(head.Read(yaw, pitch, now), now, mouse);
            if (settings.DwellClick) CheckDwell(now, 1.2);
        }
        if (settings.TiltScroll && !aiming && !pinched && Num(m, "head", "roll") is double roll && tilt.Read(roll, now) is int dy && dy != 0)
        {
            Last = dy < 0 ? "Head tilt: scroll down" : "Head tilt: scroll up";
            Scroll(0, dy, now);
        }
        return o;
    }

    /// <summary>Called 60 times a second while Moving: glides towards the newest place.</summary>
    public List<string> Step(double now, (double X, double Y) mouse)
    {
        o = new();
        if (dragging && now - heardAt > 1.5) Release();
        if (target == null || Paused) return o;
        if (posted.Count > 0 && posted.All(p => Away(mouse, p) > 40))
        {
            yieldUntil = now + 1.5;
            Release();
            target = null;
            posted.Clear();
            return o;
        }
        double gap = Away(target.Value, pointer);
        if (gap > 0.7)
        {
            double share = gap > 120 ? 0.45 : 0.28;
            pointer = (pointer.X + (target.Value.X - pointer.X) * share, pointer.Y + (target.Value.Y - pointer.Y) * share);
            PostMove();
        }
        return o;
    }

    static double Away((double X, double Y) a, (double X, double Y) b) => Math.Sqrt((a.X - b.X) * (a.X - b.X) + (a.Y - b.Y) * (a.Y - b.Y));
    static int Round(double v) => (int)Math.Floor(v + 0.5);

    void PostMove()
    {
        o.Add($"move {Round(pointer.X)} {Round(pointer.Y)}");
        posted.Add(pointer);
        if (posted.Count > 8) posted.RemoveAt(0);
    }

    bool CanAct(double now) => !settings.Practice && now >= yieldUntil;

    void Move((double X, double Y) p, double now, (double X, double Y) mouse)
    {
        if (!CanAct(now)) { target = null; return; }
        bool fresh = target == null;
        target = (Screen.X + Math.Clamp(p.X, 0, 1) * (Screen.Width - 1), Screen.Y + Math.Clamp(p.Y, 0, 1) * (Screen.Height - 1));
        if (fresh) { pointer = mouse; posted = new() { mouse }; }
    }

    void Release() { if (dragging) { dragging = false; o.Add("up"); } }
    void Scroll(int dx, int dy, double now) { if (CanAct(now)) o.Add($"scroll {dx} {dy}"); }

    void Click(string button, double now, (double X, double Y) mouse)
    {
        if (!CanAct(now)) return;
        Release();
        pointer = mouse;
        dwell = (mouse, now, true);
        int count = 1;
        if (button == "left")
        {
            if (Away(lastClick.Place, mouse) < 30 && now - lastClick.At < doubleClick) count = Math.Min(lastClick.Count + 1, 3);
            lastClick = (now, mouse, count);
        }
        o.Add($"click {button} {count}");
    }

    void Say(string key, string label)
    {
        var say = words.GetValueOrDefault(key) ?? "";
        Last = label + (say != "" ? ": " + say : "");
        if (say != "" && !settings.Practice) o.Add("run " + say);
    }

    void CheckDwell(double now, double hold)
    {
        if (!CanAct(now)) return;
        var spot = target ?? pointer;
        if (Away(spot, dwell.Place) > (dwell.Done ? 60 : 35)) dwell = (spot, now, false);
        else if (!dwell.Done && now - dwell.Since >= hold)
        {
            dwell.Done = true;
            o.Add("click left 1");
            Last = "Held still: click";
        }
    }

    void Act(string act, string pose, bool pinched, double now, (double X, double Y) mouse)
    {
        switch (act)
        {
            case "click":
            case "ok" when pose != "Thumb_Up":
                Last = "Pinch: click";
                Click("left", now, mouse);
                break;
            case "mouth":
                if (Talking) break;
                Last = "Mouth open: click";
                Click("left", now, mouse);
                break;
            case "long":
                Last = "Long pinch: right click";
                Click("right", now, mouse);
                break;
            case "swipeleft" or "swiperight":
                if (!pinched) Say("swipe." + act[5..], "Swipe " + act[5..]);
                break;
            case "left" or "right" or "up" or "down":
                if (!pinched) { Say("swipe." + act, "Flick " + act); break; }
                Last = "Pinch and drag: scrolling";
                Scroll(act == "right" ? 120 : act == "left" ? -120 : 0, act == "down" ? 120 : act == "up" ? -120 : 0, now);
                break;
            case "pick":
                Last = "Pinch and move: dragging";
                if (!CanAct(now) || dragging) break;
                pointer = mouse;
                dragging = true;
                o.Add("down");
                break;
            case "drop":
                if (!dragging) break;
                Last = "Let go: dropped";
                if (target != null) { pointer = target.Value; PostMove(); }
                Release();
                dwell = (pointer, now, true);
                break;
            case "edgeup" or "edgedown" or "edgeleft" or "edgeright":
                Last = "Edge: scrolling";
                Scroll(act == "edgeleft" ? 80 : act == "edgeright" ? -80 : 0, act == "edgeup" ? 80 : act == "edgedown" ? -80 : 0, now);
                break;
            case "menu":
                Last = "Two fingers: listening";
                if (!settings.Practice) o.Add("listen");
                break;
            case "ok" or "no":
                bool yes = act == "ok";
                if (Question && !settings.Practice)
                {
                    Last = yes ? "Thumbs up: yes" : "Thumbs down: no";
                    o.Add(yes ? "yes" : "no");
                }
                else Say(yes ? "thumbUp" : "thumbDown", yes ? "Thumbs up" : "Thumbs down");
                break;
        }
    }
}

/// <summary>Turns pixels of scrolling into whole wheel clicks, keeping the remainder.</summary>
public sealed class Notches
{
    readonly int pixels;
    readonly int[] left = new int[2];
    public Notches(int pixels = 40) => this.pixels = pixels;

    public (int X, int Y) Read(int dx, int dy) => (One(0, dx), One(1, dy));

    int One(int i, int d)
    {
        if ((long)d * left[i] < 0) left[i] = 0;
        left[i] += d;
        int n = left[i] / pixels;
        left[i] -= n * pixels;
        return n;
    }
}
