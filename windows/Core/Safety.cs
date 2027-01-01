namespace Larkhand;

/// <summary>What must be asked first, and what is never done. No setting reaches the rules marked ALWAYS.</summary>
public static class Safety
{
    public enum Answer { Ok, Ask, Refuse }
    public static readonly string[] Levels = { "standard", "careful", "everything" };
    public const string Password = "I never type into password boxes.";

    /// <summary>Risky things (2) are ALWAYS asked about; the level only adds more questions.</summary>
    public static bool LevelAsks(string level, int risk) => risk >= 2 || (risk == 1 && level is "careful" or "everything") || level == "everything";

    static readonly string[] Terminals = Shared.List("terminalApps"), Yes = Shared.List("yes"), No = Shared.List("no");

    public static bool IsTerminal(string app) => Helpers.AppWords(app).Overlaps(Terminals);

    /// <summary>This key would put something into a box.</summary>
    static bool Writes(ICollection<string> mods, string key) =>
        (mods.All(m => m == "shift") && (key.Length == 1 || key == "space")) || (key == "v" && mods.Contains("ctrl")) || (key == "insert" && mods.Contains("shift"));

    /// <summary>ALWAYS. focus is password, text, other or unknown.</summary>
    public static (Answer, string) KeyRule(ICollection<string> mods, string key, string app, string focus, string label)
    {
        if (focus == "password" && Writes(mods, key)) return (Answer.Refuse, Password);
        if (focus == "unknown" && Writes(mods, key))
            return (Answer.Ask, "I can't tell what kind of box this is. If it isn't for a password, shall I do that here?");
        if (key == "delete" && mods.Contains("shift")) return (Answer.Refuse, "That can delete for good, so I don't press it.");
        if (key is "delete" or "backspace" && focus != "text") return (Answer.Ask, $"Press {key}? It may delete something.");
        if (key == "d" && mods.Contains("ctrl") && focus != "text") return (Answer.Ask, "Press ctrl D? It may delete something.");
        if (key == "f4" && mods.Contains("alt")) return (Answer.Ask, "Press alt F4? It closes what is in front.");
        if (key == "enter" && Helpers.IsMessaging(app)) return (Answer.Ask, "Press Return? It may send your message.");
        if (key is "enter" or "space" && focus != "text" && Helpers.RiskyLabel(label)) return (Answer.Ask, $"Press \u201c{label}\u201d?");
        return (Answer.Ok, "");
    }

    /// <summary>ALWAYS. What to do before typing this text.</summary>
    public static (Answer, string) TypeRule(string text, string app, string focus)
    {
        if (focus == "password") return (Answer.Refuse, Password);
        if (text.Contains('\n') && Helpers.IsMessaging(app)) return (Answer.Ask, "This has a new line in it, which may send your message. Type it?");
        if (text.Contains('\n') && IsTerminal(app)) return (Answer.Ask, "This has a new line in it, which runs it as a command. Type it?");
        return focus == "unknown" ? (Answer.Ask, "I can't tell what kind of box this is. If it isn't for a password, shall I type here?") : (Answer.Ok, "");
    }

    /// <summary>True, false, or null when it was neither.</summary>
    public static bool? YesOrNo(string heard)
    {
        var s = Wording.Simplify(heard);
        return Yes.Contains(s) ? true : No.Contains(s) ? false : null;
    }
}
