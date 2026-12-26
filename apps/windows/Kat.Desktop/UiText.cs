using Kat.Core;
using System.Globalization;
using System.IO;
using System.Text.Json;
using System.Windows.Markup;

namespace Kat.Desktop;

internal static class UiText
{
    private static readonly string[] Available={"en","ru","es","tr"};
    private static string PreferencePath=>Path.Combine(VoxPackage.StorageRoot,"interface-locale.pref");
    internal static string Preference
    {
        get{
            try{if(File.Exists(PreferencePath)&&new FileInfo(PreferencePath).Length<=16){string value=File.ReadAllText(PreferencePath);if(value=="system"||Available.Contains(value))return value;}}
            catch(IOException){}catch(UnauthorizedAccessException){}
            return "system";
        }
    }
    private static string Resolve(string preference,string system)=>Available.Contains(preference)?preference:Available.Contains(system)?system:"en";
    internal static string Current{get;}=Resolve(Preference,CultureInfo.CurrentUICulture.TwoLetterISOLanguageName);
    private static readonly Dictionary<string,Dictionary<string,string>> Strings=Load();
    private static Dictionary<string,Dictionary<string,string>> Load()
    {
        using var stream=typeof(UiText).Assembly.GetManifestResourceStream("Kat.Windows.UiStrings.json")??throw new InvalidOperationException("Missing interface translations.");
        return JsonSerializer.Deserialize<Dictionary<string,Dictionary<string,string>>>(stream)??throw new InvalidDataException("Invalid interface translations.");
    }
    // Only application-owned static labels call this API. Never translate user
    // input, recognized text or model output using an interface dictionary.
    internal static string T(string english)=>Translate(english,Current);
    internal static string Translate(string english,string language)=>language=="en"?english:Strings.TryGetValue(english,out var localized)&&localized.TryGetValue(language,out var value)?value:english;
    internal static string SpeechDecision(AutoSpeechPolicy.Decision decision,bool automatic)=>
        automatic?string.Format(T(decision.Fallback?"Auto speech fallback: {0}":decision.Calibrated?"Auto speech (measured): {0}":"Auto speech: {0}"),RecognitionRoute.Label(decision.Backend)):RecognitionRoute.Label(decision.Backend);
    internal static string IndexReason(string reason)
    {
        if(Current=="en")return reason;
        // Core only produces these application-owned fixed messages and
        // benchmark strings. Preserve model/backend names and measurements.
        string text=T(reason);
        foreach(string part in new[]{
            "Index requires a verified compatible model and benchmark. "," More accurate translation remains selected.",
            "Run the local model benchmark in Settings (minimum 6 tok/s). ","Verified benchmark · ",
            "Download or import the verified Index9B model first.","At least 11.5 GiB usable RAM is required.","Index runtime not included.","Model storage unavailable."})
            text=text.Replace(part,T(part),StringComparison.Ordinal);
        return text;
    }
    internal static bool Save(string preference)
    {
        if(preference!="system"&&!Available.Contains(preference))return false;
        try{
            Directory.CreateDirectory(VoxPackage.StorageRoot);string partial=PreferencePath+"."+Guid.NewGuid().ToString("N")+".part";
            try{File.WriteAllText(partial,preference);File.Move(partial,PreferencePath,true);}
            finally{if(File.Exists(partial))File.Delete(partial);}
            return true;
        }catch(IOException){return false;}catch(UnauthorizedAccessException){return false;}
    }
}

[MarkupExtensionReturnType(typeof(string))]
public sealed class LExtension : MarkupExtension
{
    public LExtension(){}
    public LExtension(string text){Text=text;}
    public string Text{get;set;}="";
    public override object ProvideValue(IServiceProvider serviceProvider)=>UiText.T(Text);
}
