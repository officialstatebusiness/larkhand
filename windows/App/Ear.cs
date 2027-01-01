using System.Globalization;
using System.Runtime.InteropServices;

namespace Larkhand;

[ComVisible(true), Guid("7B8FCB42-0E9D-4F00-A048-7B04D6179D3D"), InterfaceType(ComInterfaceType.InterfaceIsIDispatch)]
public interface IEarEvents
{
    [DispId(7)] void Recognition(int stream, object position, int type, [MarshalAs(UnmanagedType.IDispatch)] object result);
    [DispId(8)] void Hypothesis(int stream, object position, [MarshalAs(UnmanagedType.IDispatch)] object result);
}

[ComVisible(true), ClassInterface(ClassInterfaceType.None)]
public sealed class EarSink : IEarEvents
{
    readonly Action<dynamic> final, partial;
    public EarSink(Action<dynamic> final, Action<dynamic> partial) => (this.final, this.partial) = (final, partial);
    public void Recognition(int stream, object position, int type, object result) => final(result);
    public void Hypothesis(int stream, object position, object result) => partial(result);
}

/// <summary>Listens with the speech recogniser that is built into Windows and works without the internet.
/// The microphone is only open while something wants it. Use from the window's thread.</summary>
sealed class Ear : IDisposable
{
    /// <summary>Named: only what follows the name counts. Open: everything counts. Answer: only yes or no.</summary>
    public enum Mode { Off, Named, Open, Answer }

    readonly Interpreter interpreter;
    readonly Func<IEnumerable<string>> apps;
    readonly string file = Path.Combine(Path.GetTempPath(), $"larkhand-{Environment.ProcessId}.grxml");
    dynamic recognizer, context, grammar;
    AxHost.ConnectionPointCookie events;
    public Mode Now { get; private set; }

    public event Action<List<string>> Heard;
    public event Action<string> Partial;

    public Ear(Interpreter interpreter, Func<IEnumerable<string>> apps) => (this.interpreter, this.apps) = (interpreter, apps);

    static dynamic Make(string name) =>
        Activator.CreateInstance(Type.GetTypeFromProgID(name) ?? throw new Problem("Speech is missing from this copy of Windows. Typed commands and hands still work."));

    void Open(bool microphone)
    {
        if (recognizer != null) return;
        dynamic made = Make("SAPI.SpInprocRecognizer"), pick = null;
        foreach (var language in new[] { "409", "809", "" })
        {
            dynamic all = made.GetRecognizers(language == "" ? "" : "Language=" + language);
            for (int i = 0; i < (int)all.Count && pick == null; i++)
                if (Language(all.Item(i)).TwoLetterISOLanguageName == "en") pick = all.Item(i);
            if (pick != null) break;
        }
        if (pick == null) throw new Problem("Windows has no English speech recognition yet. In Windows Settings, open Time & language, Language, and add Speech to an English language.");
        made.Recognizer = pick;
        if (microphone) made.AudioInputStream = Make("SAPI.SpMMAudioIn");
        dynamic ctx = made.CreateRecoContext();
        ctx.CmdMaxAlternates = 5;
        dynamic g = ctx.CreateGrammar(1);
        File.WriteAllText(file, Larkhand.Heard.Grammar(interpreter, apps(), Language(pick).Name));
        g.CmdLoadFromFile(file, 1);
        events = new AxHost.ConnectionPointCookie((object)ctx, new EarSink(Final, Half), typeof(IEarEvents));
        (recognizer, context, grammar) = (made, ctx, g);
    }

    static CultureInfo Language(dynamic token) =>
        CultureInfo.GetCultureInfo(int.Parse(((string)token.GetAttribute("Language")).Split(';')[0], NumberStyles.HexNumber, CultureInfo.InvariantCulture));

    /// <summary>Opens or closes the microphone and chooses what counts.</summary>
    public void Want(Mode mode)
    {
        if (mode == Now) return;
        if (mode == Mode.Off && recognizer == null) { Now = mode; return; }
        try
        {
            Open(true);
            Rules(mode);
            recognizer.State = mode == Mode.Off ? 0 : 1;
            Now = mode;
        }
        catch (Exception e) when (e is COMException or Microsoft.CSharp.RuntimeBinder.RuntimeBinderException or FileNotFoundException or ArgumentException or UnauthorizedAccessException)
        {
            Close();
            throw new Problem("I can't hear: check that a microphone is connected, and that Windows Settings, Privacy, Microphone lets desktop apps use it.");
        }
    }

