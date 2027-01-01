using System.Windows.Automation;
using System.Windows.Automation.Text;

namespace Larkhand;

/// <summary>Reads and presses what is on the screen through UI Automation, the same door screen readers use.
/// Every call runs on its own worker with a time limit, so an app that hangs can't hang Larkhand.</summary>
sealed class Controls
{
    static readonly ControlType[] Pressable =
    {
        ControlType.Button, ControlType.Hyperlink, ControlType.MenuItem, ControlType.TabItem, ControlType.CheckBox, ControlType.RadioButton, ControlType.ListItem,
        ControlType.TreeItem, ControlType.ComboBox, ControlType.Edit, ControlType.SplitButton, ControlType.DataItem, ControlType.HeaderItem,
    };
    static readonly HashSet<int> PressableIds = Pressable.Select(c => c.Id).ToHashSet();

    List<AutomationElement> found = new();

    public static T Within<T>(double seconds, Func<T> work)
    {
        var job = Task.Run(work);
        try { if (job.Wait(TimeSpan.FromSeconds(seconds))) return job.Result; }
        catch (AggregateException e) when (e.InnerException is Problem p) { throw new Problem(p.Message); }
        catch (AggregateException e) when (e.InnerException is ElementNotAvailableException or ElementNotEnabledException or InvalidOperationException
            or System.Runtime.InteropServices.COMException or ArgumentException or UnauthorizedAccessException or TimeoutException)
        { throw new Problem("That window changed or doesn't share its buttons."); }
        throw new Problem("That window isn't answering.");
    }

    static List<AutomationElement> All(AutomationElement root, Condition which)
    {
        var ask = new CacheRequest { TreeScope = TreeScope.Element, TreeFilter = Automation.ControlViewCondition };
        ask.Add(AutomationElement.NameProperty);
        ask.Add(AutomationElement.ControlTypeProperty);
        ask.Add(AutomationElement.BoundingRectangleProperty);
        using (ask.Activate()) return root.FindAll(TreeScope.Descendants, which).Cast<AutomationElement>().ToList();
    }

    static readonly Condition Seen = new AndCondition(new PropertyCondition(AutomationElement.IsOffscreenProperty, false), new PropertyCondition(AutomationElement.IsEnabledProperty, true),
        new NotCondition(new PropertyCondition(AutomationElement.NameProperty, "")));

    static List<AutomationElement> Named(nint window) =>
        All(AutomationElement.FromHandle(window), Seen).Where(e => !string.IsNullOrWhiteSpace(e.Cached.Name) && !e.Cached.BoundingRectangle.IsEmpty).ToList();

    static bool Presses(AutomationElement e) => PressableIds.Contains(e.Cached.ControlType.Id);

    string Keep(AutomationElement e) { found.Add(e); return $"{found.Count - 1}\t{e.Cached.Name.Trim()}"; }

    /// <summary>"reference, tab, label", or null. Real controls come first; plain words on the screen are the second choice.</summary>
    public string Find(nint window, string target, int nth) => Within(5, () =>
    {
        found = new();
        var all = Named(window);
        foreach (var group in new[] { all.Where(Presses).ToList(), all.Where(e => !Presses(e)).ToList() })
            if (Helpers.Pick(target, nth, group.Select(e => e.Cached.Name.Trim()).ToList()) is int i) return Keep(group[i]);
        return null;
    });

