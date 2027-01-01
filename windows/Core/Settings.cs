using System.Text.Json;

namespace Larkhand;

/// <summary>Everything Larkhand remembers. Kept in one readable file on this computer; what you say is never written down.</summary>
public sealed class Settings
{
    public string Confirm { get; set; } = "standard";
    public string Search { get; set; } = "https://duckduckgo.com/?q=";
    public string Place { get; set; } = "";
    public bool Online { get; set; }
    public bool Fahrenheit { get; set; } = true;
    public bool Clock24 { get; set; }
    public bool Punctuation { get; set; } = true;
    public bool Speak { get; set; } = true;
    public bool AlwaysListening { get; set; }
    public bool RequireHey { get; set; }
    public double Sensitivity { get; set; } = 0.55;
    public bool Practice { get; set; }
    public bool Drag { get; set; }
    public bool RaiseToStart { get; set; }
    public bool HeadPointer { get; set; }
    public bool DwellClick { get; set; }
    public bool HoldClick { get; set; }
    public bool TiltScroll { get; set; }
    public bool MouthClick { get; set; }
    public bool EdgeScroll { get; set; }
    public double Reach { get; set; } = 0.6;
    public Dictionary<string, string> Gestures { get; set; } = new();
    public Dictionary<string, string> Shortcuts { get; set; } = new();

    public static readonly JsonSerializerOptions Json = new() { PropertyNamingPolicy = JsonNamingPolicy.CamelCase, PropertyNameCaseInsensitive = true, WriteIndented = true };

    public static Settings Load(string path)
    {
        try { return (File.Exists(path) ? JsonSerializer.Deserialize<Settings>(File.ReadAllText(path), Json) : null)?.Checked() ?? new(); }
        catch (Exception e) when (e is JsonException or IOException or UnauthorizedAccessException) { return new(); }
    }

    Settings Checked()
    {
        if (!Safety.Levels.Contains(Confirm)) Confirm = "standard";
        Search ??= "";
        Place ??= "";
        Gestures ??= new();
        Shortcuts ??= new();
        Sensitivity = Math.Clamp(Sensitivity, 0, 1);
        Reach = Math.Clamp(Reach, 0.3, 1);
        return this;
    }

    public void Save(string path)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path));
        File.WriteAllText(path + ".new", JsonSerializer.Serialize(this, Json));
        File.Move(path + ".new", path, true);
    }
}
