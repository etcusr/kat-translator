using System.Buffers.Binary;
using System.Diagnostics;
using System.Text;
using System.Text.RegularExpressions;

namespace Kat.Core;

/// Owns the isolated matched Sherpa 1.13.8/ORT 1.28.2 recognition process.
/// No background capture or public listener; cancellation terminates this
/// worker only, incomplete segment text never reaches a translation/history.
public sealed class NemoRecognizer:IDisposable
{
    private const uint Ready=0x4b4e4d31,Request=0x4b4e4d32,Result=0x4b4e4d33;
    private static readonly UTF8Encoding StrictUtf8=new(false,true);
    private static string DirectoryPath=>Path.Combine(AppContext.BaseDirectory,"speech-worker");
    private static string WorkerExe=>Path.Combine(DirectoryPath,"KatRecognitionWorker.exe");
    private Process? worker;
    private string? loaded;
    private bool disposed;
    private readonly SemaphoreSlim operation=new(1,1);
    public static bool RuntimeAvailable=>File.Exists(WorkerExe)&&File.Exists(NemoPackages.DetectorPath);
    public string? LoadedId=>IsLoaded?loaded:null;
    public bool IsLoaded{get{try{return loaded!=null&&worker is {HasExited:false};}catch(InvalidOperationException){return false;}}}
    public (long Working,long Peak,long Private)? WorkerMemory()
    {
        try{var p=worker;if(p==null||p.HasExited)return null;p.Refresh();return(p.WorkingSet64,p.PeakWorkingSet64,p.PrivateMemorySize64);}
        catch(InvalidOperationException){return null;}catch(System.ComponentModel.Win32Exception){return null;}
    }
    private static void Abort(Process p){try{if(!p.HasExited)p.Kill();}catch(InvalidOperationException){}catch(System.ComponentModel.Win32Exception){}}
    private void Stop(){
        var p=worker;worker=null;loaded=null;if(p==null)return;
        try{Abort(p);p.WaitForExit(3000);}catch(InvalidOperationException){}finally{p.Dispose();}
    }
    private static async Task Discard(Stream stream){try{await stream.CopyToAsync(Stream.Null);}catch(IOException){}catch(ObjectDisposedException){}}
    private static byte[] Header(params uint[] values){var b=new byte[values.Length*4];for(int i=0;i<values.Length;i++)BinaryPrimitives.WriteUInt32LittleEndian(b.AsSpan(i*4),values[i]);return b;}
    private async Task<Process> Ensure(NemoModelPack pack,CancellationToken token)
    {
        if(IsLoaded&&worker!=null&&loaded==pack.Id)return worker;
        Stop();if(!RuntimeAvailable)throw new InvalidOperationException("NeMo runtime unavailable.");
        await pack.VerifyAsync(token);
        await VoxPackage.VerifyFileAsync(NemoPackages.DetectorPath,NemoPackages.DetectorBytes,NemoPackages.DetectorSha,token);
        var info=new ProcessStartInfo(WorkerExe){UseShellExecute=false,CreateNoWindow=true,WorkingDirectory=DirectoryPath,RedirectStandardInput=true,RedirectStandardOutput=true,RedirectStandardError=true};
        info.Environment["ORT_DISABLE_TELEMETRY"]="1";
        foreach(var arg in new[]{pack.Path,pack.Family,NemoPackages.DetectorPath})info.ArgumentList.Add(arg);
        var started=Process.Start(info)??throw new IOException("Unable to start NeMo worker.");
        worker=started;_=Discard(started.StandardError.BaseStream);
        using var reg=token.Register(()=>Abort(started));
        try{
            byte[] handshake=new byte[4];await started.StandardOutput.BaseStream.ReadExactlyAsync(handshake,token);
            if(BinaryPrimitives.ReadUInt32LittleEndian(handshake)!=Ready)throw new InvalidDataException("NeMo model initialization failed.");
            token.ThrowIfCancellationRequested();loaded=pack.Id;return started;
        }catch{Stop();token.ThrowIfCancellationRequested();throw;}
    }
    // Compare at most twelve tokens on either side of a forced PCM cut.
    // Punctuation at sentence edges may change between decodes, but signs,
    // units and internal punctuation are evidence (e.g. −5, 5%, 1.2, A-12).
    private static readonly Regex TailToken=new(@"\S+",RegexOptions.RightToLeft);
    private static readonly Regex HeadToken=new(@"\S+");
    private const string SentenceEdges=".,!?;:…。、！？«»“”„()[]{}\"";
    private static string Key(Match token) => token.ValueSpan.TrimStart("«“„([{\"").TrimEnd(SentenceEdges).ToString()
        .Normalize(NormalizationForm.FormC).ToLowerInvariant();