    public string FindInMenu(nint window, string item, string menu) => Within(8, () =>
    {
        found = new();
        List<AutomationElement> Items(AutomationElement root) => All(root, new AndCondition(Seen, new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.MenuItem)));
        var top = Items(AutomationElement.FromHandle(window));
        if (Helpers.Pick(menu, 1, top.Select(e => e.Cached.Name.Trim()).ToList()) is not int at) throw new Problem($"I couldn't find a menu called \u201c{menu}\u201d.");
        if (top[at].TryGetCurrentPattern(ExpandCollapsePattern.Pattern, out var p)) ((ExpandCollapsePattern)p).Expand();
        else Press(top[at]);
        for (int i = 0; i < 10; i++)
        {
            Thread.Sleep(150);
            // an open menu is often a window of its own
            var all = Items(AutomationElement.FromHandle(window));
            foreach (AutomationElement w in AutomationElement.RootElement.FindAll(TreeScope.Children, new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.Menu))) all.AddRange(Items(w));
            if (Helpers.Pick(item, 1, all.Select(e => e.Cached.Name.Trim()).ToList()) is int n) return Keep(all[n]);
        }
        Native.Press("escape");
        return null;
    });

    public void Press(int reference)
    {
        if (reference < 0 || reference >= found.Count) throw new Problem("That button is gone.");
        Press(found[reference]);
    }

    static void Press(AutomationElement e)
    {
        // A button that opens a dialog may not answer until the dialog closes, so this doesn't wait for it forever.
        var job = Task.Run(() =>
        {
            if (e.Current.ControlType == ControlType.Edit) { e.SetFocus(); return true; }
            if (e.TryGetCurrentPattern(InvokePattern.Pattern, out var p)) { ((InvokePattern)p).Invoke(); return true; }
            if (e.TryGetCurrentPattern(TogglePattern.Pattern, out p)) { ((TogglePattern)p).Toggle(); return true; }
            if (e.TryGetCurrentPattern(SelectionItemPattern.Pattern, out p)) { ((SelectionItemPattern)p).Select(); return true; }
            if (e.TryGetCurrentPattern(ExpandCollapsePattern.Pattern, out p)) { ((ExpandCollapsePattern)p).Expand(); return true; }
            return false;
        });
        try { if (!job.Wait(2000) || job.Result) return; }
        catch (AggregateException x) when (x.InnerException is ElementNotAvailableException) { throw new Problem("That button is gone."); }
        catch (AggregateException x) when (x.InnerException is ElementNotEnabledException) { throw new Problem("That button can't be pressed now."); }
        catch (AggregateException) { }   // it has the pattern but refuses it: click it instead
        var r = Within(2, () => e.Current.BoundingRectangle);
        if (r.IsEmpty) throw new Problem("That button is gone.");
        var spot = new System.Windows.Point(r.X + r.Width / 2, r.Y + r.Height / 2);
        // only click when that thing, or something inside it, is really on top there
        if (!Within(2, () => Same(AutomationElement.FromPoint(spot), e))) throw new Problem("Something is covering that button.");
        Native.MovePointer((int)spot.X, (int)spot.Y);
        Native.Click("left");
    }

    static bool Same(AutomationElement inner, AutomationElement wanted)
    {
        for (int i = 0; inner != null && i < 12; i++, inner = TreeWalker.ControlViewWalker.GetParent(inner)) if (inner == wanted) return true;
        return false;
    }

    public static string Focus() => Within(3, () =>
    {
        var e = AutomationElement.FocusedElement;
        if (e == null) return "unknown\t";
        var now = e.Current;
        var type = now.ControlType;
        string state = now.IsPassword ? "password" : type == ControlType.Edit ? "text"
            : type == ControlType.Document ? e.TryGetCurrentPattern(ValuePattern.Pattern, out var v) && ((ValuePattern)v).Current.IsReadOnly ? "other" : "text"
            : type == ControlType.Pane || type == ControlType.Window || type == ControlType.Custom || type == ControlType.Group ? "unknown" : "other";
        return $"{state}\t{(now.Name ?? "").Replace('\t', ' ')}";
    });

    public static string At(Native.Pt p) => Within(3, () =>
    {
        var e = AutomationElement.FromPoint(new System.Windows.Point(p.X, p.Y));
        for (int i = 0; e != null && i < 3; i++, e = TreeWalker.ControlViewWalker.GetParent(e))
            if (e.Current.ControlType is var t && t != ControlType.Window && t != ControlType.Pane && !string.IsNullOrWhiteSpace(e.Current.Name)) return e.Current.Name.Trim();
        return "";
    });

    public static string Names(nint window) => Within(5, () => string.Join("\n", Named(window).Where(Presses).Select(e => e.Cached.Name.Trim().ReplaceLineEndings(" ")).Where(n => n.Length < 60).Distinct()));

    public static string Selection() => Within(3, () =>
    {
        for (var e = AutomationElement.FocusedElement; e != null; e = TreeWalker.ControlViewWalker.GetParent(e))
        {
            if (e.Current.IsPassword) return "";
            if (!e.TryGetCurrentPattern(TextPattern.Pattern, out var p)) continue;
            return string.Join(" ", ((TextPattern)p).GetSelection().Select(r => r.GetText(4000)));
        }
        return "";
    });

    /// <summary>The words of a page (its document), or of a whole window.</summary>
    public static string Text(nint window, bool page) => Within(6, () =>
    {
        var root = AutomationElement.FromHandle(window);
        var doc = root.FindFirst(TreeScope.Descendants, new AndCondition(new PropertyCondition(AutomationElement.ControlTypeProperty, ControlType.Document), new PropertyCondition(AutomationElement.IsOffscreenProperty, false)));
        if (doc != null && doc.TryGetCurrentPattern(TextPattern.Pattern, out var p) && ((TextPattern)p).DocumentRange.GetText(6000).Trim() is { Length: > 0 } words) return Short(words);
        return page ? "" : Short(string.Join(" ", Named(window).Where(e => e.Cached.ControlType == ControlType.Text).Select(e => e.Cached.Name.Trim()).Distinct()));
    });

    static string Short(string s)
    {
        s = string.Join(" ", s.Split((char[])null, StringSplitOptions.RemoveEmptyEntries));
        return s.Length > 2000 ? s[..2000] + "\u2026" : s;
    }
}
