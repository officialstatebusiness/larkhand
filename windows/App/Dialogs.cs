namespace Larkhand;

/// <summary>A yes or no question. It stays on top but doesn't take the keyboard from the app you are using.</summary>
sealed class QuestionForm : Form
{
    readonly bool keyboard;
    bool answered;
    public event Action<bool> Done;

    public QuestionForm(string words, bool keyboard)
    {
        this.keyboard = keyboard;
        Text = "Larkhand asks";
        Icon = Program.Icon;
        Font = new Font("Segoe UI", 11);
        AutoScaleMode = AutoScaleMode.Dpi;
        AutoScaleDimensions = new SizeF(96, 96);
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = MinimizeBox = ShowInTaskbar = false;
        TopMost = true;
        StartPosition = FormStartPosition.CenterScreen;
        AutoSize = true;
        AutoSizeMode = AutoSizeMode.GrowAndShrink;
        var no = new Button { Text = "&No", AutoSize = true, Padding = new(18, 5, 18, 5) };
        var yes = new Button { Text = "&Yes", AutoSize = true, Padding = new(18, 5, 18, 5) };
        no.Click += (_, _) => Answer(false);
        yes.Click += (_, _) => Answer(true);
        var row = new FlowLayoutPanel { AutoSize = true, FlowDirection = FlowDirection.RightToLeft, Dock = DockStyle.Fill };
        row.Controls.Add(no);
        row.Controls.Add(yes);
        var all = new TableLayoutPanel { AutoSize = true, ColumnCount = 1, Padding = new(18) };
        all.Controls.Add(new Label { Text = words, AutoSize = true, MaximumSize = new(440, 0), Margin = new(3, 3, 3, 16), UseMnemonic = false });
        all.Controls.Add(row);
        Controls.Add(all);
        AcceptButton = CancelButton = no;   // Return and Escape are both the safe answer
        FormClosing += (_, _) => Answer(false);
        if (keyboard) ActiveControl = no;
    }

    protected override bool ShowWithoutActivation => !keyboard;
    protected override CreateParams CreateParams { get { var p = base.CreateParams; if (!keyboard) p.ExStyle |= 0x08000000; return p; } }

    public void Answer(bool yes)
    {
        if (answered) return;
        answered = true;
        Hide();
        Done?.Invoke(yes);
        BeginInvoke(Dispose);
    }
}

class ListForm : Form
{
    public ListForm(string title, string about, IEnumerable<string> lines)
    {
        Text = title;
        Icon = Program.Icon;
        Font = new Font("Segoe UI", 10);
        ClientSize = new Size(560, 480);
        StartPosition = FormStartPosition.CenterScreen;
        var list = new ListBox { Dock = DockStyle.Fill, IntegralHeight = false, BorderStyle = BorderStyle.None, AccessibleName = title };
        list.Items.AddRange(lines.ToArray<object>());
        Controls.Add(list);
        Controls.Add(new Label { Text = about, Dock = DockStyle.Top, Height = 34, Padding = new(6), ForeColor = SystemColors.GrayText });
    }
}

