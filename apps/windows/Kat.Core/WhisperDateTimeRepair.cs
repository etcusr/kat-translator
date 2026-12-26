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
    private static readonly Regex Pattern=new(@"(?<![\p{L}\p{N}.,:-])([0-9]{1,2})[.-]([0-9]{1,2})[.-]([0-9]{1,2})[ \t]+("+string.Join('|',Months)+@")(?!\p{L})",RegexOptions.CultureInvariant|RegexOptions.IgnoreCase,TimeSpan.FromMilliseconds(150));
    private static string[] Words(string value)=>Regex.Matches(value.ToLowerInvariant().Replace('ё','е'),@"[\p{L}\p{N}]+").Select(x=>x.Value).ToArray();
    private static string Spell(int n)=>n<20?Small[n]:Tens[n/10]+(n%10==0?"":" "+Small[n%10]);
    private static string Day(int n)=>n<=20?Ordinal[n]:n==30?"тридцатого":Tens[n/10]+" "+Ordinal[n%10];
    private sealed record Candidate(Match Match,int Hour,int Minute,int Day,string Month);
    private static Candidate? Find(string text)
    {
        if(text.Length>100_000)return null;
        var matches=Pattern.Matches(text);if(matches.Count!=1)return null;var m=matches[0];
        int hour=int.Parse(m.Groups[1].Value),minute=int.Parse(m.Groups[2].Value),day=int.Parse(m.Groups[3].Value);
        string month=m.Groups[4].Value;int i=Array.IndexOf(Months,month.ToLowerInvariant());
        if(hour>=24||minute>=60||day<1||i<0||day>Days[i])return null;
        string? preceding=Words(text[..m.Index]).LastOrDefault();
        if(preceding is "код" or "версия" or "номер" or "артикул" or "сборка" or "идентификатор" or "ip")return null;
        return new(m,hour,minute,day,month);
    }
    public static bool NeedsRetry(string text,string language,bool enabled=false)=>enabled&&language=="ru"&&Find(text)!=null;
    public static string Repair(string original,string retry)
    {
        var c=Find(original);
        if(c==null||retry.Length>original.Length*3+80||Regex.IsMatch(retry,@"(?:[.!?,;:][ \t]*){3,}"))return original;
        string Replace(string value)=>original[..c.Match.Index]+value+original[(c.Match.Index+c.Match.Length)..];
        string minute=Spell(c.Minute);var alternatives=c.Minute<10?new[]{minute,"ноль "+minute}:new[]{minute};
        if(!alternatives.Any(m=>Words(Replace(Spell(c.Hour)+" "+m+" "+Day(c.Day)+" "+c.Month)).SequenceEqual(Words(retry))))return original;
        return Replace(FormattableString.Invariant($"{c.Hour}:{c.Minute:00}, {c.Day} {c.Month}"));
    }
}
