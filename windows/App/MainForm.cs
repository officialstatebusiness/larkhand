using System.Collections.Concurrent;
using Microsoft.Win32;

namespace Larkhand;

/// <summary>The small window, the tray icon and the off switch. Ties listening, hands, questions and the worker together.</summary>
sealed class MainForm : Form, IFront
{
    const int TalkKey = 1, OffKey = 2, HotKey = 0x312;

    static readonly string SettingsFile = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Larkhand", "settings.json");

    readonly Settings settings = Settings.Load(SettingsFile);
    readonly Computer computer = new();
    readonly Interpreter interpreter;
    readonly Runner runner;
    readonly Ear ear;
    readonly Voice voice = new();
    readonly BlockingCollection<(string Words, int Round)> jobs = new();
    volatile int round;          // goes up when everything waiting is thrown away
    volatile bool spoken;        // the request being carried out was spoken
    HandsForm hands;
    QuestionForm question;
    bool on = true, quitting, talking, locked;
    DateTime openUntil;

    readonly TextBox box = new() { Dock = DockStyle.Fill, PlaceholderText = "Type a command, like: open calculator", AccessibleName = "Command" };
    readonly Label reply = new() { Dock = DockStyle.Fill, AutoEllipsis = true, Padding = new(2, 8, 2, 4), AccessibleName = "Reply", Text = "Hello. Hold Ctrl+Alt+Space and speak, or type above." };
    readonly Label state = new() { Dock = DockStyle.Fill, AutoEllipsis = true, ForeColor = SystemColors.GrayText, TextAlign = ContentAlignment.MiddleLeft };
    readonly Button listen = Flat("Listen"), hand = Flat("Hands"), off = Flat("Turn off");
    readonly NotifyIcon tray = new();
    readonly ToolStripMenuItem trayOff = new(), trayHands = new();
    readonly System.Windows.Forms.Timer due = new(), keys = new() { Interval = 50 }, open = new() { Interval = 250 };

    static Button Flat(string text) => new() { Text = text, AutoSize = true, AutoSizeMode = AutoSizeMode.GrowAndShrink, Padding = new(8, 3, 8, 3), Anchor = AnchorStyles.Left | AnchorStyles.Right };

    public MainForm()
    {
        interpreter = new Interpreter(NameOf(settings), computer.Knows, settings.Shortcuts);
        runner = new Runner(computer, this, settings, interpreter, Net.Fetch);
        ear = new Ear(interpreter, () => computer.AppNames);
        ear.Heard += Hear;
        ear.Partial += w => state.Text = w + "\u2026";

        Text = "Larkhand";
        Icon = Program.Icon;
        Font = new Font("Segoe UI", 10);
        AutoScaleMode = AutoScaleMode.Dpi;
        AutoScaleDimensions = new SizeF(96, 96);
        ClientSize = new Size(430, 218);
        MinimumSize = new Size(380, 240);
        StartPosition = FormStartPosition.CenterScreen;
        MaximizeBox = false;

        var menu = new MenuStrip();
        menu.Items.Add("&Commands", null, (_, _) => ShowCommands());
        menu.Items.Add("&History", null, (_, _) => ShowHistory());
        menu.Items.Add("&Settings", null, (_, _) => ShowSettings());
        MainMenuStrip = menu;

        var table = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 3, RowCount = 4, Padding = new(10) };
        for (int i = 0; i < 3; i++) table.ColumnStyles.Add(new(SizeType.Percent, 33.3f));
        table.RowStyles.Add(new(SizeType.AutoSize));
        table.RowStyles.Add(new(SizeType.Percent, 100));
        table.RowStyles.Add(new(SizeType.AutoSize));
        table.RowStyles.Add(new(SizeType.Absolute, 26));
        foreach (var (c, row) in new (Control, int)[] { (box, 0), (reply, 1), (state, 3) }) { table.Controls.Add(c, 0, row); table.SetColumnSpan(c, 3); }
        table.Controls.Add(listen, 0, 2);
        table.Controls.Add(hand, 1, 2);
        table.Controls.Add(off, 2, 2);
        Controls.Add(table);
        Controls.Add(menu);

        box.KeyDown += (_, e) =>
        {
            if (e.KeyCode != Keys.Enter) return;
            e.SuppressKeyPress = true;
            var words = box.Text.Trim();
            box.Clear();
            if (words != "") Submit(words, false);
        };
        listen.Click += (_, _) => ListenFor(6);
        hand.Click += (_, _) => SwitchHands(hands == null);
        off.Click += (_, _) => Switch(!on);
        off.Font = new Font(Font, FontStyle.Bold);

