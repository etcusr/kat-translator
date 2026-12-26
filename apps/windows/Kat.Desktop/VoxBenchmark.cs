using Kat.Core;
using System.Diagnostics;
using System.Text;

namespace Kat.Desktop;

internal record VoxBenchmarkResult(string Source,string Target,double LoadSeconds,double MedianSeconds,double FirstPrefixSeconds,double CharactersPerSecond);

internal static class VoxBenchmark
{
    internal static (string source,string target) Pair(string target)
    {
        if(target=="en")return("ru","en");
        return("en",VoxPackage.Supports(target)?target:"ru");
    }
    private static double Median(IEnumerable<double> values)=>values.Order().ElementAt(1);
    internal static async Task<VoxBenchmarkResult> MeasureAsync(VoxTranslator engine,string target,CancellationToken token)
    {
        var pair=Pair(target);
        // Fixed synthetic text only; no clipboard, history, account or real user input.
        string[] samples=pair.source=="ru"?
            new[]{"Музей открывается в девять утра. Билеты продаются у входа.","В субботу поезд отправится в десять часов. Возьмите с собой воду.","На выставке три зала. Посетители могут читать описания экспонатов."}:
            new[]{"The museum opens at nine in the morning. Tickets are sold at the entrance.","On Saturday the train leaves at ten. Please bring a bottle of water.","The exhibition has three rooms. Visitors can read descriptions of the exhibits."};
        var cold=Stopwatch.StartNew();await engine.LoadAsync(VoxPackage.InstalledPath,token);cold.Stop();
        var times=new List<double>();var firsts=new List<double>();int chars=0;
        foreach(string sample in samples)
        {
            token.ThrowIfCancellationRequested();
            long start=Stopwatch.GetTimestamp(), first=0;
            string translated=await engine.TranslateAsync(sample,pair.source,pair.target,prefix=>{
                if(!string.IsNullOrWhiteSpace(prefix))Interlocked.CompareExchange(ref first,Stopwatch.GetTimestamp(),0);
            },token);
            var elapsed=Stopwatch.GetElapsedTime(start).TotalSeconds;
            if(string.IsNullOrWhiteSpace(translated)||first==0||elapsed<=0)throw new InvalidOperationException("Benchmark produced no measured output.");
            foreach(var rune in translated.EnumerateRunes())chars++;
            times.Add(elapsed);firsts.Add(Stopwatch.GetElapsedTime(start,first).TotalSeconds);
        }
        token.ThrowIfCancellationRequested();
        return new(pair.source,pair.target,cold.Elapsed.TotalSeconds,Median(times),Median(firsts),chars/times.Sum());
    }
}
