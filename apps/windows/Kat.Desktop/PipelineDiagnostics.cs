using System.Diagnostics;

namespace Kat.Desktop;

internal sealed record PipelineStage(string Name,double Seconds);
internal sealed record PipelineSnapshot(string Mode,string Backend,bool Fallback,int SourceCharacters,int ResultCharacters,int Paragraphs,double FirstOutputSeconds,double TotalSeconds,IReadOnlyList<PipelineStage> Stages);
/// Session-only monotonic timings, counts, engine identifiers. Never store raw
/// input/output, file paths, network bodies, credentials or other metadata.
internal sealed class PipelineTrace
{
    private readonly long start=Stopwatch.GetTimestamp();
    private long first=-1;
    private readonly List<PipelineStage> stages=[];
    internal IDisposable Measure(string name)=>new Scope(this,name);
    private sealed class Scope(PipelineTrace owner,string name):IDisposable
    {
        private readonly long began=Stopwatch.GetTimestamp();
        private bool disposed;
        public void Dispose(){if(disposed)return;disposed=true;owner.stages.Add(new(name,Stopwatch.GetElapsedTime(began).TotalSeconds));}
    }
    internal void FirstOutput()=>Interlocked.CompareExchange(ref first,Stopwatch.GetTimestamp(),-1);
    internal void ResetFirst()=>Interlocked.Exchange(ref first,-1);
    internal PipelineSnapshot Complete(string mode,string backend,bool fallback,string source,string result)
    {
        FirstOutput();long end=Stopwatch.GetTimestamp();
        int paragraphs=System.Text.RegularExpressions.Regex.Split(source.Trim(),@"(?:\r?\n)[ \t]*(?:\r?\n)+").Count(t=>!string.IsNullOrWhiteSpace(t));
        return new(mode,backend,fallback,source.Length,result.Length,paragraphs,Stopwatch.GetElapsedTime(start,Interlocked.Read(ref first)).TotalSeconds,Stopwatch.GetElapsedTime(start,end).TotalSeconds,stages.ToArray());
    }
}