/// <summary>Everything you can say, with a search box.</summary>
sealed class CommandsForm : Form
{
    public CommandsForm(Interpreter interpreter)
    {
        Text = "Everything you can say";
        Icon = Program.Icon;
        Font = new Font("Segoe UI", 10);
        ClientSize = new Size(760, 560);
        StartPosition = FormStartPosition.CenterScreen;
        var find = new TextBox { Dock = DockStyle.Top, PlaceholderText = "Search", AccessibleName = "Search commands" };
        var list = new ListView { Dock = DockStyle.Fill, View = View.Details, FullRowSelect = true, BorderStyle = BorderStyle.None, HeaderStyle = ColumnHeaderStyle.Nonclickable, ShowItemToolTips = true, AccessibleName = "Commands" };
        list.Columns.Add("What it does", 370);
        list.Columns.Add("Say, for example", 360);
        var titles = Shared.Load("commands.json").GetProperty("groups");
        void Fill()
        {
            list.BeginUpdate();
            list.Items.Clear();
            list.Groups.Clear();
            foreach (var group in interpreter.Commands.GroupBy(c => c.Group))
            {
                var g = new ListViewGroup(titles.GetProperty(group.Key).GetString());
                list.Groups.Add(g);
                foreach (var c in group)
                {
                    var no = c.Unavailable(interpreter.System);
                    var what = c.Summary + (no != null ? " (not on Windows)" : "");
                    var say = string.Join(", or ", c.Examples.Take(2));
                    if (!(what + " " + say).Contains(find.Text.Trim(), StringComparison.CurrentCultureIgnoreCase)) continue;
                    list.Items.Add(new ListViewItem(new[] { what, say }, g) { ToolTipText = no ?? "", ForeColor = no != null ? SystemColors.GrayText : SystemColors.WindowText });
                }
            }
            list.EndUpdate();
        }
        find.TextChanged += (_, _) => Fill();
        Fill();
        Controls.Add(list);
        Controls.Add(find);
    }
}

sealed class SettingsForm : Form
{
    readonly TabControl tabs = new() { Dock = DockStyle.Fill };
    Action save = () => { };

    public SettingsForm(Settings s)
    {
        Text = "Larkhand settings";
        Icon = Program.Icon;
        Font = new Font("Segoe UI", 10);
        AutoScaleMode = AutoScaleMode.Dpi;
        AutoScaleDimensions = new SizeF(96, 96);
        ClientSize = new Size(540, 500);
        StartPosition = FormStartPosition.CenterScreen;
        MinimizeBox = MaximizeBox = false;

        var p = Page("General");
        Note(p, "Larkhand always asks before anything that may not be undone: the Recycle Bin, forcing an app to close, restart, shut down, sleep, sign out, buttons like Send or Delete, and Return in messaging apps. Nothing here turns that off.");
        var confirm = new ComboBox { DropDownStyle = ComboBoxStyle.DropDownList, Width = 480, AccessibleName = "When to ask" };
        confirm.Items.AddRange(new object[] { "Ask only then", "Also ask before typing, clicking and other changes", "Ask before everything" });
        confirm.SelectedIndex = Math.Max(0, Array.IndexOf(Safety.Levels, s.Confirm));
        p.Controls.Add(confirm);
        save += () => s.Confirm = Safety.Levels[confirm.SelectedIndex];
        Check(p, "Speak the answers to spoken requests", s.Speak, v => s.Speak = v);
        Check(p, "Turn spoken \u201ccomma\u201d and \u201cquestion mark\u201d into marks", s.Punctuation, v => s.Punctuation = v);
        Check(p, "24-hour clock", s.Clock24, v => s.Clock24 = v);
        Check(p, "Fahrenheit", s.Fahrenheit, v => s.Fahrenheit = v);
        Check(p, "Go online for weather and page reading without asking each time", s.Online, v => s.Online = v);
        Write(p, "Your usual place, for the weather", s.Place, v => s.Place = v);
        Write(p, "Search address (the words you search for are sent to this site)", s.Search, v => s.Search = v);

        p = Page("Listening");
        Note(p, "Speech is understood on this computer by the recogniser built into Windows. Hold Ctrl+Alt+Space to talk, or switch on the name.");
        Check(p, "Keep listening for the name \u201cLarkhand\u201d (keeps the microphone on)", s.AlwaysListening, v => s.AlwaysListening = v);
        Check(p, "Only after \u201chey\u201d or \u201cokay\u201d, as in \u201chey Larkhand\u201d", s.RequireHey, v => s.RequireHey = v);
        Slide(p, "How easily it hears its name", s.Sensitivity, 0, 1, v => s.Sensitivity = v);

        p = Page("Hands and head");
        Note(p, "Point to move the pointer, pinch to click, pinch and hold for a right click, pinch and move to scroll, make a fist to pause. A click you make with your hand is your own click: Larkhand doesn't ask about it.");
        Check(p, "Practice: show what it sees but do nothing", s.Practice, v => s.Practice = v);
        Check(p, "Start only after an open hand is held still", s.RaiseToStart, v => s.RaiseToStart = v);
        Check(p, "Pinch and move drags instead of scrolling", s.Drag, v => s.Drag = v);
        Check(p, "Scroll when pointing at the edge of the view", s.EdgeScroll, v => s.EdgeScroll = v);
        Check(p, "Click by holding the pointing hand still", s.HoldClick, v => s.HoldClick = v);
        Check(p, "Move the pointer with the head", s.HeadPointer, v => s.HeadPointer = v);
        Check(p, "Click by holding the head still", s.DwellClick, v => s.DwellClick = v);
        Check(p, "Scroll by tilting the head", s.TiltScroll, v => s.TiltScroll = v);
        Check(p, "Click by opening the mouth", s.MouthClick, v => s.MouthClick = v);
        Slide(p, "How far the hand has to move (further right is further)", s.Reach, 0.3, 1, v => s.Reach = v);

        p = Page("Gestures");
        Note(p, "What each gesture says for you. Any command works; leave it empty for nothing.");
        var now = HandsForm.Words(s);
        foreach (var (key, title) in new[] { ("swipe.left", "Flick left"), ("swipe.right", "Flick right"), ("swipe.up", "Flick up"), ("swipe.down", "Flick down"), ("thumbUp", "Thumbs up"), ("thumbDown", "Thumbs down") })
            Write(p, title, now.GetValueOrDefault(key, ""), v => { if (v != now.GetValueOrDefault(key, "")) s.Gestures[key] = v; });

        var ok = new Button { Text = "Save", AutoSize = true, DialogResult = DialogResult.OK };
        var no = new Button { Text = "Cancel", AutoSize = true, DialogResult = DialogResult.Cancel };
        ok.Click += (_, _) => save();
        var row = new FlowLayoutPanel { Dock = DockStyle.Bottom, AutoSize = true, FlowDirection = FlowDirection.RightToLeft, Padding = new(6) };
        row.Controls.Add(no);
        row.Controls.Add(ok);
        Controls.Add(tabs);
        Controls.Add(row);
        (AcceptButton, CancelButton) = (ok, no);
    }

