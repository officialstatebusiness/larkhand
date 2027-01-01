using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;

namespace Larkhand;

static class Program
{
    [DllImport("kernel32.dll")] static extern bool AttachConsole(int pid);

    public static readonly Icon Icon = new(typeof(Program).Assembly.GetManifestResourceStream("app.ico"));

    [STAThread]
    static int Main(string[] args)
    {
        if (args.Length >= 1 && args[0] is "--plan" or "--help" or "--version") return Print(args);
        ApplicationConfiguration.Initialize();
        if (args.Length == 2 && args[0] == "--check") return Check.Run(args[1]);

        using var one = new Mutex(true, @"Local\Larkhand", out bool first);
        using var show = new EventWaitHandle(false, EventResetMode.AutoReset, @"Local\Larkhand.show");
        if (!first) { show.Set(); return 0; }
        using var form = new MainForm();
        var wait = ThreadPool.RegisterWaitForSingleObject(show, (_, _) => form.FrontFromElsewhere(), null, -1, false);
        Application.Run(form);
        wait.Unregister(null);
        return 0;
    }

    /// <summary>Words for the command line. A window program has no console of its own, so it borrows the one it was started from.</summary>
    static int Print(string[] args)
    {
        if (!Console.IsOutputRedirected) AttachConsole(-1);
        using var o = new StreamWriter(Console.OpenStandardOutput(), new UTF8Encoding(false));
        if (args[0] == "--version") o.WriteLine("Larkhand " + Application.ProductVersion);
        else if (args[0] == "--plan" && args.Length > 1)
        {
            var plan = new Interpreter(system: "windows").Understand(string.Join(" ", args[1..]));
            o.WriteLine(plan.Describe("windows"));
            return plan.Heard == null ? 0 : 1;
        }
        else o.WriteLine("Larkhand\n  --plan \"sentence\"   print what a sentence would do, and do nothing\n  --check FILE        try the parts that need Windows and write the results to FILE\n  --version");
        return 0;
    }
}

/// <summary>Tries what only a real Windows computer can show. It works on a small window of its own and one file it makes itself.</summary>
static class Check
{
    public static int Run(string file)
    {
        var results = new List<object>();
        bool good = true;
        void Try(string name, Func<string> work)
        {
            string said;
            bool ok = true;
            try { said = work() ?? "ok"; }
            catch (Exception e) { (ok, said) = (false, e.GetType().Name + ": " + e.Message); }
            good &= ok;
            results.Add(new { name, ok, said });
        }
        void Must(bool yes, string why) { if (!yes) throw new InvalidOperationException(why); }
        T Off<T>(Func<T> work)   // the window has to keep answering while a worker reads and presses it
        {
            var job = Task.Run(work);
            while (!job.IsCompleted) { Application.DoEvents(); Thread.Sleep(5); }
            return job.GetAwaiter().GetResult();
        }

        using var form = new Form { Text = "Larkhand check", ClientSize = new Size(420, 200), TopMost = true };
        int pressed = 0;
        var button = new Button { Text = "Count up", Location = new(10, 10), AutoSize = true };
        button.Click += (_, _) => pressed++;
        var text = new TextBox { Location = new(10, 60), Width = 380, AccessibleName = "Words" };
        var secret = new TextBox { Location = new(10, 100), Width = 380, AccessibleName = "Secret", UseSystemPasswordChar = true };
        form.Controls.AddRange(new Control[] { button, text, secret });
        form.Show();
        form.Activate();
        Application.DoEvents();
        var window = form.Handle;

        Try("plan", () => { var p = new Interpreter(system: "windows").Understand("open calculator then mute").Line; Must(p == "app.open(app=calculator) \u2192 vol.mute", p); return p; });
        Try("press a button by name", () =>
        {
            var controls = new Controls();
            var hit = Off(() => controls.Find(window, "count up", 1));
            Must(hit != null, "not found");
            Off(() => { controls.Press(int.Parse(hit.Split('\t')[0])); return 0; });
            Application.DoEvents();
            Must(pressed == 1, $"pressed {pressed} times");
            return null;
        });
        Try("a password box is seen as one", () => { secret.Focus(); Application.DoEvents(); var f = Off(Controls.Focus); Must(f.StartsWith("password"), f); return null; });
        Try("a text box is seen as one", () => { text.Focus(); Application.DoEvents(); var f = Off(Controls.Focus); Must(f == "text\tWords", f); return null; });
        Try("type", () =>
        {
            Must(Native.GetForegroundWindow() == window, "the check window is not in front");
            Off(() => { Native.Type("Caf\u00e9 \u2013 100%"); return 0; });
            for (int i = 0; i < 50 && text.Text.Length < 11; i++) { Application.DoEvents(); Thread.Sleep(20); }
            Must(text.Text == "Caf\u00e9 \u2013 100%", text.Text);
            return null;
        });
        Try("keys", () => { Off(() => { Native.Press("ctrl+a"); Native.Press("x"); return 0; }); for (int i = 0; i < 25; i++) { Application.DoEvents(); Thread.Sleep(20); } Must(text.Text == "x", text.Text); return null; });
        Try("a file goes to the Recycle Bin", () =>
        {
            var path = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), $"larkhand-check-{Environment.ProcessId}.txt");
            File.WriteAllText(path, "made by Larkhand's check");
            int moved = 0;
            Exception wrong = null;
            var t = new Thread(() => { try { moved = Bin.Recycle(new[] { path }); } catch (Exception e) { wrong = e; } });
            t.SetApartmentState(ApartmentState.STA);
            t.Start();
            t.Join();
            if (wrong != null) throw new InvalidOperationException(wrong.Message);
            Must(moved == 1 && !File.Exists(path), "still there");
            return null;
        });
        Try("apps", () =>
        {
            using var c = new Computer();
            var n = c.AppNames.Count();
            Must(n > 20, $"only {n}");
            Must(c.Do("app.find", "calculator") != "", "no calculator");
            return $"{n} names";
        });
        Try("speech", () =>
        {
            using var ear = new Ear(new Interpreter(system: "windows"), () => new[] { "Calculator", "Paint" });
            try { return ear.Check("larkhand open calculator") is string wrong ? throw new InvalidOperationException(wrong) : null; }
            catch (Problem p) { return "skipped: " + p.Message; }   // this copy of Windows has no recogniser
        });
        Try("camera window", () =>
        {
            string last = "nothing yet", done = null;
            using var h = new HandsForm(new Settings(), a => last = a, true);
            h.Message = m => { last = m; if (m.Contains("\"checked\"")) done = m; };
            h.Show();
            for (var until = DateTime.UtcNow.AddSeconds(90); done == null && DateTime.UtcNow < until && !last.StartsWith("stop"); Thread.Sleep(10)) Application.DoEvents();
            h.Close();
            Must(done != null, last);
            return done;
        });
        File.WriteAllText(file, JsonSerializer.Serialize(new { good, results }, new JsonSerializerOptions { WriteIndented = true }));
        return good ? 0 : 1;
    }
}
