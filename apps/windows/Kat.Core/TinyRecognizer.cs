using System.Buffers.Binary;
using System.Diagnostics;
using System.Text;
using System.Text.Json;

namespace Kat.Core;

/// Own one local TinyASR worker and exact verified model. Native inference has
/// no cancellation callback; cancellation stops only this owned process and
/// discards all partial JSON words, then the next explicit request reloads.
public sealed class TinyRecognizer:IDisposable
{
    private const uint Hello=0x4b544931,Ready=0x4b544f31,Request=0x4b545232,Result=0x4b545231;
    private static readonly UTF8Encoding StrictUtf8=new(false,true);
    private static string WorkerDir=>Path.Combine(AppContext.BaseDirectory,"tiny-asr-worker");
    private static string WorkerExe=>Path.Combine(WorkerDir,"KatTinyWorker.exe");
    private readonly SemaphoreSlim operation=new(1,1);
    private Process? worker;
    private string? loaded;
    private bool disposed;
    public static bool RuntimeAvailable=>File.Exists(WorkerExe)&&File.Exists(TinyPackages.DetectorPath);
    public string? LoadedId=>IsLoaded?loaded:null;
    public bool IsLoaded{get{try{return loaded!=null&&worker is {HasExited:false};}catch(InvalidOperationException){return false;}}}
    public (long Working,long Peak,long Private)? WorkerMemory()
    {
        try{var p=worker;if(p==null||p.HasExited)return null;p.Refresh();return(p.WorkingSet64,p.PeakWorkingSet64,p.PrivateMemorySize64);}
        catch(InvalidOperationException){return null;}catch(System.ComponentModel.Win32Exception){return null;}
    }
    private static void Abort(Process p){try{if(!p.HasExited)p.Kill();}catch(InvalidOperationException){}catch(System.ComponentModel.Win32Exception){}}
    private void Stop()
    {
        var p=worker;worker=null;loaded=null;if(p==null)return;
        try{Abort(p);p.WaitForExit(3000);}catch(InvalidOperationException){}finally{p.Dispose();}
    }
    private static async Task Discard(Stream stream){try{await stream.CopyToAsync(Stream.Null);}catch(IOException){}catch(ObjectDisposedException){}}
    private static byte[] Header(params uint[] values)
    {
        var bytes=new byte[values.Length*4];for(int i=0;i<values.Length;i++)BinaryPrimitives.WriteUInt32LittleEndian(bytes.AsSpan(i*4),values[i]);return bytes;
    }
    private async Task<Process> Ensure(TinyModelPack pack,CancellationToken token)
    {
        if(worker!=null&&!worker.HasExited&&loaded==pack.Id)return worker;
        Stop();if(!RuntimeAvailable)throw new InvalidOperationException("TinyASR runtime unavailable.");
        var asr=await pack.ExpandedAsync(token);var vad=await TinyPackages.DetectorAsync(token);
        var info=new ProcessStartInfo(WorkerExe){UseShellExecute=false,WorkingDirectory=WorkerDir,CreateNoWindow=true,RedirectStandardInput=true,RedirectStandardOutput=true,RedirectStandardError=true};
        var started=Process.Start(info)??throw new IOException("Unable to start TinyASR worker.");
        worker=started;_=Discard(started.StandardError.BaseStream);
        using var reg=token.Register(()=>Abort(started));
        try{
            var input=started.StandardInput.BaseStream;var output=started.StandardOutput.BaseStream;
            await input.WriteAsync(Header(Hello,(uint)asr.Length,(uint)vad.Length),token);
            await input.WriteAsync(asr,token);await input.WriteAsync(vad,token);await input.FlushAsync(token);
            byte[] handshake=new byte[4];await output.ReadExactlyAsync(handshake,token);
            if(BinaryPrimitives.ReadUInt32LittleEndian(handshake)!=Ready)throw new InvalidDataException("TinyASR ABI init failed.");
            token.ThrowIfCancellationRequested();loaded=pack.Id;return started;
        }catch{Stop();token.ThrowIfCancellationRequested();throw;}
    }
    public async Task<string?> RecognizeAsync(TinyModelPack pack,float[] samples,string language,CancellationToken token)
    {
        await operation.WaitAsync(token).ConfigureAwait(false);
        try{return await Task.Run(()=>RecognizeCore(pack,samples,language,token),token).ConfigureAwait(false);}
        finally{operation.Release();}
    }
    private async Task<string?> RecognizeCore(TinyModelPack pack,float[] samples,string language,CancellationToken token)
    {
        if(!pack.Languages.Contains(language))throw new ArgumentException("Unsupported speech language.");
        bool compact=pack.Slug=="en-ru-uk"&&language=="en";
        var pcm=new RecognitionPcm(samples,token,tiny:true,compactEnglish:compact);
        if(pcm.Silent)return null;
        byte[] code=StrictUtf8.GetBytes(pack.Decoder(language));
        try{
            ObjectDisposedException.ThrowIf(disposed,this);
            using var timeout=CancellationTokenSource.CreateLinkedTokenSource(token);timeout.CancelAfter(TimeSpan.FromMinutes(3));
            var p=await Ensure(pack,timeout.Token);using var cancel=timeout.Token.Register(()=>Abort(p));
            var input=p.StandardInput.BaseStream;var output=p.StandardOutput.BaseStream;
            await input.WriteAsync(Header(Request,(uint)code.Length,(uint)pcm.Count,compact?3u:4u),timeout.Token);
            await input.WriteAsync(code,timeout.Token);pcm.Write(input,timeout.Token);await input.FlushAsync(timeout.Token);
            var text=new StringBuilder();int total=0;var h=new byte[8];
            while(true)
            {
                await output.ReadExactlyAsync(h,timeout.Token);
                uint kind=BinaryPrimitives.ReadUInt32LittleEndian(h),length=BinaryPrimitives.ReadUInt32LittleEndian(h.AsSpan(4));
                if(kind!=Result||length>1024*1024||(total+=checked((int)length))>4*1024*1024)throw new InvalidDataException("Invalid TinyASR response bounds.");
                if(length==0)break;
                byte[] block=new byte[length];await output.ReadExactlyAsync(block,timeout.Token);
                using var doc=JsonDocument.Parse(StrictUtf8.GetString(block),new JsonDocumentOptions{MaxDepth=8});
                if(doc.RootElement.ValueKind!=JsonValueKind.Array)throw new InvalidDataException("Invalid TinyASR response.");
                foreach(var word in doc.RootElement.EnumerateArray())
                {
                    if(!word.TryGetProperty("text",out var value)||value.ValueKind!=JsonValueKind.String)throw new InvalidDataException("Invalid TinyASR word.");
                    bool join=word.TryGetProperty("join",out var j)&&j.ValueKind==JsonValueKind.True;
                    if(text.Length!=0&&!join)text.Append(' ');text.Append(value.GetString());
                    if(text.Length>100_000)throw new InvalidDataException("TinyASR text limit exceeded.");
                }
            }
            timeout.Token.ThrowIfCancellationRequested();string result=text.ToString().Trim();return result.Length==0?null:result;
        }catch{Stop();token.ThrowIfCancellationRequested();throw;}
    }
    internal async Task PreloadAsync(TinyModelPack pack,CancellationToken token)
    {
        await operation.WaitAsync(token).ConfigureAwait(false);
        try{
            ObjectDisposedException.ThrowIf(disposed,this);
            await Task.Run(()=>Ensure(pack,token),token).ConfigureAwait(false);
            token.ThrowIfCancellationRequested();
        }finally{operation.Release();}
    }
    public async Task UnloadAsync()
    {
        await operation.WaitAsync().ConfigureAwait(false);
        try{if(worker!=null)await Task.Run(Stop).ConfigureAwait(false);}
        finally{operation.Release();}
    }
    public void Dispose(){operation.Wait();try{if(!disposed){disposed=true;Stop();}}finally{operation.Release();}}
}
