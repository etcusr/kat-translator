using System.Text;
using System.Text.RegularExpressions;

namespace Kat.Core;

/// Equivalent conservative Russian date/time repair. A second acoustic pass
/// must spell the time + ordinal day and agree on every surrounding word.
public static class WhisperDateTimeRepair
{
    private static readonly string[] Months=["января","февраля","марта","апреля","мая","июня","июля","августа","сентября","октября","ноября","декабря"];
    private static readonly int[] Days=[31,29,31,30,31,30,31,31,30,31,30,31];
    private static readonly string[] Small=["ноль","один","два","три","четыре","пять","шесть","семь","восемь","девять","десять","одиннадцать","двенадцать","тринадцать","четырнадцать","пятнадцать","шестнадцать","семнадцать","восемнадцать","девятнадцать"];
    private static readonly string[] Tens=["","","двадцать","тридцать","сорок","пятьдесят"];
    private static readonly string[] Ordinal=["","первого","второго","третьего","четвёртого","пятого","шестого","седьмого","восьмого","девятого","десятого","одиннадцатого","двенадцатого","тринадцатого","четырнадцатого","пятнадцатого","шестнадцатого","семнадцатого","восемнадцатого","девятнадцатого","двадцатого"];
    private static readonly Regex Pattern=new(@"(?<![\p{L}\p{N}\p{M}.,:_/\\+\-−])([0-9]{1,2})[.-]([0-9]{1,2})[.-]([0-9]{1,2})[\p{Zs}\t]+("+string.Join('|',Months)+@")(?![\p{L}\p{N}\p{M}_])",RegexOptions.CultureInvariant|RegexOptions.IgnoreCase,TimeSpan.FromMilliseconds(150));
    private static readonly Regex PreviousWord=new(@"[\p{L}\p{N}]+",RegexOptions.RightToLeft);
    private static readonly Regex PunctuationLoop=new(@"(?:[.!?,;:][ \t]*){3,}",RegexOptions.NonBacktracking);

    // Compare words without changing the user-visible text. Regex letter
    // classes operate on UTF-16 code units and can drop supplementary letters.
    private static string Words(string value)
    {
        var key=new StringBuilder(value.Length);
        bool gap=false;
        foreach(var rune in value.Normalize().EnumerateRunes()){
            if(!Rune.IsLetter(rune)&&!Rune.IsNumber(rune)){
                gap=key.Length>0;
                continue;
            }
            if(gap){key.Append(' ');gap=false;}
            var lower=Rune.ToLowerInvariant(rune);
            if(lower.IsBmp)key.Append(lower.Value=='ё'?'е':(char)lower.Value);
            else key.Append(lower.ToString());
        }
        return key.ToString();
    }
    private static string Spell(int n)=>n<20?Small[n]:Tens[n/10]+(n%10==0?"":" "+Small[n%10]);
    private static string Day(int n)=>n<=20?Ordinal[n]:n==30?"тридцатого":Tens[n/10]+" "+Ordinal[n%10];
    private sealed record Candidate(Match Match,int Hour,int Minute,int Day,string Month);
    private static Candidate? Find(string text)
    {
        if(text.Length>100_000)return null;
        Match m;
        try{
            m=Pattern.Match(text);
            if(!m.Success||m.NextMatch().Success)return null;
        }catch(RegexMatchTimeoutException){return null;}
        // The native spelled pass suppresses every token with an ASCII digit.
        // Another number in the sentence cannot survive the exact word check.
        var prefix=text.AsSpan(0,m.Index).TrimEnd();
        if(prefix.ContainsAnyInRange('0','9')||text.AsSpan(m.Index+m.Length).ContainsAnyInRange('0','9'))return null;
        if(!prefix.IsEmpty&&prefix[^1] is ('№' or '#' or '+' or '−'))return null;
        int hour=int.Parse(m.Groups[1].Value),minute=int.Parse(m.Groups[2].Value),day=int.Parse(m.Groups[3].Value);
        string month=m.Groups[4].Value;int i=Array.IndexOf(Months,month.ToLowerInvariant());
        if(hour>=24||minute>=60||day<1||i<0||day>Days[i])return null;
        string preceding=PreviousWord.Match(text,m.Index).Value.ToLowerInvariant();
        if(preceding is "код" or "версия" or "номер" or "артикул" or "сборка" or "идентификатор" or "ip" or "id")return null;
        return new(m,hour,minute,day,month);
    }
    public static bool NeedsRetry(string text,string language,bool enabled=false)=>enabled&&language=="ru"&&Find(text)!=null;
    public static string Repair(string original,string retry)
    {
        return Find(original) is {} c?Repair(original,retry,c):original;
    }

    internal static string Apply(string original,string language,int samples,bool enabled,Func<string?> decode,CancellationToken cancel)
    {
        cancel.ThrowIfCancellationRequested();
        if(!enabled||language!="ru"||samples<=0||samples>30*16000||Find(original) is not {} candidate)return original;
        cancel.ThrowIfCancellationRequested();
        string? retry;
        try{retry=decode();}
        catch(Exception e) when(e is InvalidDataException or DecoderFallbackException or EntryPointNotFoundException){
            // A failed optional verification must not discard the primary decode.
            cancel.ThrowIfCancellationRequested();
            return original;
        }
        cancel.ThrowIfCancellationRequested();
        return retry==null?original:Repair(original,retry,candidate);
    }

    private static string Repair(string original,string retry,Candidate c)
    {
        if(retry.Length>original.Length*3+80||PunctuationLoop.IsMatch(retry))return original;
        string Replace(string value)=>original[..c.Match.Index]+value+original[(c.Match.Index+c.Match.Length)..];
        string minute=Spell(c.Minute);var alternatives=c.Minute<10?new[]{minute,"ноль "+minute}:new[]{minute};
        string evidence=Words(retry);
        if(!alternatives.Any(m=>Words(Replace(Spell(c.Hour)+" "+m+" "+Day(c.Day)+" "+c.Month))==evidence))return original;
        return Replace(FormattableString.Invariant($"{c.Hour}:{c.Minute:00}, {c.Day} {c.Month}"));
    }
}
