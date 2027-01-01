using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;

namespace Larkhand;

/// <summary>The public Windows calls Larkhand uses.</summary>
static class Native
{
    [StructLayout(LayoutKind.Sequential)] public struct Rect { public int Left, Top, Right, Bottom; }
    [StructLayout(LayoutKind.Sequential)] public struct Pt { public int X, Y; }
    [StructLayout(LayoutKind.Sequential)] struct MouseInput { public int Dx, Dy, Data; public uint Flags, Time; public nint Extra; }
    [StructLayout(LayoutKind.Sequential)] struct KeyInput { public ushort Vk, Scan; public uint Flags, Time; public nint Extra; }
    [StructLayout(LayoutKind.Explicit)] struct Either { [FieldOffset(0)] public MouseInput Mouse; [FieldOffset(0)] public KeyInput Key; }
    [StructLayout(LayoutKind.Sequential)] struct Input { public uint Type; public Either Of; }

    public delegate bool EachWindow(nint window, nint data);
    public delegate void WindowEvent(nint hook, uint kind, nint window, int obj, int child, uint thread, uint time);

    [DllImport("user32.dll", SetLastError = true)] static extern uint SendInput(uint n, Input[] inputs, int size);
    [DllImport("user32.dll")] public static extern nint GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(nint w);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EachWindow each, nint data);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(nint w);
    [DllImport("user32.dll")] public static extern bool IsWindow(nint w);
    [DllImport("user32.dll")] public static extern bool IsIconic(nint w);
    [DllImport("user32.dll")] public static extern bool IsZoomed(nint w);
    [DllImport("user32.dll")] public static extern nint GetWindow(nint w, uint which);
    [DllImport("user32.dll")] static extern nint GetWindowLongPtrW(nint w, int index);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowTextW(nint w, StringBuilder s, int max);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassNameW(nint w, StringBuilder s, int max);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(nint w, out uint pid);
    [DllImport("user32.dll")] public static extern bool ShowWindowAsync(nint w, int how);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(nint w, out Rect r);
    [DllImport("user32.dll", SetLastError = true)] public static extern bool SetWindowPos(nint w, nint after, int x, int y, int cx, int cy, uint flags);
    [DllImport("user32.dll", SetLastError = true)] public static extern bool PostMessageW(nint w, uint msg, nint a, nint b);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern nint SendMessageTimeoutW(nint w, uint msg, nint a, string b, uint flags, uint ms, out nint result);
    [DllImport("user32.dll", SetLastError = true)] public static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] public static extern bool GetCursorPos(out Pt p);
    [DllImport("user32.dll")] public static extern short GetAsyncKeyState(int vk);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern short VkKeyScanW(char c);
    [DllImport("user32.dll", SetLastError = true)] public static extern bool LockWorkStation();
    [DllImport("user32.dll", SetLastError = true)] public static extern bool ExitWindowsEx(uint flags, uint reason);
    [DllImport("user32.dll", SetLastError = true)] public static extern bool RegisterHotKey(nint w, int id, uint mods, uint vk);
    [DllImport("user32.dll")] public static extern bool UnregisterHotKey(nint w, int id);
    [DllImport("user32.dll")] public static extern nint SetWinEventHook(uint from, uint to, nint module, WindowEvent act, uint pid, uint thread, uint flags);
    [DllImport("user32.dll")] public static extern bool UnhookWinEvent(nint hook);
    [DllImport("user32.dll")] static extern nint MonitorFromWindow(nint w, uint flags);
    [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(nint w, int what, out Rect r, int size);
    [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(nint w, int what, out int v, int size);
    [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)] static extern string SHGetKnownFolderPath([MarshalAs(UnmanagedType.LPStruct)] Guid id, uint flags, nint token);

    public static string Title(nint w) { var s = new StringBuilder(512); GetWindowTextW(w, s, 512); return s.ToString(); }
    public static string Class(nint w) { var s = new StringBuilder(256); GetClassNameW(w, s, 256); return s.ToString(); }
    public static int Process(nint w) { GetWindowThreadProcessId(w, out var pid); return (int)pid; }
    public static string Downloads => SHGetKnownFolderPath(new Guid("374DE290-123F-4565-9164-39C4925E467B"), 0, 0);

    /// <summary>A window a person would call a window: seen, named, not a helper, not on another desktop.</summary>
    public static bool IsReal(nint w) =>
        IsWindowVisible(w) && Title(w) != "" && ((long)GetWindowLongPtrW(w, -20) & 0x80) == 0 && GetWindow(w, 4) == 0
        && Class(w) is not ("Progman" or "WorkerW" or "Shell_TrayWnd") && !(DwmGetWindowAttribute(w, 14, out int cloaked, 4) == 0 && cloaked != 0);

    /// <summary>Real windows, front first.</summary>
    public static List<nint> Windows()
    {
        var all = new List<nint>();
        EnumWindows((w, _) => { if (IsReal(w)) all.Add(w); return true; }, 0);
        return all;
    }

    /// <summary>What you see of a window; Windows counts an unseen border around it.</summary>
    public static Rect Seen(nint w) => DwmGetWindowAttribute(w, 9, out Rect r, Marshal.SizeOf<Rect>()) == 0 || GetWindowRect(w, out r) ? r : default;

    public static void TellThemeChanged() => SendMessageTimeoutW(0xffff, 0x1A, 0, "ImmersiveColorSet", 2, 500, out _);

    static void Send(params Input[] all)
    {
        if (SendInput((uint)all.Length, all, Marshal.SizeOf<Input>()) != all.Length) throw new Problem("Windows didn't let me press that. The app in front may be running as administrator.");
    }
    static Input Mouse(uint flags, int data = 0) => new() { Of = new() { Mouse = new() { Flags = flags, Data = data } } };
    static Input Key(int vk, bool up) => new() { Type = 1, Of = new() { Key = new() { Vk = (ushort)vk, Flags = (up ? 2u : 0) | (vk is >= 0x21 and <= 0x28 or 0x2D or 0x2E or 0x5B or (>= 0xAD and <= 0xB3) ? 1u : 0) } } };

    public static void Button(string button, bool down) => Send(Mouse(button == "right" ? down ? 8u : 16u : down ? 2u : 4u));
    public static void Click(string button, int times = 1) { for (int i = 0; i < times; i++) { Button(button, true); Button(button, false); } }
    /// <summary>Wheel clicks. Above zero is up, or right for sideways.</summary>
    public static void Wheel(int clicks, bool sideways = false) { if (clicks != 0) Send(Mouse(sideways ? 0x1000u : 0x800u, clicks * 120)); }

    /// <summary>A tiny relative move of nothing, so Windows counts the placed pointer as real movement (hover, screen stays awake).</summary>
    public static void MovePointer(int x, int y) { SetCursorPos(x, y); SendInput(1, new[] { Mouse(1) }, Marshal.SizeOf<Input>()); }

    public static void Tap(int vk) => Send(Key(vk, false), Key(vk, true));

    static readonly Dictionary<string, int> Named = new()
    {
        ["enter"] = 0x0D, ["escape"] = 0x1B, ["space"] = 0x20, ["tab"] = 9, ["backspace"] = 8, ["delete"] = 0x2E, ["insert"] = 0x2D, ["home"] = 0x24, ["end"] = 0x23,
        ["pageup"] = 0x21, ["pagedown"] = 0x22, ["left"] = 0x25, ["up"] = 0x26, ["right"] = 0x27, ["down"] = 0x28, ["ctrl"] = 0x11, ["alt"] = 0x12, ["shift"] = 0x10, ["win"] = 0x5B,
    };

    public static List<int> Codes(string combo)
    {
        var codes = new List<int>();
        foreach (var part in combo.Split('+', StringSplitOptions.RemoveEmptyEntries))
        {
            if (Named.TryGetValue(part, out var vk)) codes.Add(vk);
            else if (part.Length > 1 && part[0] == 'f' && int.TryParse(part[1..], out var n) && n is >= 1 and <= 24) codes.Add(0x6F + n);
            else if (part.Length == 1 && VkKeyScanW(part[0]) is var code && code != -1)
            {
                if ((code >> 8 & 1) != 0 && !codes.Contains(0x10)) codes.Add(0x10);
                codes.Add(code & 0xff);
            }
            else throw new Problem($"This keyboard has no {part} key.");
        }
        return codes;
    }

    public static void Press(string combo)
    {
        var codes = Codes(combo);
        Send(codes.Select(c => Key(c, false)).Concat(codes.AsEnumerable().Reverse().Select(c => Key(c, true))).ToArray());
    }

    public static void Type(string text)
    {
        foreach (char c in text.Replace("\r", ""))
        {
            if (c is '\n' or '\t') { Tap(c == '\n' ? 0x0D : 9); continue; }
            Input One(uint up) => new() { Type = 1, Of = new() { Key = new() { Scan = c, Flags = 4 | up } } };
            Send(One(0), One(2));
        }
    }

    /// <summary>The person may still be holding the talk key; waits for their hands to leave Ctrl, Alt, Shift and Windows.</summary>
    public static void WaitForHands()
    {
        for (int i = 0; i < 100; i++)
        {
            if (new[] { 0x10, 0x11, 0x12, 0x5B, 0x5C }.All(vk => GetAsyncKeyState(vk) >= 0)) return;
            Thread.Sleep(20);
        }
        throw new Problem("A key is being held down, so I didn't press anything.");
    }

    // ---- Brightness of outside screens (DDC)
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct Panel { public nint Handle; [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 128)] public string Name; }
    [DllImport("dxva2.dll")] static extern bool GetNumberOfPhysicalMonitorsFromHMONITOR(nint m, out uint n);
    [DllImport("dxva2.dll")] static extern bool GetPhysicalMonitorsFromHMONITOR(nint m, uint n, [Out] Panel[] panels);
    [DllImport("dxva2.dll")] static extern bool DestroyPhysicalMonitors(uint n, Panel[] panels);
    [DllImport("dxva2.dll")] static extern bool GetMonitorBrightness(nint h, out uint min, out uint now, out uint max);
    [DllImport("dxva2.dll")] static extern bool SetMonitorBrightness(nint h, uint level);

    /// <summary>Reads, or sets when percent is given, the brightness of the screen this window is on. Null when it has no such control.</summary>
    public static int? PanelBrightness(nint window, int? percent)
    {
        var m = MonitorFromWindow(window, 2);
        if (!GetNumberOfPhysicalMonitorsFromHMONITOR(m, out var n) || n == 0) return null;
        var panels = new Panel[n];
        if (!GetPhysicalMonitorsFromHMONITOR(m, n, panels)) return null;
        try
        {
            if (!GetMonitorBrightness(panels[0].Handle, out var min, out var now, out var max) || max <= min) return null;
            if (percent is int p) return SetMonitorBrightness(panels[0].Handle, (uint)(min + (max - min) * p / 100.0)) ? p : null;
            return (int)Math.Round((now - min) * 100.0 / (max - min));
        }
        finally { DestroyPhysicalMonitors(n, panels); }
    }
}

