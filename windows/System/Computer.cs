using System.Diagnostics;
using System.Drawing.Imaging;
using System.Globalization;
using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Win32;

namespace Larkhand;

/// <summary>Does things on this computer. Called from Larkhand's worker, never from the window's own thread.</summary>
sealed class Computer : ISystem, IDisposable
{
    sealed record App(string Name, string Exe, int Pid, nint Window);

    static readonly Dictionary<string, string> Nicknames = Shared.Words.GetProperty("nicknames").GetProperty("windows").EnumerateObject().ToDictionary(p => p.Name, p => p.Value.GetString());
    readonly Controls controls = new();
    readonly Native.WindowEvent onFront;
    readonly nint hook;
    nint lastFront;
    nint minimised;
    readonly object gate = new();
    Dictionary<string, string> installed;
    DateTime installedAt;

    /// <summary>Make this on the window's thread: Windows tells it there when another window comes to the front.</summary>
    public Computer()
    {
        lastFront = Native.GetForegroundWindow() is var w && Theirs(w) ? w : 0;
        onFront = (_, _, now, _, _, _, _) => { if (Theirs(now) && Native.IsReal(now)) lastFront = now; };
        hook = Native.SetWinEventHook(3, 3, 0, onFront, 0, 0, 2);
        Task.Run(Installed);
    }

    public void Dispose() => Native.UnhookWinEvent(hook);

    static bool Theirs(nint w) => w != 0 && Native.Process(w) != Environment.ProcessId;

    /// <summary>The window you were using: the front one, or the one behind Larkhand's own.</summary>
    nint Target(bool need = true)
    {
        var w = Native.GetForegroundWindow();
        if (Theirs(w)) return w;
        if (Native.IsWindow(lastFront)) return lastFront;
        var next = Native.Windows().FirstOrDefault(x => Theirs(x) && !Native.IsIconic(x));
        return next != 0 || !need ? next : throw new Problem("No other window is open.");
    }

    nint Bring(nint w)
    {
        if (Native.IsIconic(w)) Native.ShowWindowAsync(w, 9);
        for (int i = 0; i < 20; i++)
        {
            if (Native.GetForegroundWindow() == w) return w;
            if (i % 5 == 0) Native.SetForegroundWindow(w);
            Thread.Sleep(50);
        }
        throw new Problem("Windows didn't let me bring that window to the front. Click it once, then try again.");
    }

    nint BringTarget() => Theirs(Native.GetForegroundWindow()) ? Native.GetForegroundWindow() : Bring(Target());

    public string Do(string verb, params string[] a)
    {
        try { return Act(verb, a) ?? ""; }
        catch (COMException e) { throw new Problem($"Windows couldn't do that ({e.Message.Trim()})."); }
        catch (Exception e) when (e is System.ComponentModel.Win32Exception or IOException or UnauthorizedAccessException or ExternalException) { throw new Problem($"Windows couldn't do that ({e.Message.Trim()})."); }
    }

