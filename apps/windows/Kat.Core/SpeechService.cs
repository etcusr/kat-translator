using System.Buffers.Binary;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;

namespace Kat.Core;

public sealed record SpeechAudio(float[] Samples,int Rate);

/// <summary>Same pinned local voice model; its matched Sherpa/ORT runtime is
/// isolated in an owned standard-user process, not mixed with OCR's ORT DLL.</summary>
public sealed class SpeechService:IDisposable
{
    private static readonly UTF8Encoding StrictUtf8=new(false,true);
    private const uint Ready=0x4b535031,Request=0x4b535232,Response=0x4b535231;
    private static string WorkerDir=>Path.Combine(AppContext.BaseDirectory,"speech-worker");
    private static string WorkerExe=>Path.Combine(WorkerDir,"KatSpeechWorker.exe");
    private readonly SemaphoreSlim operation=new(1,1);
    private readonly SemaphoreSlim speakOperation=new(1,1);
    private Process? worker;
    private bool disposed;
    public static bool RuntimeAvailable=>File.Exists(WorkerExe)&&new[]{"sherpa-onnx-c-api.dll","onnxruntime.dll","onnxruntime_providers_shared.dll"}.All(x=>File.Exists(Path.Combine(WorkerDir,x)));
    public static bool ReadyFor(string language)=>RuntimeAvailable&&SpeechVoicePackage.Installed&&SpeechVoicePackage.Supports(language);
    public (long Working,long Peak,long Private)? WorkerMemory()
    {
        try{var p=worker;if(p==null||p.HasExited)return null;p.Refresh();return(p.WorkingSet64,p.PeakWorkingSet64,p.PrivateMemorySize64);}
        catch(InvalidOperationException){return null;}catch(System.ComponentModel.Win32Exception){return null;}
    }
    private void StopWorker()
    {
        var process=worker;worker=null;if(process==null)return;
        try{if(!process.HasExited){process.Kill();process.WaitForExit(3000);}}
        catch(InvalidOperationException){}catch(System.ComponentModel.Win32Exception){}
        finally{process.Dispose();}
    }
    private static void Abort(Process process){try{if(!process.HasExited)process.Kill();}catch(InvalidOperationException){}catch(System.ComponentModel.Win32Exception){}}
    private async Task<Process> EnsureWorker(CancellationToken token)
    {
        if(worker!=null&&!worker.HasExited)return worker;
        StopWorker();
        if(!RuntimeAvailable)throw new InvalidOperationException("Local speech runtime unavailable.");
        await SpeechVoicePackage.VerifyAsync(token);
        var info=new ProcessStartInfo(WorkerExe){UseShellExecute=false,WorkingDirectory=WorkerDir,CreateNoWindow=true,
            RedirectStandardInput=true,RedirectStandardOutput=true,RedirectStandardError=true};
        info.ArgumentList.Add(SpeechVoicePackage.InstalledPath);
        info.Environment["ORT_DISABLE_TELEMETRY"]="1";
        var started=Process.Start(info)??throw new IOException("Could not start local voice worker.");
        worker=started;
        // Never preserve native engine logs, which could include input.
        _=DiscardAsync(started.StandardError.BaseStream);
        using var reg=token.Register(()=>Abort(started));
        try
        {
            byte[] handshake=new byte[4];await started.StandardOutput.BaseStream.ReadExactlyAsync(handshake,token);
            if(BinaryPrimitives.ReadUInt32LittleEndian(handshake)!=Ready)throw new IOException("Voice worker initialization failed.");
            return started;
        }
        catch{StopWorker();token.ThrowIfCancellationRequested();throw;}
    }
    public async Task VerifyRuntimeAsync(CancellationToken token)
    {
        await operation.WaitAsync(token);
        try{
            ObjectDisposedException.ThrowIf(disposed,this);
            using var timeout=CancellationTokenSource.CreateLinkedTokenSource(token);
            timeout.CancelAfter(TimeSpan.FromMinutes(2));
            await EnsureWorker(timeout.Token);
        }finally{StopWorker();operation.Release();}
    }
    private static async Task DiscardAsync(Stream stream)
    {try{await stream.CopyToAsync(Stream.Null);}catch(IOException){}catch(ObjectDisposedException){}}
    internal async Task<SpeechAudio> SynthesizeAsync(string text,string language,double speed,CancellationToken token)
    {
        if(!SpeechVoicePackage.Supports(language)||string.IsNullOrWhiteSpace(text)||text.Contains('\0')||!double.IsFinite(speed)||speed is <0.75 or >1.5)
            throw new ArgumentException("Unsupported voice language, text or speed.");
        byte[] source=StrictUtf8.GetBytes(text),code=StrictUtf8.GetBytes(language);
        if(source.Length>8192)throw new InvalidDataException("Voice input exceeds supported length.");
        await operation.WaitAsync(token);
        try
        {
            ObjectDisposedException.ThrowIf(disposed,this);
            using var deadline=CancellationTokenSource.CreateLinkedTokenSource(token);deadline.CancelAfter(TimeSpan.FromMinutes(3));
            var p=await EnsureWorker(deadline.Token);
            using var cancel=deadline.Token.Register(()=>Abort(p));
            var head=new byte[16];
            BinaryPrimitives.WriteUInt32LittleEndian(head,Request);
            BinaryPrimitives.WriteUInt32LittleEndian(head.AsSpan(4),(uint)source.Length);
            BinaryPrimitives.WriteUInt32LittleEndian(head.AsSpan(8),(uint)code.Length);
            BinaryPrimitives.WriteUInt32LittleEndian(head.AsSpan(12),(uint)Math.Round(speed*1000));
            Stream input=p.StandardInput.BaseStream,output=p.StandardOutput.BaseStream;
            await input.WriteAsync(head,deadline.Token);await input.WriteAsync(source,deadline.Token);await input.WriteAsync(code,deadline.Token);
            await input.FlushAsync(deadline.Token);
            var result=new byte[12];await output.ReadExactlyAsync(result,deadline.Token);
            uint magic=BinaryPrimitives.ReadUInt32LittleEndian(result),count=BinaryPrimitives.ReadUInt32LittleEndian(result.AsSpan(4)),rate=BinaryPrimitives.ReadUInt32LittleEndian(result.AsSpan(8));
            if(magic!=Response||rate is <8000 or >48000||count==0||count>rate*120)
                throw new InvalidDataException("Local voice output incomplete or invalid.");
            var samples=await ReadSamplesAsync(output,(int)count,deadline.Token);
            deadline.Token.ThrowIfCancellationRequested();return new(samples,(int)rate);
        }
        catch{StopWorker();token.ThrowIfCancellationRequested();throw;}
        finally{operation.Release();}
    }
    // Keep only the final PCM and a small transfer buffer. A full-size
    // temporary copy would cost another 22 MiB for a 120 s, 48 kHz response.
    internal static async Task<float[]> ReadSamplesAsync(Stream output,int count,CancellationToken token)
    {
        int length=checked(count*sizeof(float));
        byte[] buffer=new byte[Math.Min(length,64*1024)];
        float[] samples=new float[count];
        for(int offset=0;offset<length;offset+=buffer.Length)
        {
            token.ThrowIfCancellationRequested();
            int size=Math.Min(buffer.Length,length-offset);
            await output.ReadExactlyAsync(buffer.AsMemory(0,size),token);
            Buffer.BlockCopy(buffer,0,samples,offset,size);
        }
        foreach(float sample in samples)
            if(!float.IsFinite(sample)||sample is < -1 or >1)throw new InvalidDataException("Invalid local voice samples.");
        return samples;
    }
    // Actual Windows Supertonic long English regressions were independently
    // observed with two recognizers. The tested word-boundary 48-character cap
    // restores complete article content while starting speech sooner. Keep
    // other languages on their existing route pending equivalent validation.
    internal static IEnumerable<string> Parts(string text,string language,CancellationToken token=default)
    {
        token.ThrowIfCancellationRequested();
        foreach(string value in Regex.Split(text,@"[\r\n\u0085\u2028\u2029]+"))
        {
            token.ThrowIfCancellationRequested();
            string item=value.Trim();if(item.Length==0)continue;
            bool fits=item.Length<=750&&StrictUtf8.GetByteCount(item)<=8192;
            if(fits&&(language!="en"||item.Length<=48)){yield return item;continue;}
            var split=VoxTranslator.Split(item);
            // Preserve a whole indivisible word/number/URL instead of cutting
            // it mid-token; the pre-existing hard input bounds still apply.
            if(split==null&&fits){yield return item;continue;}
            if(split==null||language=="en"&&split.Value.left+split.Value.separator+split.Value.right!=item)
                throw new InvalidDataException("Voice text segment is too long. Split it into shorter phrases.");
            foreach(string part in Parts(split.Value.left,language,token))yield return part;
            foreach(string part in Parts(split.Value.right,language,token))yield return part;
        }
    }
    public async Task SpeakAsync(string text,string language,double speed,Func<SpeechAudio,CancellationToken,Task> playback,CancellationToken token)
    {
        token.ThrowIfCancellationRequested();
        if(!ReadyFor(language))throw new InvalidOperationException("Install the verified offline voice for this language.");
        // Validate the entire text before starting the first phrase.
        if(text.Length>100_000||string.IsNullOrWhiteSpace(text)||text.Contains('\0'))throw new InvalidDataException("No supported voice text.");
        await speakOperation.WaitAsync(token);
        try{
            var parts=await Task.Run(()=>Parts(text,language,token).ToArray(),token);
            await PlayPartsAsync(parts,(part,ct)=>SynthesizeAsync(part,language,speed,ct),playback,token);
        }finally{speakOperation.Release();}
    }

