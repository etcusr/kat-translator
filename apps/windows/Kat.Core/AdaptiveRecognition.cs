using System.Buffers.Binary;
using System.Diagnostics;
using System.Globalization;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Kat.Core;

/// Common rev2 quality-first policy, Windows-specific measured safe priors.
/// Cache contains only metrics, model/runtime identity and selected backend.
public static class AdaptiveRecognition
{
    const int Revision=2;
    const string ManifestHash="15835879f15c807ceba295491878c99d8263ac5e13e37ae2a37ef16c9d0bdcef";
    const string TinyPin="5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53";
    const string WhisperPin="317eb69c11673c9de1e1f0d459b253999804ec71ac4c23c17ecf5fbe24e259a1";
    const string EnglishPin="b76daeea8e7461ad309c762808e750d2331803b65e90a6075341405441af6c46";
    const string RussianPin="33751f0ec001f7ea0fecb3e767f8857b86dbf26b945453db61920480d09a165f";
    public sealed record Score(string Id,int Errors,int Words,int Critical,int Completed,int Expected,long WarmMs,long ColdMs,long TailMs,double Rtf,long PeakWorkingBytes);
    public sealed record Profile(string Key,string? Winner,Score[] Scores);
    record Candidate(string Id,string Pin,string Stamp);
    record Plan(string Language,string Key,bool IncludeWhisper,Candidate[] Candidates);
    record Fixture(string Id,string Gold,string[] Critical,float[] Samples);
    static string Hash(byte[] bytes)=>Convert.ToHexString(SHA256.HashData(bytes)).ToLowerInvariant();
    static string Hash(string value)=>Hash(Encoding.UTF8.GetBytes(value));
    public static bool Supports(string language)=>language is "en" or "ru";
    public static string[] Tokens(string text)=>Regex.Matches(text.Normalize(NormalizationForm.FormKC).ToLowerInvariant(),@"[\p{L}\p{N}]+").Select(m=>m.Value).ToArray();
    public static int Edits(string[] a,string[] b)
    {
        if(a.Length>1000||b.Length>5000)return Math.Max(a.Length,b.Length);
        if(a.Length==0||b.Length==0)return Math.Max(a.Length,b.Length);
        if(b.Length>a.Length)(a,b)=(b,a);
        int[] row=new int[b.Length+1],next=new int[b.Length+1];
        for(int j=0;j<row.Length;j++)row[j]=j;
        for(int i=0;i<a.Length;i++){
            next[0]=i+1;
            for(int j=0;j<b.Length;j++)next[j+1]=Math.Min(Math.Min(next[j]+1,row[j+1]+1),row[j]+(a[i]==b[j]?0:1));
            (row,next)=(next,row);
        }return row[^1];
    }
    static double Error(Score s)=>(double)s.Errors/s.Words;
    static double Cost(Score s)=>s.WarmMs+s.ColdMs/4.0;
    static bool Slower(long a,long b,long delta)=>a>=2*Math.Max(1L,b)&&a-b>=delta;
    static bool Material(Score slow,Score fast)=>Slower(slow.WarmMs,fast.WarmMs,150)||Slower(slow.WarmMs+slow.ColdMs,fast.WarmMs+fast.ColdMs,500);
    static bool Extreme(Score slow,Score fast)=>Slower(slow.WarmMs,fast.WarmMs,1000)||Slower(slow.WarmMs+slow.ColdMs,fast.WarmMs+fast.ColdMs,3000);
    public static bool Safe(Score s)=>s.Critical==0&&s.Expected==5&&s.Completed==s.Expected&&s.Words>0&&s.Errors>=0&&Error(s)<=.20&&
        s.WarmMs is >=0 and <=45000&&s.ColdMs is >=0 and <=45000&&s.TailMs>=s.WarmMs&&s.TailMs<=45000&&double.IsFinite(s.Rtf)&&s.Rtf>=0&&s.PeakWorkingBytes>=0;
    public static string? Choose(IEnumerable<Score> scores,string? baseline,IReadOnlyDictionary<string,double> broad)
    {
        var safe=scores.Where(Safe).ToArray();
        if(safe.Length==0)return null;
        double Quality(Score s)=>Math.Max(Error(s),broad.GetValueOrDefault(s.Id,0));
        var order=safe.OrderBy(Cost).ThenBy(Quality).ThenBy(s=>s.Id==baseline?0:1).ThenBy(s=>s.Id,StringComparer.Ordinal).ToArray();
        var best=order.OrderBy(Quality).First();
        return order.First(s=>{
            double gap=Quality(s)-Quality(best);
            return gap<=1e-9||(Cost(s)<Cost(best)&&!Material(s,best)&&((gap<=.020000001&&Material(best,s))||(gap<=.050000001&&Extreme(best,s))));
        }).Id;
    }
    static IReadOnlyDictionary<string,double> Broad(string language)
    {
        // Exact same 13 public cases re-scored with common NFKC tokens:
        // EN Tiny 10/143, v2 4/143, Whisper 5/143;
        // RU Tiny 3/163, Giga 8/163, Whisper 2/163. All negative controls retained.
        return language=="en"?new Dictionary<string,double>{{AutoSpeechPolicy.English,4d/143},{AutoSpeechPolicy.Whisper,5d/143},{AutoSpeechPolicy.Compact,10d/143}}:
            new Dictionary<string,double>{{AutoSpeechPolicy.Russian,8d/163},{AutoSpeechPolicy.Whisper,2d/163},{AutoSpeechPolicy.Compact,3d/163}};
    }