    string Act(string verb, string[] a)
    {
        switch (verb)
        {
            case "focus": BringTarget(); return Focus();
            case "front": return Target(false) is var f && f != 0 && Describe(f) is { } front ? $"{front.Name}\t{Native.Title(f)}" : "\t";
            case "app.find": return FindApp(a[0]);
            case "app.open": OpenApp(a[0]); return null;
            case "app.list": return string.Join("\n", Running().Select(r => r.Name).Distinct());
            case "app.switch":
                if (RunningApp(a[0]) is not { } there) return null;
                Bring(there.Window);
                return there.Name;
            case "app.hide":
                if (RunningApp(a[0]) is not { } hide) return null;
                foreach (var w in Of(hide)) Native.ShowWindowAsync(w, 6);
                return hide.Name;
            case "app.hideOthers":
                var keep = Describe(Target());
                foreach (var w in Running().Where(r => r.Pid != Environment.ProcessId && r.Name != keep?.Name)) Native.ShowWindowAsync(w.Window, 6);
                return null;
            case "app.running": return RunningApp(a[0])?.Name;
            case "app.quit":
                foreach (var w in Of(RunningApp(a[0]) ?? throw new Problem($"\u201c{a[0]}\u201d isn't open."))) Native.PostMessageW(w, 0x10, 0, 0);
                return null;
            case "app.force": Force(RunningApp(a[0]) ?? throw new Problem($"\u201c{a[0]}\u201d isn't open.")); return null;
            case "win": Window(a[0], a.Length > 1 ? a[1] : null); return null;
            case "win.title":
                var all = Native.Windows().Where(Theirs).ToList();
                if (Helpers.Pick(a[0], 1, all.Select(Native.Title).ToList()) is not int at) return null;
                return Native.Title(Bring(all[at]));
            case "vol.get": return Sound.Muted ? "muted" : Sound.Level.ToString(CultureInfo.InvariantCulture);
            case "vol.set": Sound.Level = Whole(a[0]); if (Sound.Level > 0) Sound.Muted = false; return null;
            case "vol.mute": Sound.Muted = true; return null;
            case "vol.unmute": Sound.Muted = false; return null;
            case "bright.get": return Brightness(null).ToString(CultureInfo.InvariantCulture);
            case "bright.set": Brightness(Whole(a[0])); return null;
            case "media": Native.Tap(a[0] == "next" ? 0xB0 : a[0] == "previous" ? 0xB1 : 0xB3); return null;
            case "battery": return Battery();
            case "screenshot": return Screenshot();
            case "dark": Dark(a[0]); return null;
            case "power": Power(a[0]); return null;
            case "folder.find": return a[0] != "" ? Known(a[0]) : Search(a[1], true);
            case "folder.open": Start(Known(a[0]) ?? throw new Problem("I couldn't find that folder.")); return null;
            case "folder.create":
                var where = Known(a[0]) ?? throw new Problem("I couldn't find that folder.");
                var name = Helpers.FreeName(a[1], n => Path.Exists(Path.Combine(where, n)));
                Directory.CreateDirectory(Path.Combine(where, name));
                return name;
            case "files.selected": return Shell(SelectedFiles);
            case "files.trash": return Shell(() => Bin.Recycle(a)) is var n && n == 1 ? "1 item" : $"{n} items";
            case "file.latest":
                return new DirectoryInfo(Native.Downloads).EnumerateFiles().Where(x => (x.Attributes & (FileAttributes.Hidden | FileAttributes.System)) == 0 && x.Extension is not (".crdownload" or ".part" or ".tmp"))
                    .OrderByDescending(x => x.LastWriteTimeUtc).FirstOrDefault()?.FullName;
            case "file.find": return Search(a[0], false);
            case "path.open": Start(a[0]); return null;
            case "path.show": Process.Start("explorer.exe", $"/select,\"{a[0]}\""); return null;
            case "type": Type(a[0]); return null;
            case "keys":
                BringTarget();
                Native.WaitForHands();
                var parts = a[0].Split('+');
                if (Safety.KeyRule(parts[..^1], parts[^1], "", Focus().Split('\t')[0], "").Item1 == Safety.Answer.Refuse) throw new Problem(Safety.Password);
                Native.Press(a[0]);
                return null;
            case "find":
                var window = BringTarget();
                for (int i = 0; ; i++)
                {
                    if (controls.Find(window, a[0], Whole(a[1])) is string hit) return hit;
                    if (i == 3) return null;   // a page that is still loading gets a moment
                    Thread.Sleep(500);
                }
            case "menu.find": return controls.FindInMenu(BringTarget(), a[0], a[1]);
            case "press": controls.Press(Whole(a[0])); return null;
            case "pointer": Native.GetCursorPos(out var p); return Controls.At(p);
            case "click": Native.WaitForHands(); Native.Click(a[0] == "right" ? "right" : "left", a[0] == "double" ? 2 : 1); return null;
            case "scroll": Native.Wheel(a[0] == "up" ? Whole(a[1]) : -Whole(a[1])); return null;
            case "url":
                if (!Uri.TryCreate(a[0], UriKind.Absolute, out var url) || url.Scheme is not ("https" or "http")) throw new Problem("That isn't a web address.");
                Start(url.AbsoluteUri);
                return null;
            case "selection": BringTarget(); return Controls.Selection();
            case "page": return Controls.Text(Target(), true);
            case "window.text": return Controls.Text(Target(), false);
            case "controls": return Controls.Names(Target());
            case "clipboard": return Shell(() => Clipboard.ContainsText() ? Clipboard.GetText() : "");
            case "clipboard.clear": Shell(() => { Clipboard.Clear(); return 0; }); return null;
            default: throw new Problem("I can't do that here yet.");
        }
    }