    void Rules(Mode mode)
    {
        bool talk = mode == Mode.Open;
        grammar.CmdSetRuleState("named", mode == Mode.Named ? 1 : 0);
        grammar.CmdSetRuleState("plain", talk ? 1 : 0);
        grammar.CmdSetRuleState("answer", mode == Mode.Answer ? 1 : 0);
        if (talk) grammar.DictationLoad("", 0);
        grammar.DictationSetState(talk ? 1 : 0);
    }

    static string Words(dynamic info) => (string)info.GetText(0, -1, true) ?? "";

    void Final(dynamic result)
    {
        var guesses = new List<string>();
        try
        {
            // With the name, a doubtful match is noise in the room, not a command.
            if (Now == Mode.Off || (Now != Mode.Open && (int)result.PhraseInfo.Rule.Confidence < 0)) return;
            guesses.Add(Words(result.PhraseInfo));
            dynamic more = result.Alternates(5, 0, -1);
            if (more != null) foreach (dynamic a in more) guesses.Add(Words(a.PhraseInfo));
        }
        catch (Exception e) when (e is COMException or Microsoft.CSharp.RuntimeBinder.RuntimeBinderException) { }   // some results have no second guesses
        if (guesses.Count > 0) Heard?.Invoke(guesses.Distinct().ToList());
    }

    void Half(dynamic result)
    {
        if (Now != Mode.Open) return;
        try { Partial?.Invoke(Words(result.PhraseInfo)); }
        catch (Exception e) when (e is COMException or Microsoft.CSharp.RuntimeBinder.RuntimeBinderException) { }
    }

    /// <summary>Forget the loaded phrases, so new app names or settings are used next time.</summary>
    public void Reload()
    {
        var was = Now;
        Close();
        if (was != Mode.Off) Want(was);
    }

    void Close()
    {
        try { events?.Disconnect(); if (recognizer != null) recognizer.State = 0; }
        catch (Exception e) when (e is COMException or Microsoft.CSharp.RuntimeBinder.RuntimeBinderException) { }
        foreach (object o in new object[] { grammar, context, recognizer }) if (o != null) Marshal.FinalReleaseComObject(o);
        (recognizer, context, grammar, events, Now) = (null, null, null, null, Mode.Off);
        try { File.Delete(file); } catch (IOException) { }
    }

    /// <summary>For the self-check: loads every phrase and recognises written words, without a microphone. Null when it works.</summary>
    public string Check(string sentence)
    {
        Open(false);
        try
        {
            string got = null;
            Heard += g => got = g[0];
            Now = Mode.Named;
            Rules(Mode.Named);
            recognizer.EmulateRecognition(sentence);
            for (int i = 0; i < 50 && got == null; i++) { Application.DoEvents(); Thread.Sleep(20); }
            return Wording.Simplify(got ?? "") == Wording.Simplify(sentence) ? null : $"heard \u201c{got}\u201d";
        }
        finally { Close(); }
    }

    public void Dispose() => Close();
}

/// <summary>Speaks with the voice that is built into Windows.</summary>
sealed class Voice
{
    dynamic voice;
    bool missing;

    public bool Speaking
    {
        get
        {
            try { return voice != null && (int)voice.Status.RunningState == 2; }
            catch (COMException) { return false; }
        }
    }

    public void Say(string words) => Speak(words, 1 | 2 | 16);
    public void Hush() { if (Speaking) Speak("", 1 | 2); }

    void Speak(string words, int how)
    {
        if (missing) return;
        try
        {
            voice ??= Activator.CreateInstance(Type.GetTypeFromProgID("SAPI.SpVoice"));
            voice.Speak(words, how);
        }
        catch (Exception e) when (e is COMException or ArgumentNullException or Microsoft.CSharp.RuntimeBinder.RuntimeBinderException) { missing = true; }   // no voice or no speakers: the words are on the screen
    }
}
