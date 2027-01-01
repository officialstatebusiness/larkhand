using System.Diagnostics;
using System.Text.Json;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;

namespace Larkhand;

/// <summary>The small camera window. The tracker page comes from Larkhand's own folder and can't reach the internet;
/// pictures from the camera stay in this window and are never kept.</summary>
sealed class HandsForm : Form
{
    public const string Origin = "https://larkhand.invalid";
    const string Policy = $"default-src 'none'; script-src {Origin} 'wasm-unsafe-eval'; worker-src {Origin}; connect-src {Origin}; style-src 'unsafe-inline'; media-src blob: mediastream:";
    static readonly string Root = Path.GetFullPath(Path.Combine(AppContext.BaseDirectory, "Web")) + Path.DirectorySeparatorChar;

    readonly WebView2 web = new() { Dock = DockStyle.Fill };
    readonly Label status = new() { Dock = DockStyle.Bottom, AutoEllipsis = true, TextAlign = ContentAlignment.MiddleLeft, Height = 24 };
    readonly System.Windows.Forms.Timer clock = new() { Interval = 15 };
    readonly Notches wheel = new();
    readonly Settings settings;
    readonly Action<string> act;
    readonly bool check;
    readonly Stopwatch time = Stopwatch.StartNew();
    public readonly HandCore Core;
    public Action<string> Message;   // the self-check listens here

    public HandsForm(Settings settings, Action<string> act, bool check = false)
    {
        (this.settings, this.act, this.check) = (settings, act, check);
        Native.GetCursorPos(out var p);
        var screen = Screen.FromPoint(new Point(p.X, p.Y));
        var b = screen.Bounds;
        Core = new HandCore(settings, Words(settings), new Box(b.X, b.Y, b.Width, b.Height), SystemInformation.DoubleClickTime / 1000.0);
        Text = "Larkhand hands";
        AutoScaleMode = AutoScaleMode.Dpi;
        AutoScaleDimensions = new SizeF(96, 96);
        FormBorderStyle = FormBorderStyle.FixedToolWindow;
        ClientSize = new Size(240, 204);
        StartPosition = FormStartPosition.Manual;
        TopMost = true;
        ShowInTaskbar = false;
        web.DefaultBackgroundColor = Color.Black;
        Controls.Add(web);
        Controls.Add(status);
        Load += (_, _) => Location = new Point(screen.WorkingArea.Right - Width - 12, screen.WorkingArea.Bottom - Height - 12);
        Shown += async (_, _) => await Begin();
        clock.Tick += (_, _) => { Do(Core.Step(Seconds, Mouse())); clock.Enabled = Core.Moving; };
        FormClosing += (_, _) => Finish();
    }

    protected override bool ShowWithoutActivation => true;
    protected override CreateParams CreateParams { get { var p = base.CreateParams; p.ExStyle |= 0x08000000; return p; } }   // never takes the keyboard

    /// <summary>The words each gesture stands for: the usual ones, with the person's own on top.</summary>
    public static Dictionary<string, string> Words(Settings s)
    {
        var all = Shared.Words.GetProperty("gestures").GetProperty("windows").EnumerateObject().ToDictionary(p => p.Name, p => p.Value.GetString());
        foreach (var (k, v) in s.Gestures) all[k] = v;
        return all;
    }

    double Seconds => time.Elapsed.TotalSeconds;
    static (double, double) Mouse() { Native.GetCursorPos(out var p); return (p.X, p.Y); }