    static int Whole(string s) => int.Parse(s, CultureInfo.InvariantCulture);
    static void Start(string what) => Process.Start(new ProcessStartInfo(what) { UseShellExecute = true });

    static string Focus()
    {
        try { return Controls.Focus(); }
        catch (Problem) { return "unknown\t"; }
    }

    static void Type(string text)
    {
        // Checked again here, right before typing: the box may have changed since the first look.
        var w = Native.GetForegroundWindow();
        if (!Theirs(w)) throw new Problem("Click where the words should go first.");
        Native.WaitForHands();
        foreach (var part in text.Chunk(40))
        {
            if (Native.GetForegroundWindow() != w) throw new Problem("Another window came to the front, so I stopped typing.");
            if (Focus().StartsWith("password")) throw new Problem(Safety.Password);
            Native.Type(new string(part));
            Thread.Sleep(15);
        }
    }

    /// <summary>Shell and clipboard calls want a thread of their own kind.</summary>
    static T Shell<T>(Func<T> work)
    {
        T result = default;
        System.Runtime.ExceptionServices.ExceptionDispatchInfo error = null;
        var t = new Thread(() => { try { result = work(); } catch (Exception e) { error = System.Runtime.ExceptionServices.ExceptionDispatchInfo.Capture(e); } }) { IsBackground = true };
        t.SetApartmentState(ApartmentState.STA);
        t.Start();
        t.Join();
        error?.Throw();
        return result;
    }

    // ---- Apps

    /// <summary>Every app in the Start menu: its name and how Windows starts it.</summary>
    Dictionary<string, string> Installed()
    {
        lock (gate)
        {
            if (installed == null) { installed = Look(); installedAt = DateTime.UtcNow; }
            else if (DateTime.UtcNow - installedAt > TimeSpan.FromMinutes(10))
            {
                installedAt = DateTime.UtcNow;
                Task.Run(() => { var fresh = Look(); lock (gate) if (fresh.Count > 0) installed = fresh; });
            }
            return installed;
        }
    }

    static Dictionary<string, string> Look()
    {
        try
        {
            return Shell(() =>
            {
                var found = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
                dynamic shell = Activator.CreateInstance(System.Type.GetTypeFromProgID("Shell.Application"));
                foreach (dynamic item in shell.NameSpace("shell:AppsFolder").Items()) found.TryAdd((string)item.Name, (string)item.Path);
                return found;
            });
        }
        catch (Exception e) when (e is COMException or Microsoft.CSharp.RuntimeBinder.RuntimeBinderException or ArgumentNullException) { return new(); }
    }

    public IEnumerable<string> AppNames => Installed().Keys.Concat(Nicknames.Keys);
    public bool Knows(string app) => FindApp(app) != null;

    string FindApp(string spoken) => Nicknames.ContainsKey(Wording.Simplify(spoken)) ? spoken : Wording.BestName(spoken, Installed().Keys);

    [DllImport("shlwapi.dll", CharSet = CharSet.Unicode)] static extern int AssocQueryStringW(int flags, int what, string kind, string verb, StringBuilder result, ref int size);
    static string Handler(string kind)
    {
        int size = 1024;
        var s = new StringBuilder(size);
        return AssocQueryStringW(0, 2, kind, "open", s, ref size) == 0 && File.Exists(s.ToString()) ? s.ToString() : null;
    }

    void OpenApp(string name)
    {
        if (Nicknames.TryGetValue(Wording.Simplify(name), out var how))
            Start(how switch { "@browser" => Handler("https") ?? throw new Problem("I can't tell which browser you use."), "@mail" => Handler("mailto") ?? "mailto:", _ => how });
        else if (Installed().TryGetValue(name, out var id)) Process.Start("explorer.exe", $"shell:AppsFolder\\{id}");
        else throw new Problem($"I couldn't find an app called \u201c{name}\u201d.");
    }