/// <summary>The volume of the speakers in use now.</summary>
static class Sound
{
    [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] class DeviceList { }
    [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IDeviceList { void EnumAudioEndpoints(int flow, int mask, out nint all); void GetDefaultAudioEndpoint(int flow, int role, out IDevice device); }
    [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IDevice { void Activate([MarshalAs(UnmanagedType.LPStruct)] Guid id, int context, nint settings, [MarshalAs(UnmanagedType.IUnknown)] out object o); }
    [ComImport, Guid("5CDF2C82-841E-4546-9722-0CF74078229A"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IVolume
    {
        void RegisterControlChangeNotify(nint n);
        void UnregisterControlChangeNotify(nint n);
        void GetChannelCount(out uint n);
        void SetMasterVolumeLevel(float db, nint context);
        void SetMasterVolumeLevelScalar(float level, nint context);
        void GetMasterVolumeLevel(out float db);
        void GetMasterVolumeLevelScalar(out float level);
        void SetChannelVolumeLevel(uint channel, float db, nint context);
        void SetChannelVolumeLevelScalar(uint channel, float level, nint context);
        void GetChannelVolumeLevel(uint channel, out float db);
        void GetChannelVolumeLevelScalar(uint channel, out float level);
        void SetMute([MarshalAs(UnmanagedType.Bool)] bool mute, nint context);
        void GetMute([MarshalAs(UnmanagedType.Bool)] out bool mute);
    }

    static IVolume Speakers()
    {
        try
        {
            ((IDeviceList)new DeviceList()).GetDefaultAudioEndpoint(0, 1, out var device);
            device.Activate(typeof(IVolume).GUID, 23, 0, out var o);
            return (IVolume)o;
        }
        catch (COMException) { throw new Problem("I can't find any speakers."); }
    }

    public static int Level { get { Speakers().GetMasterVolumeLevelScalar(out var v); return (int)Math.Round(v * 100); } set => Speakers().SetMasterVolumeLevelScalar(value / 100f, 0); }
    public static bool Muted { get { Speakers().GetMute(out var m); return m; } set => Speakers().SetMute(value, 0); }
}

/// <summary>Moves files to the Recycle Bin, and stops instead when Windows would have to delete them for good.</summary>
static class Bin
{
    const uint RecycleIfPossible = 0x80;

    [ComImport, Guid("43826D1E-E718-42EE-BC55-A1E261C37BFE"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] interface IShellItem { }
    [ComImport, Guid("3AD05575-8857-4850-9277-11B85BDB8E09")] class FileOperation { }
    [ComImport, Guid("947AAB5F-0A5C-4C13-B4D6-4BF7836FC9F8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IFileOperation
    {
        uint Advise(ISink sink);
        void Unadvise(uint cookie);
        void SetOperationFlags(uint flags);
        void SetProgressMessage([MarshalAs(UnmanagedType.LPWStr)] string s);
        void SetProgressDialog(nint dialog);
        void SetProperties(nint properties);
        void SetOwnerWindow(nint w);
        void ApplyPropertiesToItem(IShellItem item);
        void ApplyPropertiesToItems(nint items);
        void RenameItem(IShellItem item, [MarshalAs(UnmanagedType.LPWStr)] string name, nint sink);
        void RenameItems(nint items, [MarshalAs(UnmanagedType.LPWStr)] string name);
        void MoveItem(IShellItem item, IShellItem to, [MarshalAs(UnmanagedType.LPWStr)] string name, nint sink);
        void MoveItems(nint items, IShellItem to);
        void CopyItem(IShellItem item, IShellItem to, [MarshalAs(UnmanagedType.LPWStr)] string name, nint sink);
        void CopyItems(nint items, IShellItem to);
        void DeleteItem(IShellItem item, nint sink);
        void DeleteItems(nint items);
        void NewItem(IShellItem to, uint attributes, [MarshalAs(UnmanagedType.LPWStr)] string name, [MarshalAs(UnmanagedType.LPWStr)] string template, nint sink);
        [PreserveSig] int PerformOperations();
        [return: MarshalAs(UnmanagedType.Bool)] bool GetAnyOperationsAborted();
    }
    [ComImport, Guid("04B0F1A7-9490-44BC-96E1-4296A31252E2"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface ISink
    {
        [PreserveSig] int StartOperations();
        [PreserveSig] int FinishOperations(int result);
        [PreserveSig] int PreRenameItem(uint flags, nint item, nint name);
        [PreserveSig] int PostRenameItem(uint flags, nint item, nint name, int result, nint made);
        [PreserveSig] int PreMoveItem(uint flags, nint item, nint to, nint name);
        [PreserveSig] int PostMoveItem(uint flags, nint item, nint to, nint name, int result, nint made);
        [PreserveSig] int PreCopyItem(uint flags, nint item, nint to, nint name);
        [PreserveSig] int PostCopyItem(uint flags, nint item, nint to, nint name, int result, nint made);
        [PreserveSig] int PreDeleteItem(uint flags, nint item);
        [PreserveSig] int PostDeleteItem(uint flags, nint item, int result, nint made);
        [PreserveSig] int PreNewItem(uint flags, nint to, nint name);
        [PreserveSig] int PostNewItem(uint flags, nint to, nint name, nint template, uint attributes, int result, nint made);
        [PreserveSig] int UpdateProgress(uint total, uint done);
        [PreserveSig] int ResetTimer();
        [PreserveSig] int PauseTimer();
        [PreserveSig] int ResumeTimer();
    }

    sealed class Sink : ISink
    {
        public int Moved;
        public bool Kept;
        public int PreDeleteItem(uint flags, nint item)
        {
            if ((flags & RecycleIfPossible) != 0) return 0;
            Kept = true;
            return unchecked((int)0x80004004);   // stop: this would delete for good
        }
        public int PostDeleteItem(uint flags, nint item, int result, nint made) { if (result >= 0 && made != 0) Moved++; return 0; }
        public int StartOperations() => 0;
        public int FinishOperations(int result) => 0;
        public int PreRenameItem(uint a, nint b, nint c) => 0;
        public int PostRenameItem(uint a, nint b, nint c, int d, nint e) => 0;
        public int PreMoveItem(uint a, nint b, nint c, nint d) => 0;
        public int PostMoveItem(uint a, nint b, nint c, nint d, int e, nint f) => 0;
        public int PreCopyItem(uint a, nint b, nint c, nint d) => 0;
        public int PostCopyItem(uint a, nint b, nint c, nint d, int e, nint f) => 0;
        public int PreNewItem(uint a, nint b, nint c) => 0;
        public int PostNewItem(uint a, nint b, nint c, nint d, uint e, int f, nint g) => 0;
        public int UpdateProgress(uint a, uint b) => 0;
        public int ResetTimer() => 0;
        public int PauseTimer() => 0;
        public int ResumeTimer() => 0;
    }

    [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
    static extern void SHCreateItemFromParsingName(string path, nint context, [MarshalAs(UnmanagedType.LPStruct)] Guid id, out IShellItem item);

    /// <summary>Call on a thread made for shell work.</summary>
    public static int Recycle(IEnumerable<string> paths)
    {
        var sink = new Sink();
        try
        {
            var job = (IFileOperation)new FileOperation();
            // recycle on delete, undo allowed, warn before a real delete, stop at the first problem, no second question
            job.SetOperationFlags(0x00080000 | 0x40 | 0x4000 | 0x00100000 | 0x10);
            job.Advise(sink);
            foreach (var p in paths)
            {
                SHCreateItemFromParsingName(p, 0, typeof(IShellItem).GUID, out var item);
                job.DeleteItem(item, 0);
            }
            job.PerformOperations();
        }
        catch (COMException e) when (sink.Moved == 0) { throw new Problem($"Windows couldn't move that to the Recycle Bin ({e.Message.Trim()})."); }
        if (sink.Kept) throw new Problem("Windows can't put that in the Recycle Bin and would delete it for good, so I stopped." + (sink.Moved > 0 ? $" {sink.Moved} moved before that." : ""));
        if (sink.Moved == 0) throw new Problem("Nothing was moved to the Recycle Bin.");
        return sink.Moved;
    }
}