    internal static AutoSpeechPolicy.Decision? Resolve(string language,AutoSpeechPolicy.Device device,
        IEnumerable<AutoSpeechPolicy.Candidate> candidates,Profile? profile)
    {
        if(profile==null)return AutoSpeechPolicy.Resolve(language,device,candidates);
        var prior=AutoSpeechPolicy.Candidates(language);
        var eligible=candidates.Where(c=>c.Ready&&prior.Contains(c.Id)&&AutoSpeechPolicy.Admitted(c.Id,device,c.Loaded)&&
            !profile.Scores.Any(s=>s.Id==c.Id&&!Safe(s))).ToArray();
        var route=AutoSpeechPolicy.Resolve(language,device,eligible,profile.Winner);
        if(route is not {Fallback:true}||profile.Winner==null||eligible.Length<2)return route;
        // A full calibration can still compare the runners-up when its
        // winner no longer fits. Preserve the prior for unmeasured models.
        var scores=profile.Scores.Where(s=>eligible.Any(c=>c.Id==s.Id)).ToArray();
        if(scores.Length!=eligible.Length)return route;
        var winner=Choose(scores,prior[0],Broad(language));
        return winner==null?route:new AutoSpeechPolicy.Decision(winner,true,true);
    }
    internal static bool QualifiedPrior(string id)=>id switch{
        AutoSpeechPolicy.English=>NemoPackages.Find(id) is {} e&&Hash(string.Join('|',e.Files.Select(x=>x.Sha256)))==EnglishPin,
        AutoSpeechPolicy.Russian=>NemoPackages.Find(id) is {} r&&Hash(string.Join('|',r.Files.Select(x=>x.Sha256)))==RussianPin,
        AutoSpeechPolicy.Whisper=>WhisperPackage.Sha256==WhisperPin,
        AutoSpeechPolicy.Compact=>TinyPackages.EngineRevision=="39021c5372df3d311c9968583c60331e03ab097b"&&TinyPackages.All.Any(x=>x.Slug=="en-ru-uk"&&x.Sha256==TinyPin),
        _=>false
    };
    internal static TinyModelPack? Compact()=>QualifiedPrior(AutoSpeechPolicy.Compact)?TinyPackages.All.FirstOrDefault(x=>x.Slug=="en-ru-uk"&&x.Sha256==TinyPin&&x.Present):null;
    static string Stamp(string path)
    {
        var f=new FileInfo(path);if(!f.Exists||f.Attributes.HasFlag(FileAttributes.ReparsePoint))throw new IOException("Model or runtime unavailable.");
        return f.Length.ToString(CultureInfo.InvariantCulture)+":"+f.LastWriteTimeUtc.Ticks.ToString(CultureInfo.InvariantCulture);
    }
    static Plan? BuildPlan(string language,bool includeWhisper)
    {
        if(!Supports(language))return null;
        try{
            var device=AutoSpeechPolicy.Current();if(!device.ArchitectureReady)return null;
            var rows=new List<Candidate>();
            string root=AppContext.BaseDirectory;
            foreach(string id in AutoSpeechPolicy.Candidates(language)){
                if(!QualifiedPrior(id))continue;
                if(NemoPackages.Find(id) is {} n&&NemoRecognizer.RuntimeAvailable&&n.Present){
                    string pin=Hash(string.Join('|',n.Files.Select(x=>x.Sha256)));
                    if(pin!=(id==AutoSpeechPolicy.English?EnglishPin:RussianPin))continue;
                    string stamp=string.Join('|',n.Files.Select(x=>Stamp(Path.Combine(n.Path,x.Name))));
                    stamp+="|"+string.Join('|',new[]{"KatRecognitionWorker.exe","sherpa-onnx-c-api.dll","onnxruntime.dll","silero_vad.onnx"}.Select(x=>Stamp(Path.Combine(root,"speech-worker",x))));
                    rows.Add(new(id,pin,stamp));
                }else if(id==AutoSpeechPolicy.Compact&&TinyRecognizer.RuntimeAvailable&&Compact() is {} t){
                    string stamp=Stamp(t.Path)+"|"+Stamp(TinyPackages.DetectorPath)+"|"+Stamp(Path.Combine(root,"tiny-asr-worker","KatTinyWorker.exe"));
                    rows.Add(new(id,TinyPin,stamp));
                }else if(includeWhisper&&id==AutoSpeechPolicy.Whisper&&WhisperPackage.Sha256==WhisperPin&&new FileInfo(WhisperPackage.InstalledPath) is {Exists:true,Length:WhisperPackage.Bytes}&&!new FileInfo(WhisperPackage.InstalledPath).Attributes.HasFlag(FileAttributes.ReparsePoint)&&File.Exists(Path.Combine(root,"KatWhisperRuntime.dll")))
                    rows.Add(new(id,WhisperPin,Stamp(WhisperPackage.InstalledPath)+"|"+Stamp(Path.Combine(root,"KatWhisperRuntime.dll"))));
            }
            if(rows.Count<2)return null;
            string signature=string.Join("/",Revision,ManifestHash,language,Environment.OSVersion.Version,RuntimeInformation.ProcessArchitecture,RuntimeInformation.OSArchitecture,Environment.GetEnvironmentVariable("PROCESSOR_IDENTIFIER")??"unknown",Environment.ProcessorCount,device.Total,typeof(AdaptiveRecognition).Assembly.ManifestModule.ModuleVersionId, string.Join(";",rows.Select(c=>c.Id+":"+c.Pin+":"+c.Stamp)));
            return new(language,Hash(signature),includeWhisper,rows.ToArray());
        }catch(IOException){return null;}catch(UnauthorizedAccessException){return null;}
    }
    static string CachePath(string language,bool includeWhisper)=>Path.Combine(VoxPackage.StorageRoot,"asr-calibration-"+language+(includeWhisper?"-all":"-fast")+".json");
    static bool Valid(Profile p,Plan plan)=>p.Key==plan.Key&&p.Scores!=null&&p.Scores.Length==plan.Candidates.Length&&p.Scores.All(s=>s!=null&&s.Expected==5&&s.Completed==5&&s.Words>0&&s.Errors>=0&&s.Critical>=0&&s.Critical<=5&&s.PeakWorkingBytes>=0)&&
        p.Scores.Select(x=>x.Id).Order().SequenceEqual(plan.Candidates.Select(x=>x.Id).Order())&&
        p.Winner==Choose(p.Scores,plan.Candidates[0].Id,Broad(plan.Language));
    static Profile? Read(Plan plan)
    {
        try{
            var f=new FileInfo(CachePath(plan.Language,plan.IncludeWhisper));if(!f.Exists||f.Length>16384||f.Attributes.HasFlag(FileAttributes.ReparsePoint))return null;
            var p=JsonSerializer.Deserialize<Profile>(File.ReadAllText(f.FullName));return p!=null&&Valid(p,plan)?p:null;
        }catch(IOException){return null;}catch(UnauthorizedAccessException){return null;}catch(JsonException){return null;}
    }
    public static Profile? Current(string language)
    {
        if(!Supports(language))return null;
        // Selection runs on every live phrase and on UI refresh. Without a
        // profile, there is no need to enumerate and stamp all model files.
        if(File.Exists(CachePath(language,true))&&BuildPlan(language,true) is {} all&&Read(all) is {} full)return full;
        return File.Exists(CachePath(language,false))&&BuildPlan(language,false) is {} fast?Read(fast):null;
    }
    public static bool CanRun(string language,bool force=false)=>BuildPlan(language,force) is {} plan&&plan.Candidates.All(c=>AutoSpeechPolicy.Admitted(c.Id,AutoSpeechPolicy.Current()))&&(force||Current(language)==null);
    [StructLayout(LayoutKind.Sequential)] struct PowerStatus{public byte AC,BatteryFlag,Percent,Saver;public uint Seconds,Full;}
    [DllImport("kernel32.dll")] [return:MarshalAs(UnmanagedType.Bool)] static extern bool GetSystemPowerStatus(out PowerStatus status);
    public static bool IdlePowerAllowed()=>GetSystemPowerStatus(out var power)&&power.Saver==0;
    [StructLayout(LayoutKind.Sequential)] struct FileTime{public uint Low,High;public ulong Value=>((ulong)High<<32)|Low;}
    [DllImport("kernel32.dll")] [return:MarshalAs(UnmanagedType.Bool)] static extern bool GetSystemTimes(out FileTime idle,out FileTime kernel,out FileTime user);
    public readonly record struct CpuSample(ulong Idle,ulong Total);
    public static CpuSample? SampleCpu()=>GetSystemTimes(out var idle,out var kernel,out var user)?new(idle.Value,kernel.Value+user.Value):null;
    public static bool IdleCpuAllowed(CpuSample? before,CpuSample? after)
    {
        if(before is not {} a||after is not {} b||b.Total<=a.Total||b.Idle<a.Idle)return false;
        ulong total=b.Total-a.Total,idle=b.Idle-a.Idle;
        return idle<=total&&(double)idle/total>=.50; // only admission; do not sample our own inference as external load
    }

