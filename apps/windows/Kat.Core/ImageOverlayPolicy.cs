using System.Text;
using System.Text.RegularExpressions;

namespace Kat.Core;

/// Never invent line assignments or label text. A contextual full translation
/// is reused only when line/sentence boundaries can be independently matched
/// to the exact source regions; otherwise independent-region output remains
/// available only through an explicitly labeled user choice.
public sealed record ImageOverlayPlan(IReadOnlyList<string> Labels,bool FullAligned,string Backend,string Association="independent");
public static class ImageOverlayPolicy
{
    internal static string Normal(string value)=>Regex.Replace(value.Normalize(NormalizationForm.FormC).Trim(),@"\s+"," ");
    private static string[] Tokens(string value)=>Regex.Matches(value.Normalize(NormalizationForm.FormC).ToLowerInvariant(),@"[\p{L}\p{N}]+(?:['’][\p{L}]+)*|[$€₽¥£]").Select(m=>m.Value.Replace('’','\'')).ToArray();
    // Only the two target languages exercised by the contextual anchor tests.
    // These are guards against losing observed critical anchors, not a general
    // semantic/number verifier. Unknown/ambiguous association is rejected.
    private static readonly HashSet<string> NumberOrNegative=new(("no not never none neither nor cannot can't don't doesn't didn't won't isn't aren't wasn't weren't without zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen twenty thirty forty fifty sixty seventy eighty ninety hundred thousand million billion "+
        "не нет ни нельзя никогда ничто никто без ноль один одна одно два две три четыре пять шесть семь восемь девять десять одиннадцать двенадцать тринадцать четырнадцать пятнадцать шестнадцать семнадцать восемнадцать девятнадцать двадцать тридцать сорок пятьдесят шестьдесят семьдесят восемьдесят девяносто сто тысяча тысяч миллион миллионов миллиард миллиардов").Split(' '),StringComparer.Ordinal);
    private static bool Critical(string token)=>token.Any(char.IsDigit)||NumberOrNegative.Contains(token);
    private static string? Currency(string word)=>word switch{
        "$"=>"symbol-dollar","€"=>"eur","₽"=>"rub","¥"=>"symbol-yen-yuan","£"=>"symbol-pound",
        _ when word.StartsWith("юан",StringComparison.Ordinal)||word is "yuan" or "renminbi"=>"yuan",
        _ when word.StartsWith("доллар",StringComparison.Ordinal)||word.StartsWith("dollar",StringComparison.Ordinal)=>"usd",
        _ when word.StartsWith("евро",StringComparison.Ordinal)||word is "euro" or "euros"=>"eur",
        _ when word.StartsWith("рубл",StringComparison.Ordinal)||word.StartsWith("ruble",StringComparison.Ordinal)=>"rub",
        _=>null
    };
    private static int Lcs(string[] a,string[] b)
    {
        int[] last=new int[b.Length+1],next=new int[b.Length+1];
        foreach(string value in a){next[0]=0;for(int j=1;j<=b.Length;j++)next[j]=value==b[j-1]?last[j-1]+1:Math.Max(next[j-1],last[j]);(next,last)=(last,next);}
        return last[^1];
    }
    private static double Score(string[] independent,string[] context)
    {
        if(independent.Length<3||context.Length<3||independent.Length>100||context.Length>100||
            !independent.Where(Critical).SequenceEqual(context.Where(Critical)))return 0;
        var oldUnits=independent.Select(Currency).Where(x=>x!=null).Distinct();
        var newUnits=context.Select(Currency).Where(x=>x!=null).Distinct().ToHashSet();
        if(oldUnits.Any(x=>!newUnits.Contains(x)))return 0;
        int anchors=independent.Intersect(context).Count(),common=Lcs(independent,context);
        if(anchors<2||3*common<2*independent.Length||2*common<context.Length)return 0;
        return common/(double)Math.Max(independent.Length,context.Length);
    }
    private static bool CompleteSentence(string text)=>Regex.IsMatch(text.TrimEnd(),@"[.!?。！？][\p{Pe}\p{Pf}""']*$");
    private static string[] Sentences(string text)=>Regex.Split(text.Trim(),@"(?<=[.!?。！？])\s+").Where(x=>!string.IsNullOrWhiteSpace(x)).ToArray();
    private static bool UniquelyMatched(string[] contextual,IReadOnlyList<string> independent)
    {
        var a=independent.Select(Tokens).ToArray();var b=contextual.Select(Tokens).ToArray();int n=a.Length;
        if(n>24)return false; // bound heuristic work on large images; exact path still supported
        double[,] scores=new double[n,n];
        for(int i=0;i<n;i++)for(int j=0;j<n;j++)
            scores[i,j]=Normal(independent[i])==Normal(contextual[j])?1:Score(a[i],b[j]);
        const double margin=.15;
        for(int i=0;i<n;i++){
            double match=scores[i,i];if(match==0)return false;
            for(int j=0;j<n;j++)if(j!=i&&(scores[i,j]>0&&match-scores[i,j]<margin||scores[j,i]>0&&match-scores[j,i]<margin))return false;
        }
        return true;
    }
    public static ImageOverlayPlan Plan(string complete,IReadOnlyList<string> independent,string backend,IReadOnlyList<string>? sourceLines=null,string? target=null)
    {
        if(string.IsNullOrWhiteSpace(complete)||independent.Count<1||independent.Any(string.IsNullOrWhiteSpace)||
            sourceLines!=null&&sourceLines.Count!=independent.Count)throw new InvalidDataException("Translation regions do not align.");
        if(independent.Count==1)return new(new[]{complete},true,backend,"exact");
        var lines=Regex.Split(complete,@"\r\n|\n|\r").Where(x=>!string.IsNullOrWhiteSpace(x)).ToArray();
        if(lines.Length==independent.Count&&lines.Select(Normal).SequenceEqual(independent.Select(Normal)))
            return new(lines,true,backend,"exact");
        if(sourceLines!=null&&(target is "ru" or "en")&&sourceLines.All(CompleteSentence))
        {
            // Complete sentences only. A decimal point without whitespace is
            // not a sentence split; an unexpected abbreviation/count rejects.
            var sentences=lines.Length==independent.Count?lines:Sentences(complete);
            if(sentences.Length==independent.Count&&sentences.All(CompleteSentence)&&UniquelyMatched(sentences,independent))
                return new(sentences,true,backend,"anchors");
        }
        return new(independent.ToArray(),false,backend);
    }
}
