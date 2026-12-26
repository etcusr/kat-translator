using System.IO;
using System.Text.Json;
using Kat.Core;

namespace Kat.Desktop;

internal sealed record QuickPreferences(
    string? Source = null, string? Target = null, double Width = 480,
    double Height = 350, bool AutoCopy = true, double? PositionX = null, double? PositionY = null,bool? AutomaticSpeech=null)
{
    private static string FilePath(bool index) => Path.Combine(VoxPackage.StorageRoot, index?"quick-index-preferences.json":"quick-preferences.json");

    public static QuickPreferences Load(bool index=false)
    {
        try {
            var path = FilePath(index);
            if (!File.Exists(path) || new FileInfo(path).Length > 4096) return new();
            return JsonSerializer.Deserialize<QuickPreferences>(File.ReadAllText(path)) ?? new();
        } catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or JsonException)
        { return new(); }
    }

    public void Save(bool index=false)
    {
        // Only languages, geometry and explicit clipboard option. Never text.
        string? temporary = null;
        try {
            Directory.CreateDirectory(VoxPackage.StorageRoot);
            temporary = FilePath(index) + "." + Guid.NewGuid().ToString("N") + ".part";
            File.WriteAllText(temporary, JsonSerializer.Serialize(this));
            File.Move(temporary, FilePath(index), overwrite: true);
        } catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
        { /* Preference persistence must not break translation. */ }
        finally {
            if (temporary is not null) {
                try { if (File.Exists(temporary)) File.Delete(temporary); }
                catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { }
            }
        }
    }

    public static double Clamp(double value, double minimum, double maximum) =>
        Math.Clamp(double.IsFinite(value) ? value : minimum, minimum, Math.Max(minimum, maximum));
}