        var items = new ContextMenuStrip();
        items.Items.Add("Open Larkhand", null, (_, _) => Front());
        items.Items.Add("Listen now", null, (_, _) => ListenFor(6));
        trayHands.Click += (_, _) => SwitchHands(hands == null);
        trayOff.Click += (_, _) => Switch(!on);
        items.Items.Add(trayHands);
        items.Items.Add(trayOff);
        items.Items.Add(new ToolStripSeparator());
        items.Items.Add("Quit", null, (_, _) => { quitting = true; Close(); });
        tray.Icon = Program.Icon;
        tray.ContextMenuStrip = items;
        tray.MouseClick += (_, e) => { if (e.Button == MouseButtons.Left) Front(); };
        tray.Visible = true;

        due.Tick += (_, _) => TakeDue();
        keys.Tick += (_, _) => { if (!TalkKeyDown()) { keys.Stop(); talking = false; openUntil = DateTime.UtcNow.AddSeconds(1.5); open.Start(); } };
        open.Tick += (_, _) => { if (DateTime.UtcNow >= openUntil) { open.Stop(); Listening(); } };
        SystemEvents.SessionSwitch += SessionChanged;
        SystemEvents.PowerModeChanged += PowerChanged;
        new Thread(Work) { IsBackground = true, Name = "worker" }.Start();
    }

    static WakeWord NameOf(Settings s) => new("larkhand", s.Sensitivity, s.RequireHey);

    protected override void OnHandleCreated(EventArgs e) { base.OnHandleCreated(e); HotKeys(on); }
    protected override void OnShown(EventArgs e) { base.OnShown(e); Listening(); box.Focus(); }

    /// <summary>Carries out an action on the window's own thread, in order.</summary>
    void Ui(Action act) { try { if (IsHandleCreated) BeginInvoke(act); } catch (InvalidOperationException) { } }   // closing

    // ---- Requests

    /// <summary>A request from any door: typed, spoken or a gesture.</summary>
    void Submit(string words, bool byVoice)
    {
        if (!on) return;
        if (question != null && Safety.YesOrNo(words) is bool yes) { question.Answer(yes); return; }
        var plan = interpreter.Understand(words);
        if (plan.Steps.Count == 1 && plan.Steps[0].Command.Id is "k.cancel" or "k.hush" or "k.pause")
        {
            // these must work at once, not after whatever is being done now
            Do(plan.Steps[0].Command.Id[2..]);
            return;
        }
        state.Text = "\u201c" + words + "\u201d";
        spoken = byVoice;
        jobs.Add((words, round));
    }

    void Work()
    {
        foreach (var (words, when) in jobs.GetConsumingEnumerable())
        {
            if (when != round) continue;
            try { runner.Run(words); }
            catch (Exception e) { Tell($"That went wrong ({e.Message.Trim()}).", false); }   // one bad request must not end the app
        }
    }

    void CancelAll()
    {
        round++;
        runner.Cancel();
        question?.Answer(false);
        voice.Hush();
    }

    // ---- IFront: called from the worker

    public void Tell(string words, bool aloud) => Ui(() =>
    {
        reply.Text = words;
        if (!on) return;
        if (aloud || (settings.Speak && spoken)) voice.Say(words);
        else if (!Visible || WindowState == FormWindowState.Minimized) Balloon(words);
    });

    void Balloon(string words) => tray.ShowBalloonTip(5000, "Larkhand", words, ToolTipIcon.None);

    /// <summary>Shows Yes and No and waits. Silence for 30 seconds is a no.</summary>
    public bool Ask(string words)
    {
        var answer = new TaskCompletionSource<bool>();
        Ui(() =>
        {
            if (!on) { answer.TrySetResult(false); return; }
            question = new QuestionForm(words, ActiveForm != null);
            question.Done += yes =>
            {
                question = null;
                if (hands != null) hands.Core.Question = false;
                answer.TrySetResult(yes);
                Listening();
            };
            if (hands != null) hands.Core.Question = true;
            question.Show();
            if (spoken && settings.Speak) voice.Say(words);
            Listening();
        });
        bool ok = answer.Task.Wait(TimeSpan.FromSeconds(30)) && answer.Task.Result;
        Ui(() => question?.Answer(false));
        return ok;
    }

    public void Do(string what) => Ui(() =>
    {
        switch (what)
        {
            case "timers": Arm(); break;
            case "shortcuts": Save(); ear.Reload(); break;
            case "hands.on": SwitchHands(true); break;
            case "hands.off": SwitchHands(false); break;
            case "pause": Switch(false); break;
            case "hush": voice.Hush(); break;
            case "cancel": CancelAll(); reply.Text = "Stopped."; break;
            case "help": ShowCommands(); break;
            case "history": ShowHistory(); break;
            case "settings": ShowSettings(); break;
        }
    });

    // ---- Listening

    void HotKeys(bool wanted)
    {
        Native.UnregisterHotKey(Handle, TalkKey);
        Native.UnregisterHotKey(Handle, OffKey);
        if (!wanted) return;
        // Ctrl + Alt, without repeats: Space to talk, Escape to turn everything off
        if (!Native.RegisterHotKey(Handle, TalkKey, 0x4003, 0x20)) state.Text = "Another app uses Ctrl+Alt+Space, so use the Listen button.";
        Native.RegisterHotKey(Handle, OffKey, 0x4003, 0x1B);
    }

    static bool TalkKeyDown() => Native.GetAsyncKeyState(0x20) < 0 && Native.GetAsyncKeyState(0x11) < 0 && Native.GetAsyncKeyState(0x12) < 0;

    protected override void WndProc(ref Message m)
    {
        if (m.Msg == HotKey)
        {
            if (m.WParam == OffKey) Switch(false);
            else { talking = true; voice.Hush(); keys.Start(); Listening(); }
        }
        base.WndProc(ref m);
    }

    void ListenFor(double seconds)
    {
        if (!on) return;
        voice.Hush();
        openUntil = DateTime.UtcNow.AddSeconds(seconds);
        open.Start();
        Listening();
    }

    /// <summary>Opens the microphone only as far as it is needed right now, and says which.</summary>
    void Listening()
    {
        bool open = talking || DateTime.UtcNow < openUntil;
        var mode = !on || locked ? Ear.Mode.Off
            : question != null ? open || spoken || settings.AlwaysListening ? Ear.Mode.Answer : Ear.Mode.Off
            : open ? Ear.Mode.Open : settings.AlwaysListening ? Ear.Mode.Named : Ear.Mode.Off;
        try { ear.Want(mode); }
        catch (Problem p)
        {
            settings.AlwaysListening = false;   // for now only; the saved choice stays
            openUntil = default;
            reply.Text = p.Message;
        }
        if (hands != null) hands.Core.Talking = ear.Now == Ear.Mode.Open;
        listen.Enabled = hand.Enabled = box.Enabled = on;
        off.Text = trayOff.Text = on ? "Turn off" : "Turn on";
        hand.Text = trayHands.Text = hands == null ? "Hands on" : "Hands off";
        trayHands.Enabled = on;
        state.Text = !on ? "Off. Nothing is listening or watching."
            : ear.Now switch { Ear.Mode.Open => "Listening\u2026", Ear.Mode.Named => "Say \u201cLarkhand\u201d and a command.", Ear.Mode.Answer => "Say yes or no.", _ => "Microphone off. Hold Ctrl+Alt+Space to talk." }
            + (hands != null ? " Hands on." : "");
        tray.Text = on ? ear.Now == Ear.Mode.Off ? "Larkhand" : "Larkhand is listening" : "Larkhand is off";
    }

    void Hear(List<string> guesses)
    {
        bool open = talking || DateTime.UtcNow < openUntil;
        if (!on || (voice.Speaking && !talking)) return;   // that was Larkhand's own voice
        switch (Larkhand.Heard.Decide(interpreter, guesses, open, question != null))
        {
            case null: break;
            case "yes": question?.Answer(true); break;
            case "no": question?.Answer(false); break;
            case "awake": ListenFor(6); break;
            case var run:
                if (!talking) openUntil = default;
                Listening();
                Submit(run["run ".Length..], true);
                break;
        }
    }

    // ---- Hands

    void SwitchHands(bool wanted)
    {
        if (wanted == (hands != null) || (wanted && (!on || locked))) return;
        if (!wanted) { hands.Close(); return; }
        hands = new HandsForm(settings, HandAction);
        hands.FormClosed += (_, _) => { hands = null; Listening(); };
        hands.Core.Question = question != null;
        hands.Show();
        Listening();
    }

    void HandAction(string action)
    {
        int space = action.IndexOf(' ');
        var rest = space < 0 ? "" : action[(space + 1)..];
        switch (space < 0 ? action : action[..space])
        {
            case "run": Submit(rest, false); break;
            case "listen": ListenFor(6); break;
            case "yes": question?.Answer(true); break;
            case "no": question?.Answer(false); break;
            case "stop": reply.Text = rest; BeginInvoke(() => SwitchHands(false)); break;
        }
    }

    // ---- The off switch

    void Switch(bool wanted)
    {
        on = wanted;
        if (!on)
        {
            CancelAll();
            talking = false;
            openUntil = default;
            keys.Stop();
            open.Stop();
            SwitchHands(false);
        }
        HotKeys(on);
        reply.Text = on ? "On again." : "Everything is off. Timers keep running.";
        Listening();
    }

    void SessionChanged(object sender, SessionSwitchEventArgs e) => Ui(() =>
    {
        locked = e.Reason is SessionSwitchReason.SessionLock or SessionSwitchReason.ConsoleDisconnect or SessionSwitchReason.RemoteDisconnect;
        if (locked) { talking = false; openUntil = default; SwitchHands(false); question?.Answer(false); }
        Listening();
    });

    void PowerChanged(object sender, PowerModeChangedEventArgs e) { if (e.Mode == PowerModes.Resume) Ui(TakeDue); }

    // ---- Timers

    void Arm()
    {
        due.Stop();
        if (runner.Timers.Wait is not double wait) return;
        due.Interval = (int)Math.Clamp(wait * 1000 + 20, 20, int.MaxValue);
        due.Start();
    }

    void TakeDue()
    {
        foreach (var words in runner.Timers.TakeDue())
        {
            System.Media.SystemSounds.Exclamation.Play();
            reply.Text = words;
            Balloon(words);
            if (on && settings.Speak && !locked) voice.Say(words);
        }
        Arm();
    }

    // ---- Windows of its own

    public void Front() { Show(); WindowState = FormWindowState.Normal; Activate(); box.Focus(); }
    public void FrontFromElsewhere() => Ui(Front);

    void Save()
    {
        try { settings.Save(SettingsFile); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { reply.Text = $"Your settings couldn't be saved ({e.Message.Trim()})."; }
    }

    void ShowCommands() { using var f = new CommandsForm(interpreter); f.ShowDialog(Visible ? this : null); }
    void ShowHistory()
    {
        string[] asked;
        lock (runner.History) asked = runner.History.ToArray();
        using var f = new ListForm("History", "Since Larkhand was opened. This list is never saved.", asked.Length > 0 ? asked : new[] { "Nothing yet." });
        f.ShowDialog(Visible ? this : null);
    }
    void ShowSettings()
    {
        using var f = new SettingsForm(settings);
        if (f.ShowDialog(Visible ? this : null) != DialogResult.OK) return;
        Save();
        interpreter.Wake = NameOf(settings);
        ear.Reload();
        if (hands != null) { SwitchHands(false); SwitchHands(true); }
        Listening();
    }

    protected override void OnFormClosing(FormClosingEventArgs e)
    {
        if (e.CloseReason == CloseReason.UserClosing && !quitting)
        {
            e.Cancel = true;
            Hide();
            Balloon("Larkhand is still here, next to the clock. Right-click it to quit.");
            return;
        }
        SystemEvents.SessionSwitch -= SessionChanged;
        SystemEvents.PowerModeChanged -= PowerChanged;
        on = false;
        CancelAll();
        SwitchHands(false);
        HotKeys(false);
        jobs.CompleteAdding();
        ear.Dispose();
        computer.Dispose();
        tray.Dispose();
        base.OnFormClosing(e);
    }
}