    // One synthesis in flight at most, even while playback is paused. The
    // playback callback stays on the caller's context for the desktop controls.
    internal static async Task PlayPartsAsync(IReadOnlyList<string> parts,
        Func<string,CancellationToken,Task<SpeechAudio>> synthesize,
        Func<SpeechAudio,CancellationToken,Task> playback,CancellationToken token)
    {
        if(parts.Count==0)throw new InvalidDataException("No supported voice text.");
        using var pending=CancellationTokenSource.CreateLinkedTokenSource(token);
        Task<SpeechAudio> Begin(string part)=>Task.Run(()=>synthesize(part,pending.Token),pending.Token);
        var audio=await Begin(parts[0]);
        for(int i=0;i<parts.Count;i++)
        {
            token.ThrowIfCancellationRequested();
            var playing=playback(audio,token);
            if(i+1==parts.Count||playing.IsFaulted||playing.IsCanceled)
            {
                await playing;
                token.ThrowIfCancellationRequested();
                return;
            }
            var next=Begin(parts[i+1]);
            try{await playing;token.ThrowIfCancellationRequested();}
            catch
            {
                // A failed device must not leave the worker busy on the next
                // phrase, or replace the original playback error with its own.
                pending.Cancel();
                try{await next;}catch{ /* observe any concurrent synthesis failure */ }
                throw;
            }
            audio=await next;
        }
    }
    public async Task UnloadAsync()
    {
        await operation.WaitAsync();
        try{StopWorker();}
        finally{operation.Release();}
    }
    public void Dispose()
    {
        operation.Wait();try{if(!disposed){disposed=true;StopWorker();}}
        finally{operation.Release();}
    }
}
