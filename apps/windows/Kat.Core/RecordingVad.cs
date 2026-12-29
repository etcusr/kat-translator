using System.Buffers;
using System.Buffers.Binary;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Threading.Channels;

namespace Kat.Core;

/// Same exact 512-frame Silero speech decisions and silence timeout as Mac.
/// Quiet boundaries are only for partitioning a long continuous clip; words
/// separated by a pause must never be treated as repeated overlap.
internal sealed class RecordingSilence(int seconds)
{
    internal const int FrameSize=512;
    private const int MinimumPause=11;
    private readonly int limit=checked(Math.Clamp(seconds,1,30)*16000);
    private int frames,quietFrames;
    internal bool HeardSpeech{get;private set;}
    internal bool Stopped{get;private set;}
    internal List<int> Boundaries{get;}=[];
    internal bool Observe(bool speech)
    {
        if(Stopped)return true;
        frames++;
        if(speech)
        {
            if(HeardSpeech&&quietFrames>=MinimumPause)Boundaries.Add((frames-1)*FrameSize-quietFrames*FrameSize/2);
            HeardSpeech=true;quietFrames=0;
        }else quietFrames++;
        if(quietFrames*FrameSize>=limit)Stopped=true;
        return Stopped;
    }
}

// WASAPI owns a packet only during its callback. Transfer the exact sample
// range to the reader, even when the rented array is larger. All returned
// arrays are cleared, including rejected packets and abandoned queue entries.
internal sealed class RecordingPackets(ArrayPool<float> pool)
{
    private readonly Channel<ArraySegment<float>> queue=Channel.CreateBounded<ArraySegment<float>>(
        new BoundedChannelOptions(256){SingleReader=true,SingleWriter=true,FullMode=BoundedChannelFullMode.Wait});
    internal ChannelReader<ArraySegment<float>> Reader=>queue.Reader;
    internal bool TryWrite(float[] samples)=>Copy(0,samples.Length,samples);
    internal bool TryWrite(nint data,int count)=>Copy(data,count,null);
    private bool Copy(nint data,int count,float[]? source)
    {
        if(count is <=0 or >32000||data==0&&source==null)return false;
        var buffer=pool.Rent(count);
        bool queued=false;
        try{
            if(source==null)Marshal.Copy(data,buffer,0,count);
            else source.CopyTo(buffer,0);
            queued=queue.Writer.TryWrite(new(buffer,0,count));
            return queued;
        }finally{if(!queued)pool.Return(buffer,clearArray:true);}
    }
    internal void Complete()=>queue.Writer.TryComplete();
    internal void Release(ArraySegment<float> packet)=>pool.Return(packet.Array!,clearArray:true);
    // Called after the consumer has finished, never concurrently with it.
    internal void Drain(){while(Reader.TryRead(out var packet))Release(packet);}
}