    private static IEnumerable<Match> Edge(Regex regex,string input,int limit)
    {
        // MatchCollection.Count scans the entire utterance. Don't request
        // the size of the collection for a bounded comparison.
        for(var match=regex.Match(input);match.Success;match=match.NextMatch()){
            yield return match;
            if(--limit==0)yield break;
        }
    }

    internal static string Append(string previous,string next,bool overlap)
    {
        string addition=NewWords(previous,next,overlap);
        if(string.IsNullOrWhiteSpace(previous))return addition;
        return addition.Length==0?previous:previous+" "+addition;
    }
    internal static string NewWords(string previous,string next,bool overlap)
    {
        if(string.IsNullOrWhiteSpace(previous)||!overlap)return next.Trim();
        if(string.IsNullOrWhiteSpace(next))return "";
        var left=Edge(TailToken,previous,12).Select(Key).Reverse().ToArray();
        var right=Edge(HeadToken,next,left.Length).ToArray();
        var keys=right.Select(Key).ToArray();
        for(int n=keys.Length;n>0;n--){
            if(!left.AsSpan(left.Length-n).SequenceEqual(keys.AsSpan(0,n)))continue;
            // Punctuation alone cannot establish a repeated word.
            if(!keys.Take(n).Any(k=>k.EnumerateRunes().Any(Rune.IsLetterOrDigit)))continue;
            return next[(right[n-1].Index+right[n-1].Length)..].Trim();
        }
        return next.Trim();
    }
    public async Task<string?> RecognizeAsync(NemoModelPack pack,float[] samples,string language,CancellationToken token)
    {
        if(!pack.Languages.Contains(language)||samples.Length<=0||samples.Length>WaveInput.MaximumSamples||
            samples.Any(x=>!float.IsFinite(x)||x< -1||x>1))throw new ArgumentException("Unsupported NeMo speech language/audio.");
        if(samples.All(x=>x==0)){token.ThrowIfCancellationRequested();return null;}
        byte[] raw=new byte[samples.Length*4];Buffer.BlockCopy(samples,0,raw,0,raw.Length);
        await operation.WaitAsync(token);
        try{
            ObjectDisposedException.ThrowIf(disposed,this);
            using var timeout=CancellationTokenSource.CreateLinkedTokenSource(token);timeout.CancelAfter(TimeSpan.FromMinutes(3));
            var p=await Ensure(pack,timeout.Token);using var cancel=timeout.Token.Register(()=>Abort(p));
            var input=p.StandardInput.BaseStream;var output=p.StandardOutput.BaseStream;
            await input.WriteAsync(Header(Request,(uint)samples.Length),timeout.Token);
            await input.WriteAsync(raw,timeout.Token);await input.FlushAsync(timeout.Token);
            int total=0,segments=0;var transcript=new RecordingTranscript();byte[] h=new byte[16];
            while(true){
                await output.ReadExactlyAsync(h,timeout.Token);
                uint kind=BinaryPrimitives.ReadUInt32LittleEndian(h),final=BinaryPrimitives.ReadUInt32LittleEndian(h.AsSpan(4)),
                    overlap=BinaryPrimitives.ReadUInt32LittleEndian(h.AsSpan(8)),length=BinaryPrimitives.ReadUInt32LittleEndian(h.AsSpan(12));
                if(kind!=Result||final>1||overlap>1||length>400000||(total+=checked((int)length))>400000)throw new InvalidDataException("Invalid NeMo response.");
                if(final==1){if(length!=0||overlap!=0||segments==0)throw new InvalidDataException("Invalid NeMo completion.");break;}
                if(++segments>9||segments==1&&overlap!=0)throw new InvalidDataException("Invalid NeMo segments.");
                byte[] block=new byte[length];await output.ReadExactlyAsync(block,timeout.Token);
                transcript.Add(StrictUtf8.GetString(block),overlap!=0);
            }
            timeout.Token.ThrowIfCancellationRequested();return transcript.Text.Length==0?null:transcript.Text;
        }catch{Stop();token.ThrowIfCancellationRequested();throw;}
        finally{operation.Release();}
    }
    internal async Task PreloadAsync(NemoModelPack pack,CancellationToken token)
    {
        await operation.WaitAsync(token);
        try{ObjectDisposedException.ThrowIf(disposed,this);await Ensure(pack,token);token.ThrowIfCancellationRequested();}
        finally{operation.Release();}
    }
    public async Task UnloadAsync(){await operation.WaitAsync();try{Stop();}finally{operation.Release();}}
    public void Dispose(){operation.Wait();try{if(!disposed){disposed=true;Stop();}}finally{operation.Release();}}
}