    static App Describe(nint w)
    {
        try
        {
            using var p = Process.GetProcessById(Native.Process(w));
            string exe = p.ProcessName.ToLowerInvariant(), name = null;
            if (exe == "applicationframehost") name = Native.Title(w).Split(" - ")[^1];
            else if (exe == "explorer") name = "File Explorer";
            else
            {
                try { name = p.MainModule?.FileVersionInfo.FileDescription?.Trim(); }
                catch (System.ComponentModel.Win32Exception) { }
                // keep a messaging app recognisable even when its description hides it
                if (string.IsNullOrEmpty(name) || (Helpers.IsMessaging(exe) && !Helpers.IsMessaging(name))) name = char.ToUpperInvariant(exe[0]) + exe[1..];
            }
            return new App(name, exe, p.Id, w);
        }
        catch (Exception e) when (e is ArgumentException or InvalidOperationException) { return null; }
    }

    static List<App> Running() => Native.Windows().Where(Theirs).Select(Describe).Where(r => r != null).ToList();
    static IEnumerable<nint> Of(App app) => Running().Where(r => r.Name == app.Name && r.Exe == app.Exe).Select(r => r.Window);

    App RunningApp(string spoken)
    {
        if (spoken == "") return Describe(Target());
        var all = Running();
        if (Nicknames.TryGetValue(Wording.Simplify(spoken), out var how))
        {
            var exe = Path.GetFileNameWithoutExtension(how switch { "@browser" => Handler("https"), "@mail" => Handler("mailto"), _ => how } ?? "").ToLowerInvariant();
            if (all.FirstOrDefault(r => r.Exe == exe) is { } hit) return hit;
        }
        var name = Wording.BestName(spoken, all.Select(r => r.Name).Distinct());
        return all.FirstOrDefault(r => r.Name == name);
    }

    static void Force(App app)
    {
        if (app.Exe is "explorer" or "applicationframehost") throw new Problem($"{app.Name} is part of Windows, so I can only ask it to close.");
        foreach (var pid in Running().Where(r => r.Exe == app.Exe && r.Name == app.Name).Select(r => r.Pid).Distinct())
            using (var p = Process.GetProcessById(pid)) p.Kill();
    }

    // ---- Windows

    void Window(string what, string kind)
    {
        if (what == "restore")
        {
            var back = Native.IsIconic(minimised) ? minimised : Native.Windows().FirstOrDefault(x => Theirs(x) && Native.IsIconic(x));
            if (back == 0) back = Target();
            Native.ShowWindowAsync(back, 9);
            Native.SetForegroundWindow(back);
            return;
        }
        if (what == "showAll") { Native.WaitForHands(); Native.Press("win+tab"); return; }
        var w = Target();
        switch (what)
        {
            case "minimize": minimised = w; Native.ShowWindowAsync(w, 6); break;
            case "maximize": Native.ShowWindowAsync(w, 3); break;
            case "close": Native.PostMessageW(w, 0x10, 0, 0); break;
            case "fullscreenOn":
            case "fullscreenOff":
                bool full = System.Windows.Forms.Screen.FromHandle(w).Bounds is var b && Native.Seen(w) is var s && s.Left <= b.Left && s.Top <= b.Top && s.Right >= b.Right && s.Bottom >= b.Bottom;
                if (full != (what == "fullscreenOn")) { Bring(w); Native.WaitForHands(); Native.Press("f11"); }
                break;
            case "place": Place(w, kind, System.Windows.Forms.Screen.FromHandle(w).WorkingArea); break;
            case "sideBySide":
                var area = System.Windows.Forms.Screen.FromHandle(w).WorkingArea;
                var other = Native.Windows().FirstOrDefault(x => x != w && Theirs(x) && !Native.IsIconic(x));
                if (other == 0) throw new Problem("Only one window is open.");
                Place(w, "left", area);
                Place(other, "right", area);
                break;
            case "nextDisplay":
                var screens = System.Windows.Forms.Screen.AllScreens;
                if (screens.Length < 2) throw new Problem("There is only one screen.");
                var from = System.Windows.Forms.Screen.FromHandle(w);
                var to = screens[(Array.FindIndex(screens, x => x.DeviceName == from.DeviceName) + 1) % screens.Length].WorkingArea;
                bool big = Native.IsZoomed(w);
                var r = Native.Seen(w);
                Move(w, new(to.X + Math.Max(0, (to.Width - (r.Right - r.Left)) / 2), to.Y + Math.Max(0, (to.Height - (r.Bottom - r.Top)) / 2), Math.Min(to.Width, r.Right - r.Left), Math.Min(to.Height, r.Bottom - r.Top)));
                if (big) Native.ShowWindowAsync(w, 3);
                break;
            case "next":
            case "previous":
                var mine = Describe(w);
                var same = Running().Where(x => x.Name == mine?.Name).Select(x => x.Window).OrderBy(x => x).ToList();
                if (same.Count < 2) throw new Problem("This app has only one window.");
                Bring(same[(same.IndexOf(w) + (what == "next" ? 1 : same.Count - 1)) % same.Count]);
                break;
            default: throw new Problem("I can't do that here yet.");
        }
    }