/// A bounded local worker queue avoids blocking the real WASAPI callback on
/// inference. Overrun/worker death aborts rather than silently accepting
/// a recording with an untrustworthy silence decision.
internal sealed class RecordingVad:IAsyncDisposable
{
    private readonly Process process;
    private readonly CancellationTokenSource lifetime;
    private readonly RecordingPackets queue=new(ArrayPool<float>.Shared);
    private readonly RecordingSilence monitor;
    internal Action<float[],bool>? ObserveFrame {get;set;}
    private Task? loop;
    private int stopped,failed;
    internal bool Stopped=>Volatile.Read(ref stopped)!=0;
    internal bool Failed=>Volatile.Read(ref failed)!=0;
    internal bool HeardSpeech=>monitor.HeardSpeech;
    internal IReadOnlyList<int> Boundaries=>monitor.Boundaries;
    private RecordingVad(Process process,CancellationTokenSource lifetime,int seconds){this.process=process;this.lifetime=lifetime;monitor=new(seconds);}
    private static void Abort(Process p){try{if(!p.HasExited)p.Kill();}catch(InvalidOperationException){}catch(System.ComponentModel.Win32Exception){}}
    // Keep verification, process startup and all VAD pipe traffic off the
    // window dispatcher. LiveVoice marshals the preview separately.
    internal static Task<RecordingVad> StartAsync(int seconds,CancellationToken token)
        =>Task.Run(()=>OpenAsync(seconds,token),token);
    private static async Task<RecordingVad> OpenAsync(int seconds,CancellationToken token)
    {
        await VoxPackage.VerifyFileAsync(NemoPackages.DetectorPath,NemoPackages.DetectorBytes,NemoPackages.DetectorSha,token).ConfigureAwait(false);
        string directory=Path.Combine(AppContext.BaseDirectory,"speech-worker");
        var launch=new ProcessStartInfo(Path.Combine(directory,"KatRecognitionWorker.exe")){UseShellExecute=false,CreateNoWindow=true,WorkingDirectory=directory,RedirectStandardInput=true,RedirectStandardOutput=true,RedirectStandardError=true};
        launch.Environment["ORT_DISABLE_TELEMETRY"]="1";launch.ArgumentList.Add("--recording-vad");launch.ArgumentList.Add(NemoPackages.DetectorPath);
        var lifetime=CancellationTokenSource.CreateLinkedTokenSource(token);
        Process? p=null;
        try{
            p=Process.Start(launch)??throw new IOException("Unable to start recording VAD.");
            _=Drain(p.StandardError.BaseStream,lifetime.Token);
            using var timeout=CancellationTokenSource.CreateLinkedTokenSource(lifetime.Token);timeout.CancelAfter(TimeSpan.FromSeconds(15));
            using var cancel=timeout.Token.Register(()=>Abort(p));
            var h=new byte[4];await p.StandardOutput.BaseStream.ReadExactlyAsync(h,timeout.Token).ConfigureAwait(false);
            if(BinaryPrimitives.ReadUInt32LittleEndian(h)!=0x4b564431)throw new InvalidDataException("Recording VAD handshake failed.");
            timeout.Token.ThrowIfCancellationRequested();
            var worker=new RecordingVad(p,lifetime,seconds);worker.loop=worker.Run();return worker;
        }catch{if(p!=null){Abort(p);p.Dispose();}lifetime.Dispose();token.ThrowIfCancellationRequested();throw;}
    }
    private static async Task Drain(Stream stream,CancellationToken token){try{await stream.CopyToAsync(Stream.Null,token).ConfigureAwait(false);}catch(IOException){}catch(OperationCanceledException){}catch(ObjectDisposedException){}}
    private void Fail(){Interlocked.Exchange(ref failed,1);queue.Complete();}
    internal void Append(nint data,int count)
    {
        // Never propagate a managed exception across the native callback.
        try{if(!Stopped&&!Failed&&!queue.TryWrite(data,count))Fail();}
        catch{Fail();}
    }
    internal void Append(float[] samples)
    {
        if(!Stopped&&!Failed&&!queue.TryWrite(samples))Fail();
    }
    private async Task Run()
    {
        try{
            var input=process.StandardInput.BaseStream;var output=process.StandardOutput.BaseStream;
            float[] frame=new float[RecordingSilence.FrameSize];byte[] payload=new byte[frame.Length*4],answer=new byte[4];int used=0;
            // One outstanding request at a time. Disarm the deadline while
            // waiting for microphone input. A late reply cannot be reused.
            using var timeout=CancellationTokenSource.CreateLinkedTokenSource(lifetime.Token);
            using var abort=timeout.Token.Register(()=>Abort(process));
            await foreach(var packet in queue.Reader.ReadAllAsync(timeout.Token)){
                try{
                    for(int offset=0;offset<packet.Count;){
                        int take=Math.Min(frame.Length-used,packet.Count-offset);
                        Array.Copy(packet.Array!,packet.Offset+offset,frame,used,take);used+=take;offset+=take;
                        if(used<frame.Length)continue;
                        Buffer.BlockCopy(frame,0,payload,0,payload.Length);used=0;
                        timeout.CancelAfter(TimeSpan.FromSeconds(3));
                        await input.WriteAsync(payload,timeout.Token);await input.FlushAsync(timeout.Token);await output.ReadExactlyAsync(answer,timeout.Token);
                        timeout.CancelAfter(Timeout.Infinite);
                        timeout.Token.ThrowIfCancellationRequested();
                        uint speech=BinaryPrimitives.ReadUInt32LittleEndian(answer);if(speech>1)throw new InvalidDataException("Invalid recording VAD response.");
                        ObserveFrame?.Invoke(frame,speech!=0);
                        if(monitor.Observe(speech!=0)){Interlocked.Exchange(ref stopped,1);return;}
                    }
                }finally{queue.Release(packet);}
            }
        }catch(OperationCanceledException) when(lifetime.IsCancellationRequested){}
        catch(Exception){Interlocked.Exchange(ref failed,1);}
    }
    internal async Task Complete()
    {
        queue.Complete();
        if(loop==null)return;
        try{await loop.WaitAsync(TimeSpan.FromSeconds(4)).ConfigureAwait(false);}
        catch(TimeoutException){Interlocked.Exchange(ref failed,1);lifetime.Cancel();}
    }
    public async ValueTask DisposeAsync()
    {
        queue.Complete();lifetime.Cancel();Abort(process);
        try{if(loop!=null)await loop.ConfigureAwait(false);}
        catch(OperationCanceledException){}
        finally{queue.Drain();process.Dispose();lifetime.Dispose();}
    }
}