/// <summary>The only place Larkhand goes online: weather and "read the page", and only when asked.</summary>
static class Net
{
    static readonly Lazy<HttpClient> client = new(() =>
    {
        var c = new HttpClient { Timeout = TimeSpan.FromSeconds(10) };
        c.DefaultRequestHeaders.UserAgent.ParseAdd("Larkhand");
        return c;
    });

    public static string Fetch(string url)
    {
        if (!url.StartsWith("https://", StringComparison.Ordinal)) throw new Problem("I only read pages with a safe (https) address.");
        try
        {
            using var stop = new CancellationTokenSource(TimeSpan.FromSeconds(10));
            using var answer = client.Value.Send(new HttpRequestMessage(HttpMethod.Get, url), HttpCompletionOption.ResponseHeadersRead, stop.Token);
            if (!answer.IsSuccessStatusCode) throw new Problem($"That site answered with an error ({(int)answer.StatusCode}).");
            using var from = answer.Content.ReadAsStream(stop.Token);
            var kept = new MemoryStream();
            var part = new byte[65536];
            for (int n; kept.Length < 2_000_000 && (n = from.ReadAsync(part, stop.Token).AsTask().GetAwaiter().GetResult()) > 0;) kept.Write(part, 0, n);
            return System.Text.Encoding.UTF8.GetString(kept.GetBuffer(), 0, (int)kept.Length);
        }
        catch (Exception e) when (e is HttpRequestException or OperationCanceledException or IOException) { throw new Problem("I couldn't reach that. Check the internet connection."); }
    }
}
