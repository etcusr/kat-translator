using System.Text;

namespace Kat.Core;

/// Route only locally recognized image text. Never change the OCR data used
/// for preview, history and translation when preparing a detector sample.
public static class ImageLanguage
{
    internal static string DetectorSample(string text)
    {
        int upper=0,letters=0;
        foreach(var c in text.EnumerateRunes()){
            if(Rune.IsLetter(c))letters++;
            if(Rune.IsUpper(c))upper++;
        }
        return upper>=6&&3*upper>=2*letters?text.ToLowerInvariant():text;
    }

    public static Task<Language?> DetectAsync(OcrDocument document,CancellationToken cancel,bool includeIndex)=>
        TextLanguageDetector.DetectImageAsync(document.Text,cancel,includeIndex);

    // Probe each installed script at most once. A more suitable installed
    // recognizer gets a chance to confirm its own language before translation.
    internal static IReadOnlyList<string> Candidates(string? previous,string target,Func<OcrModel,bool> installed)
    {
        var seen=new HashSet<OcrModel>();
        var candidates=new List<string>();
        foreach(var code in new[]{previous,target,"es","en","ru","zh","ko","th"})
            if(code!=null&&OcrPackages.ForLanguage(code) is {} model&&seen.Add(model)&&installed(model))
                candidates.Add(code);
        return candidates;
    }

    public static IReadOnlyList<string> Installed(string? previous,string target)=>
        Candidates(previous,target,m=>File.Exists(m.Path));

    public static Task<(OcrDocument? Document,Language? Source)> RecognizeAsync(OcrImage image,string? previous,
        string target,CancellationToken token,bool includeIndex)=>
        RecognizeAsync(Installed(previous,target),token,
            code=>OcrEngine.RecognizeDocumentAsync(image,code,token),
            document=>DetectAsync(document,token,includeIndex));

    internal static async Task<(OcrDocument? Document,Language? Source)> RecognizeAsync(
        IReadOnlyList<string> candidates,CancellationToken token,Func<string,Task<OcrDocument?>> recognize,
        Func<OcrDocument,Task<Language?>> detect)
    {
        var pending=candidates.ToList();
        OcrDocument? first=null;
        while(pending.Count>0){
            token.ThrowIfCancellationRequested();
            string code=pending[0];pending.RemoveAt(0);
            var document=await recognize(code).ConfigureAwait(false);
            if(document==null)continue;
            first??=document;
            var language=await detect(document).ConfigureAwait(false);
            token.ThrowIfCancellationRequested();
            if(language==null||OcrPackages.ForLanguage(language.Code) is not {} matching)continue;
            var used=OcrPackages.ForLanguage(code);
            if(used==matching)return(document,language);
            var next=pending.FindIndex(x=>OcrPackages.ForLanguage(x)==matching);
            if(next>=0){
                string key=pending[next];pending.RemoveAt(next);pending.Insert(0,key);
            }
            // Latin-script text can be recognized by the English, Latin or
            // East Slavic pack. Only use this fallback if its own pack is absent.
            else if(!candidates.Any(x=>OcrPackages.ForLanguage(x)==matching)&&
                (matching==OcrPackages.English||matching==OcrPackages.Latin)&&
                (used==OcrPackages.English||used==OcrPackages.Latin||used==OcrPackages.Russian))
                return(document,language);
        }
        return(first,null);
    }

    // Merge consecutive wrapped headings, never distant titles, columns or
    // lowercase prose. Coordinates remain in original image pixels.
    public static OcrDocument Captions(OcrDocument document,int width)
    {
        if(width<=0||document.Lines.Count<2)return document;
        var result=new List<OcrLine>();
        OcrLine? previous=null;
        foreach(var line in document.Lines){
            if(previous!=null&&Continues(previous,line,width)){
                var start=result[^1];
                result[^1]=new(Math.Min(start.Left,line.Left),start.Top,Math.Max(start.Right,line.Right),
                    line.Bottom,start.Text+" "+line.Text);
            }else result.Add(line);
            previous=line;
        }
        return result.Count==document.Lines.Count?document:new OcrDocument(result.AsReadOnly());
    }
    private static bool Continues(OcrLine a,OcrLine b,int width)
    {
        static bool Heading(string s)=>s.Contains(' ')&&s.Any(char.IsUpper)&&!s.Any(char.IsLower);
        double h=Math.Min(a.Bottom-a.Top,b.Bottom-b.Top),gap=b.Top-a.Bottom;
        double center=(a.Left+a.Right)/2d;
        return h>0&&Math.Max(a.Bottom-a.Top,b.Bottom-b.Top)<=1.25*h&&gap>=-.1*h&&gap<=.35*h&&
            Math.Min(a.Right-a.Left,b.Right-b.Left)>=.32*width&&Math.Abs(center-.5*width)<=.06*width&&
            Math.Abs(center-(b.Left+b.Right)/2d)<=.015*width&&Heading(a.Text)&&Heading(b.Text)&&
            char.IsLetter(a.Text[^1])&&char.IsLetter(b.Text[0]);
    }
}
