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
    private static readonly Regex Token=new(@"\S+");

    // FastText consumes one line. Apply the limit after skipping leading
    // timestamps, whitespace and standalone links. Never edit the original.
    internal static string Sample(string input,CancellationToken cancel)
    {
        const int limit=4000;
        var sample=new StringBuilder(Math.Min(input.Length,limit));
        foreach(var part in Token.EnumerateMatches(input))
        {
            cancel.ThrowIfCancellationRequested();
            var word=input.AsSpan(part.Index,part.Length);
            var link=word.TrimStart("<([«“\"");
            if(link.StartsWith("https://",StringComparison.OrdinalIgnoreCase)||
               link.StartsWith("http://",StringComparison.OrdinalIgnoreCase)||
               link.StartsWith("www.",StringComparison.OrdinalIgnoreCase)){
                // Links can touch the following word in CJK and chat text.
                int end=link.IndexOfAny(">)]»”。，！？、；");
                if(end<0||end==link.Length-1)continue;
                word=link[(end+1)..];
            }
            if(sample.Length==0){
                bool letter=false;
                foreach(var rune in word.EnumerateRunes())
                    if(Rune.IsLetter(rune)){letter=true;break;}
                if(!letter)continue;
            }
            int space=sample.Length==0?0:1;
            int take=Math.Min(word.Length,limit-sample.Length-space);
            if(take>0&&char.IsHighSurrogate(word[take-1]))take--;
            if(take<=0)break;
            if(space!=0)sample.Append(' ');
            sample.Append(word[..take]);
            if(take<word.Length||sample.Length==limit)break;
        }
        return sample.ToString();
    }

    public static Task<Language?> DetectAsync(string input,CancellationToken token,bool includeIndex=false)=>
        PredictAsync(input,token,includeIndex,false);
    internal static Task<Language?> DetectImageAsync(string input,CancellationToken token,bool includeIndex)=>
        PredictAsync(input,token,includeIndex,true);
    private static async Task<Language?> PredictAsync(string input,CancellationToken token,bool includeIndex,bool image)
    {
        token.ThrowIfCancellationRequested();
        if(!Available||input.Contains('\0'))return null;
        return await Task.Run(()=>{
            token.ThrowIfCancellationRequested();
            string sample=Sample(input,token);
            if(image)sample=ImageLanguage.DetectorSample(sample);
            if(sample.EnumerateRunes().Where(Rune.IsLetter).Take(2).Count()<2)return null;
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