    async Task Begin()
    {
        try
        {
            var data = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Larkhand", "web");
            // no host name can be looked up, and the page isn't slowed down when another window covers it
            var options = new CoreWebView2EnvironmentOptions("--host-resolver-rules=\"MAP * ~NOTFOUND\" --disable-background-timer-throttling --disable-renderer-backgrounding --disable-features=CalculateNativeWinOcclusion");
            await web.EnsureCoreWebView2Async(await CoreWebView2Environment.CreateAsync(null, data, options));
            if (IsDisposed) return;
            var core = web.CoreWebView2;
            core.Settings.AreDevToolsEnabled = core.Settings.AreDefaultContextMenusEnabled = core.Settings.IsStatusBarEnabled = core.Settings.AreBrowserAcceleratorKeysEnabled = false;
            core.AddWebResourceRequestedFilter("*", CoreWebView2WebResourceContext.All, CoreWebView2WebResourceRequestSourceKinds.All);
            core.WebResourceRequested += (_, e) => e.Response = Serve(core, e.Request.Uri);
            core.PermissionRequested += (_, e) =>
            {
                e.SavesInProfile = false;
                e.State = e.PermissionKind == CoreWebView2PermissionKind.Camera && e.Uri.StartsWith(Origin + "/", StringComparison.Ordinal) ? CoreWebView2PermissionState.Allow : CoreWebView2PermissionState.Deny;
            };
            core.NavigationStarting += (_, e) => e.Cancel = !e.Uri.StartsWith(Origin + "/", StringComparison.Ordinal);
            core.NewWindowRequested += (_, e) => e.Handled = true;
            core.ProcessFailed += (_, _) => act("stop Hand tracking stopped.");
            core.WebMessageReceived += (_, e) => Hear(e.WebMessageAsJson);
            core.NavigationCompleted += async (_, _) => await core.ExecuteScriptAsync(HandCore.StartScript(settings, check));
            await core.AddScriptToExecuteOnDocumentCreatedAsync("window.webkit = { messageHandlers: { kv: { postMessage: m => chrome.webview.postMessage(m) } } };");
            core.Navigate(Origin + "/tracker.html");
        }
        catch (WebView2RuntimeNotFoundException) { act("stop Hand control needs the web view part of Windows, which is missing here. The guide says how to add it."); }
        catch (Exception e) when (e is System.Runtime.InteropServices.COMException or InvalidOperationException or IOException or UnauthorizedAccessException) { act($"stop The camera window couldn't start ({e.Message.Trim()})."); }
    }

    static CoreWebView2WebResourceResponse Serve(CoreWebView2 core, string address)
    {
        var url = new Uri(address);
        var path = url.GetLeftPart(UriPartial.Authority) == Origin ? Path.GetFullPath(Path.Combine(Root, Uri.UnescapeDataString(url.AbsolutePath).TrimStart('/').Replace('/', Path.DirectorySeparatorChar))) : "";
        if (!path.StartsWith(Root, StringComparison.OrdinalIgnoreCase) || !File.Exists(path)) return core.Environment.CreateWebResourceResponse(null, 404, "Not found", "");
        var type = Path.GetExtension(path) switch { ".html" => "text/html; charset=utf-8", ".js" or ".mjs" => "text/javascript; charset=utf-8", ".wasm" => "application/wasm", _ => "application/octet-stream" };
        return core.Environment.CreateWebResourceResponse(new MemoryStream(File.ReadAllBytes(path)), 200, "OK", $"Content-Type: {type}\r\nContent-Security-Policy: {Policy}\r\nCache-Control: no-store");
    }

    void Hear(string json)
    {
        Message?.Invoke(json);
        using var m = JsonDocument.Parse(json);
        Do(Core.Take(m.RootElement, Seconds, Mouse()));
        if (status.Text != Core.Status) status.Text = Core.Status;
        if (Core.Moving) clock.Enabled = true;
    }

    void Do(List<string> actions)
    {
        foreach (var action in actions)
        {
            var a = action.Split(' ');
            try
            {
                switch (a[0])
                {
                    case "move": Native.MovePointer(int.Parse(a[1]), int.Parse(a[2])); break;
                    case "down" or "up": Native.Button("left", a[0] == "down"); break;
                    case "click": Native.Click(a[1]); break;   // Windows joins two quick clicks into a double click itself
                    case "scroll":
                        var (x, y) = wheel.Read(int.Parse(a[1]), int.Parse(a[2]));
                        Native.Wheel(y);
                        Native.Wheel(-x, true);
                        break;
                    default: act(action); break;
                }
            }
            catch (Problem p) { status.Text = p.Message; }
        }
    }

    void Finish()
    {
        clock.Stop();
        Do(Core.LetGo());
        web.Dispose();   // ends the page, which turns the camera off
    }
}