    static void Place(nint w, string kind, Rectangle area)
    {
        if (kind == "fill") { Native.ShowWindowAsync(w, 3); return; }
        if (Native.IsZoomed(w) || Native.IsIconic(w)) { Native.ShowWindowAsync(w, 9); Thread.Sleep(250); }
        var r = Native.Seen(w);
        Move(w, Helpers.Place(kind, new(area.X, area.Y, area.Width, area.Height), new(r.Left, r.Top, r.Right - r.Left, r.Bottom - r.Top)));
    }

    static void Move(nint w, Box to)
    {
        if (Native.IsZoomed(w)) { Native.ShowWindowAsync(w, 9); Thread.Sleep(250); }
        Native.GetWindowRect(w, out var outer);
        var seen = Native.Seen(w);
        int l = seen.Left - outer.Left, t = seen.Top - outer.Top, r = outer.Right - seen.Right, b = outer.Bottom - seen.Bottom;
        if (!Native.SetWindowPos(w, 0, to.X - l, to.Y - t, to.Width + l + r, to.Height + t + b, 0x4 | 0x10)) throw new Problem("That window can't be moved. It may be running as administrator.");
    }

    // ---- The system

    int Brightness(int? set)
    {
        try
        {
            return Shell(() =>
            {
                dynamic service = ((dynamic)Activator.CreateInstance(System.Type.GetTypeFromProgID("WbemScripting.SWbemLocator"))).ConnectServer(".", "root\\wmi");
                if (set is int p)
                {
                    foreach (dynamic m in service.ExecQuery("SELECT * FROM WmiMonitorBrightnessMethods WHERE Active = TRUE")) { m.WmiSetBrightness(1, p); return p; }
                }
                else foreach (dynamic m in service.ExecQuery("SELECT * FROM WmiMonitorBrightness WHERE Active = TRUE")) return (int)m.CurrentBrightness;
                throw new NotSupportedException();
            });
        }
        catch (Exception e) when (e is COMException or NotSupportedException or Microsoft.CSharp.RuntimeBinder.RuntimeBinderException)
        {
            return Native.PanelBrightness(Target(false), set) ?? throw new Problem("This screen doesn't let apps change its brightness.");
        }
    }

    static string Battery()
    {
        var p = SystemInformation.PowerStatus;
        if (p.BatteryChargeStatus.HasFlag(BatteryChargeStatus.NoSystemBattery) || p.BatteryLifePercent > 1) return "This computer has no battery.";
        var now = $"The battery is at {Math.Round(p.BatteryLifePercent * 100)} percent";
        if (p.PowerLineStatus == PowerLineStatus.Online) return now + (p.BatteryChargeStatus.HasFlag(BatteryChargeStatus.Charging) ? " and charging." : ", plugged in.");
        return now + (p.BatteryLifeRemaining > 0 ? $", with about {Helpers.SpokenTime(Math.Round(p.BatteryLifeRemaining / 60.0) * 60)} left." : ".");
    }

    static string Screenshot()
    {
        var folder = Path.Combine(Known("pictures"), "Screenshots");
        Directory.CreateDirectory(folder);
        var name = Helpers.FreeName($"Screenshot {DateTime.Now:yyyy-MM-dd HH.mm.ss}", n => File.Exists(Path.Combine(folder, n + ".png")));
        var r = SystemInformation.VirtualScreen;
        using var b = new Bitmap(r.Width, r.Height);
        using (var g = Graphics.FromImage(b)) g.CopyFromScreen(r.Location, Point.Empty, r.Size);
        b.Save(Path.Combine(folder, name + ".png"), ImageFormat.Png);
        return "Saved a picture of the screen in Pictures, Screenshots.";
    }