    FlowLayoutPanel Page(string title)
    {
        var page = new TabPage(title) { UseVisualStyleBackColor = true };
        var flow = new FlowLayoutPanel { Dock = DockStyle.Fill, FlowDirection = FlowDirection.TopDown, WrapContents = false, AutoScroll = true, Padding = new(10) };
        page.Controls.Add(flow);
        tabs.TabPages.Add(page);
        return flow;
    }

    static void Note(Control p, string words) => p.Controls.Add(new Label { Text = words, AutoSize = true, MaximumSize = new(480, 0), Margin = new(3, 3, 3, 10) });

    void Check(Control p, string words, bool now, Action<bool> set)
    {
        var c = new CheckBox { Text = words, Checked = now, AutoSize = true };
        p.Controls.Add(c);
        save += () => set(c.Checked);
    }

    void Write(Control p, string words, string now, Action<string> set)
    {
        p.Controls.Add(new Label { Text = words, AutoSize = true, Margin = new(3, 8, 3, 0) });
        var t = new TextBox { Text = now, Width = 480, AccessibleName = words };
        p.Controls.Add(t);
        save += () => set(t.Text.Trim());
    }

    void Slide(Control p, string words, double now, double low, double high, Action<double> set)
    {
        p.Controls.Add(new Label { Text = words, AutoSize = true, Margin = new(3, 8, 3, 0) });
        var t = new TrackBar { Minimum = 0, Maximum = 20, TickFrequency = 5, Width = 300, AccessibleName = words, Value = Math.Clamp((int)Math.Round((now - low) / (high - low) * 20), 0, 20) };
        bool moved = false;
        t.ValueChanged += (_, _) => moved = true;
        p.Controls.Add(t);
        save += () => { if (moved) set(Math.Round(low + (high - low) * t.Value / 20.0, 2)); };
    }
}
