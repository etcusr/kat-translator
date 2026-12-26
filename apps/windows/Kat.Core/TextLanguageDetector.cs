using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;

namespace Kat.Core;

public static class TextLanguageDetector
{
    private const string Dll="KatLanguageRuntime";
    private const string Sha256="8f3472cfe8738a7b6099e8e999c3cbfae0dcd15696aac7d7738a8039db603e83";
    private static readonly Lazy<byte[]> model=new(()=>{
        var file=Path.Combine(AppContext.BaseDirectory,"lid.176.ftz");
        if(new FileInfo(file).Length!=938013)throw new InvalidDataException("Unexpected language detector model.");
        byte[] bytes=File.ReadAllBytes(file);
        if(!Convert.ToHexString(SHA256.HashData(bytes)).Equals(Sha256,StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("Language detector model integrity check failed.");
        return bytes;
    });
    [StructLayout(LayoutKind.Sequential)]
    private struct Prediction
    {
        [MarshalAs(UnmanagedType.ByValArray,SizeConst=24)] public byte[] Primary;
        [MarshalAs(UnmanagedType.ByValArray,SizeConst=24)] public byte[] Alternative;
        public float Confidence;
        public float AlternativeConfidence;
    }
    [DllImport(Dll,CallingConvention=CallingConvention.Cdecl,ExactSpelling=true)]
    private static extern int kat_language_detect_bytes([In] byte[] bytes,nuint length,[MarshalAs(UnmanagedType.LPUTF8Str)] string text,out Prediction prediction);
    public static bool Available=>File.Exists(Path.Combine(AppContext.BaseDirectory,Dll+".dll"))&&File.Exists(Path.Combine(AppContext.BaseDirectory,"lid.176.ftz"));
    public static readonly Language Automatic=new("auto","Auto","Detect text language");
    public static async Task<Language?> DetectAsync(string input,CancellationToken token,bool includeIndex=false)
    {
        if(!Available||input.Contains('\0'))return null;
        return await Task.Run(()=>{
            token.ThrowIfCancellationRequested();
            string sample=Regex.Replace(input[..Math.Min(4000,input.Length)],@"\s+"," ").Trim();
            if(sample.EnumerateRunes().Count(Rune.IsLetter)<2)return null;
            byte[] data=model.Value;
            if(kat_language_detect_bytes(data,(nuint)data.Length,sample,out var prediction)==0||
               !float.IsFinite(prediction.Confidence)||!float.IsFinite(prediction.AlternativeConfidence)||
               prediction.Confidence<0.6f||prediction.Confidence-prediction.AlternativeConfidence<0.15f)
                return null;
            string code=Encoding.UTF8.GetString(prediction.Primary).TrimEnd('\0');
            // No Apple NaturalLanguage secondary detector here: ambiguous input
            // must ask for manual source rather than lower-confidence guessing.
            token.ThrowIfCancellationRequested();
            if(code=="nb")code="no";
            return (includeIndex?IndexLanguages.All:VoxPackage.Languages).FirstOrDefault(l=>l.Code==code);
        },token);
    }
}