    static void Dark(string way)
    {
        using var key = Registry.CurrentUser.CreateSubKey(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize");
        bool dark = way == "on" || (way == "toggle" && key.GetValue("AppsUseLightTheme") is not 0);
        foreach (var n in new[] { "AppsUseLightTheme", "SystemUsesLightTheme" }) key.SetValue(n, dark ? 0 : 1, RegistryValueKind.DWord);
        Native.TellThemeChanged();
    }

    static void Power(string what)
    {
        bool ok = true;
        switch (what)
        {
            case "lock": ok = Native.LockWorkStation(); break;
            case "sleep": ok = Application.SetSuspendState(PowerState.Suspend, false, false); break;
            case "logout": ok = Native.ExitWindowsEx(0, 0x80000000); break;
            // without /f, so apps with unsaved work can still stop it
            case "restart" or "shutdown": Process.Start(new ProcessStartInfo(Path.Combine(Environment.SystemDirectory, "shutdown.exe"), $"{(what == "restart" ? "/r" : "/s")} /t 0") { CreateNoWindow = true }); break;
            default: throw new Problem("I can't do that here yet.");
        }
        if (!ok) throw new Problem("Windows didn't allow that.");
    }

    // ---- Files

    static string Known(string name) => name switch
    {
        "desktop" => Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory),
        "documents" => Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments),
        "downloads" => Native.Downloads,
        "pictures" => Environment.GetFolderPath(Environment.SpecialFolder.MyPictures),
        "music" => Environment.GetFolderPath(Environment.SpecialFolder.MyMusic),
        "videos" => Environment.GetFolderPath(Environment.SpecialFolder.MyVideos),
        "home" => Environment.GetFolderPath(Environment.SpecialFolder.UserProfile),
        _ => null,
    };

    /// <summary>Looks by name in your own folders, a few levels deep and for a few seconds at most. Newest wins a tie.</summary>
    static string Search(string spoken, bool folders)
    {
        var until = DateTime.UtcNow.AddSeconds(4);
        var found = new Dictionary<string, FileSystemInfo>(StringComparer.OrdinalIgnoreCase);
        var look = new EnumerationOptions { RecurseSubdirectories = true, MaxRecursionDepth = 5, IgnoreInaccessible = true, AttributesToSkip = FileAttributes.Hidden | FileAttributes.System | FileAttributes.ReparsePoint };
        foreach (var root in new[] { "desktop", "documents", "downloads", "pictures", "music", "videos" }.Select(Known).Where(Directory.Exists).Distinct())
            foreach (var f in folders ? new DirectoryInfo(root).EnumerateDirectories("*", look) : (IEnumerable<FileSystemInfo>)new DirectoryInfo(root).EnumerateFiles("*", look))
            {
                if (DateTime.UtcNow > until || found.Count > 20000) break;
                foreach (var n in folders ? new[] { f.Name } : new[] { Path.GetFileNameWithoutExtension(f.Name), f.Name })
                    if (!found.TryGetValue(n, out var old) || old.LastWriteTimeUtc < f.LastWriteTimeUtc) found[n] = f;
            }
        return Wording.BestName(spoken, found.Keys) is string best ? found[best].FullName : null;
    }

    string SelectedFiles()
    {
        var w = Target();
        dynamic shell = Activator.CreateInstance(System.Type.GetTypeFromProgID("Shell.Application"));
        var title = Native.Title(w);
        var here = new List<dynamic>();
        foreach (dynamic view in shell.Windows()) if (view != null && (nint)(long)view.HWND == w) here.Add(view);
        // one window can hold several tabs: only the one named in the title counts
        if (here.Count > 1) here = here.Where(v => title.StartsWith((string)v.LocationName, StringComparison.CurrentCulture)).ToList();
        if (here.Count == 0) throw new Problem("Select the files in a File Explorer window first. The desktop itself doesn't work yet.");
        if (here.Count > 1) throw new Problem("Two tabs of this window show folders with the same name, so I can't tell which files you mean.");
        var paths = new List<string>();
        foreach (dynamic item in here[0].Document.SelectedItems()) paths.Add((string)item.Path);
        return string.Join("\n", paths);
    }
}
