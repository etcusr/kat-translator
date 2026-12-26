using System.Runtime.InteropServices;

namespace Kat.Core;

/// Auto fallback policy is Windows-specific and conservative, from matched
/// public EN/RU and synthetic short/negative tests. No v3 auto selection,
/// no inference-error retry, no automatic network or model download.
public static class AutoSpeechPolicy
{
    public const string English="parakeet-v2-en-int8",Russian="gigaam-v3-int8",Whisper="Whisper",Compact="TinyASR",Auto="Auto";
    private const ulong MiB=1024*1024;
    public record Device(ulong Total,ulong Available,ulong Commit,bool ArchitectureReady);
    public record Candidate(string Id,bool Ready,bool Loaded);
    public record Decision(string Backend,bool Fallback,bool Calibrated=false);
    // Guest measured short-case main/child private+peak, with conservative
    // extra physical/commit reserve for real decoding. Not a speed guarantee.
    private static (ulong Total,ulong Fresh) Limits(string id)=>id switch{
        English=>(3072*MiB,1536*MiB),Russian=>(2560*MiB,1024*MiB),
        Whisper=>(4096*MiB,2560*MiB),Compact=>(2048*MiB,768*MiB),_=>(ulong.MaxValue,ulong.MaxValue)
    };
    public static IReadOnlyList<string> Candidates(string language)=>language switch{
        "en"=>new[]{English,Whisper,Compact},"ru"=>new[]{Russian,Whisper,Compact},
        _=>new[]{Whisper}
    };
    public static Decision? Resolve(string language,Device device,IEnumerable<Candidate> candidates,string? calibrated=null)
    {
        if(!device.ArchitectureReady)return null;
        var prior=Candidates(language);var order=calibrated!=null&&prior.Contains(calibrated)?new[]{calibrated}.Concat(prior.Where(x=>x!=calibrated)).ToArray():prior;var available=candidates.ToArray();
        for(int i=0;i<order.Count;i++){
            string id=order[i];var model=available.FirstOrDefault(x=>x.Id==id);
            if(model is null||!model.Ready)continue;
            if(Admitted(id,device,model.Loaded))return new(id,i!=0,calibrated==id);
        }
        return null;
    }
    public static bool Admitted(string id,Device device,bool loaded=false)
    {
        if(!device.ArchitectureReady)return false;
        var limit=Limits(id);ulong reserve=loaded?Math.Min(limit.Fresh,512*MiB):limit.Fresh;
        return device.Total>=limit.Total&&device.Available>=reserve&&device.Commit>=reserve;
    }
    internal static Device Current()
    {
        var memory=IndexCapability.Memory();
        return new(memory.Total,memory.Available,memory.AvailableCommit,RuntimeInformation.ProcessArchitecture is Architecture.Arm64 or Architecture.X64);
    }
}
public sealed class AutoSpeechUnavailableException:InvalidOperationException
{
    public AutoSpeechUnavailableException():base("No available validated local Auto speech route."){}
}