    static void Save(Plan plan,Profile profile,CancellationToken cancel)
    {
        if(!Valid(profile,plan)||BuildPlan(plan.Language,plan.IncludeWhisper)?.Key!=plan.Key)throw new IOException("Calibration identity changed.");
        string file=CachePath(plan.Language,plan.IncludeWhisper);Directory.CreateDirectory(VoxPackage.StorageRoot);
        if(File.Exists(file)&&File.GetAttributes(file).HasFlag(FileAttributes.ReparsePoint))throw new IOException("Linked calibration cache.");
        string temp=file+"."+Guid.NewGuid().ToString("N")+".part";
        try{File.WriteAllBytes(temp,JsonSerializer.SerializeToUtf8Bytes(profile));cancel.ThrowIfCancellationRequested();File.Move(temp,file,true);}
        finally{if(File.Exists(temp))File.Delete(temp);}
    }
    static byte[] Resource(string name,int max)
    {
        using var s=typeof(AdaptiveRecognition).Assembly.GetManifestResourceStream("Kat.AsrCalibration."+name)??throw new InvalidDataException("Calibration fixture unavailable.");
        if(s.Length<=0||s.Length>max)throw new InvalidDataException("Calibration resource bounds.");
        byte[] b=new byte[s.Length];s.ReadExactly(b);return b;
    }
    static Fixture[] Fixtures(string language)
    {
        byte[] manifest=Resource("manifest.json",32768);
        if(Hash(manifest)!=ManifestHash)throw new InvalidDataException("Calibration manifest SHA.");
        using var d=JsonDocument.Parse(manifest);var list=new List<Fixture>();
        foreach(var f in d.RootElement.GetProperty("fixtures").EnumerateArray()){
            if(f.GetProperty("language").GetString()!=language)continue;
            string id=f.GetProperty("id").GetString()!;
            int frames=f.GetProperty("frames").GetInt32();
            if(!Regex.IsMatch(id,@"^pk-[a-z]{2}-fleurs-[0-9]{3}$")||frames is <1 or >480000)throw new InvalidDataException("Calibration fixture bounds.");
            byte[] b=Resource(id+".pcm",960000);if(b.Length!=frames*2||Hash(b)!=f.GetProperty("pcmsha256").GetString())throw new InvalidDataException("Calibration PCM SHA.");
            float[] pcm=new float[frames];for(int i=0;i<frames;i++)pcm[i]=BinaryPrimitives.ReadInt16LittleEndian(b.AsSpan(i*2))/32768f;
            list.Add(new(id,f.GetProperty("gold").GetString()!,f.GetProperty("criticalTokens").EnumerateArray().Select(x=>x.GetString()!).ToArray(),pcm));
        }
        if(list.Count!=4)throw new InvalidDataException("Calibration fixture set incomplete.");
        list.Add(new("silence","",[],new float[16000]));return list.ToArray();
    }
    // Existing explicit diagnostic runner; the product deliberately uses
    // Measure instead and publishes on the owning UI dispatcher only while
    // the Quick Setup page and cancellation token are still current.
    public static async Task<Profile?> Run(string language,bool force,IProgress<string>? progress,CancellationToken cancel)
    {
        var profile=await Measure(language,force,progress,cancel);
        cancel.ThrowIfCancellationRequested();
        if(profile==null)return null;
        return CommitMeasured(language,force,profile,cancel)?profile:null;
    }
    public static bool CommitMeasured(string language,bool force,Profile profile,CancellationToken cancel)
    {
        cancel.ThrowIfCancellationRequested();
        if(BuildPlan(language,force) is not {} plan||!Valid(profile,plan))return false;
        Save(plan,profile,cancel);return true;
    }
    /// Real local measurement only. This function never writes a profile,
    /// even if a non-cooperative native result returns after cancellation.
    public static async Task<Profile?> Measure(string language,bool force,IProgress<string>? progress,CancellationToken cancel)
    {
        var plan=BuildPlan(language,force);if(plan==null||!CanRun(language,force)||(!force&&!IdlePowerAllowed()))return null;
        using var budget=CancellationTokenSource.CreateLinkedTokenSource(cancel);budget.CancelAfter(force?TimeSpan.FromMinutes(3):TimeSpan.FromSeconds(45));var token=budget.Token;
        var fixtures=Fixtures(language);var scores=new List<Score>();
        using var w=new WhisperRecognizer();using var t=new TinyRecognizer();using var n=new NemoRecognizer();
        foreach(var c in plan.Candidates){
            token.ThrowIfCancellationRequested();
            if(!AutoSpeechPolicy.Admitted(c.Id,AutoSpeechPolicy.Current())||(!force&&!IdlePowerAllowed()))return null;
            progress?.Report(c.Id);
            var clock=Stopwatch.StartNew();
            var nemo=NemoPackages.Find(c.Id);var tiny=c.Id==AutoSpeechPolicy.Compact?Compact():null;
            try{
                using(var load=CancellationTokenSource.CreateLinkedTokenSource(token)){
                    load.CancelAfter(TimeSpan.FromSeconds(force?45:8));
                    if(nemo!=null)await n.PreloadAsync(nemo,load.Token);
                    else if(tiny!=null)await t.PreloadAsync(tiny,load.Token);
                    else if(c.Id==AutoSpeechPolicy.Whisper)await w.PreloadAsync(WhisperPackage.InstalledPath,load.Token);
                    else return null;
                }
                long cold=clock.ElapsedMilliseconds,peak=0,total=0;var elapsed=new List<long>();
                int errors=0,words=0,critical=0,complete=0;long frames=0;
                foreach(var f in fixtures){
                    token.ThrowIfCancellationRequested();
                    if(!AutoSpeechPolicy.Admitted(c.Id,AutoSpeechPolicy.Current(),true)||(!force&&!IdlePowerAllowed()))return null;
                    using var clip=CancellationTokenSource.CreateLinkedTokenSource(token);clip.CancelAfter(TimeSpan.FromSeconds(force?45:6));
                    clock.Restart();
                    var text=nemo!=null?await n.RecognizeAsync(nemo,f.Samples,language,clip.Token):
                        tiny!=null?await t.RecognizeAsync(tiny,f.Samples,language,clip.Token):await w.RecognizeAsync(WhisperPackage.InstalledPath,f.Samples,language,clip.Token);
                    var gold=Tokens(f.Gold);var actual=Tokens(text??"");words+=gold.Length;errors+=Edits(gold,actual);
                    if(f.Gold.Length==0?actual.Length!=0:f.Critical.Any(x=>!actual.Contains(x))||actual.Length==0)critical++;
                    complete++;
                    if(f.Gold.Length>0){elapsed.Add(clock.ElapsedMilliseconds);total+=clock.ElapsedMilliseconds;frames+=f.Samples.Length;}
                    using var process=Process.GetCurrentProcess();
                    peak=Math.Max(peak,process.WorkingSet64+(t.WorkerMemory()?.Working??0)+(n.WorkerMemory()?.Working??0));
                }
                elapsed.Sort();scores.Add(new(c.Id,errors,words,critical,complete,fixtures.Length,elapsed[elapsed.Count/2],cold,elapsed[^1],total/(frames/16d),peak));
            }finally{await w.UnloadAsync();await t.UnloadAsync();await n.UnloadAsync();}
        }
        token.ThrowIfCancellationRequested();
        return new Profile(plan.Key,Choose(scores,plan.Candidates[0].Id,Broad(plan.Language)),scores.ToArray());
    }
}
