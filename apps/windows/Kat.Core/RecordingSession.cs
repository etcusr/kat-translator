using System.Runtime.InteropServices;
using System.Runtime.CompilerServices;
[assembly: InternalsVisibleTo("Kat.UiSmoke")]
[assembly: InternalsVisibleTo("Kat.Smoke")]

namespace Kat.Core;

public record CapturedSpeech(float[] Samples, bool ReachedLimit,bool SilenceStopped=false,IReadOnlyList<int>? QuietBoundaries=null);

/// <summary>One explicit recording lifecycle. Stop keeps completed audio, cancellation discards it.
/// No background capture or storage; default device opened only by actual Start.</summary>
public sealed class RecordingSession
{
    private readonly Func<Func<int>, Action, CapturedSpeech?>? capture;
    internal Action<float[],bool>? ObserveFrame {get;set;}
    private int stop;
    private int begun;
    private readonly int limitSeconds;
    private readonly int silenceSeconds;
    public const int MaximumSamples=1800*16000;
    private readonly Func<long> clock;

    public RecordingSession(int limitSeconds=600,int silenceSeconds=4) : this(null,limitSeconds,silenceSeconds:silenceSeconds) {}
    internal RecordingSession(Func<Func<int>,Action,CapturedSpeech?>? capture,int limitSeconds=120,Func<long>? clock=null,int silenceSeconds=4)
    {
        if(limitSeconds!=30&&(limitSeconds<60||limitSeconds>1800||limitSeconds%60!=0))throw new ArgumentOutOfRangeException(nameof(limitSeconds));
        this.capture=capture;this.limitSeconds=limitSeconds;this.silenceSeconds=Math.Clamp(silenceSeconds,1,30);this.clock=clock??System.Diagnostics.Stopwatch.GetTimestamp;
    }
    public void RequestStop() => Interlocked.Exchange(ref stop,1);

    public async Task<CapturedSpeech?> StartAsync(Action started, CancellationToken token)
    {
        if (Interlocked.Exchange(ref begun,1)!=0) throw new InvalidOperationException("Recording session already used.");
        token.ThrowIfCancellationRequested();
        if(Volatile.Read(ref stop)!=0)return null; // release before endpoint preparation
        await using var vad=capture==null?await RecordingVad.StartAsync(silenceSeconds,token).ConfigureAwait(false):null;
        if(vad!=null)vad.ObserveFrame=ObserveFrame;
        long opened=0;bool openedDevice=false,limitReached=false;
        int Control(){
            if(token.IsCancellationRequested||vad?.Failed==true)return 2;
            if(Volatile.Read(ref stop)!=0||vad?.Stopped==true)return 1;
            // Start measuring only after the actual input endpoint is open.
            if(openedDevice&&clock()-opened>=limitSeconds*System.Diagnostics.Stopwatch.Frequency){limitReached=true;return 1;}
            return 0;
        }
        void Started(){if(!token.IsCancellationRequested){opened=clock();openedDevice=true;started();}}
        // Validate on the capture thread. Stop may return 28.8 million
        // samples and must not run a linear scan on the window's dispatcher.
        var result=await Task.Run(()=>{
            var clip=capture==null?NativeCapture(Control,Started,vad!,limitSeconds,token):capture(Control,Started);
            token.ThrowIfCancellationRequested();
            if(clip!=null){
                var samples=clip.Samples;
                if(samples.Length is <=0 or >MaximumSamples)throw new InvalidDataException("Invalid recorded audio.");
                for(int i=0;i<samples.Length;i++){
                    if((i&16383)==0)token.ThrowIfCancellationRequested();
                    if(!float.IsFinite(samples[i])||samples[i] is < -1 or > 1)
                        throw new InvalidDataException("Invalid recorded audio.");
                }
            }
            return clip;
        },token).ConfigureAwait(false);
        if(vad!=null){
            await vad.Complete().ConfigureAwait(false);token.ThrowIfCancellationRequested();
            if(vad.Failed)throw new IOException("Recording speech activity detector unavailable. No audio saved.");
            if(!vad.HeardSpeech)return null;
            if(result!=null)result=result with{SilenceStopped=vad.Stopped,QuietBoundaries=vad.Boundaries.ToArray()};
        }
        token.ThrowIfCancellationRequested();
        return result!=null&&limitReached?result with{ReachedLimit=true}:result;
    }

    private const string Dll = "KatWhisperRuntime";
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate int Control(nint user);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate void Started(nint user);
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)] private delegate void Frames(nint user,nint pcm,int count);
    [DllImport(Dll, CallingConvention=CallingConvention.Cdecl, ExactSpelling=true)]
    private static extern int kat_capture_default_ex(Control control, Started started,Frames frames,nint user,int seconds,out nint pcm,out int count);
    [DllImport(Dll, CallingConvention=CallingConvention.Cdecl, ExactSpelling=true)]
    private static extern void kat_media_release(nint pcm);

    private static CapturedSpeech? NativeCapture(Func<int> control,Action started,RecordingVad vad,int seconds,CancellationToken token)
    {
        // Privacy check before the native call as well as native's first check.
        if (control()!=0) return null;
        Control check=_ => control();
        Started signal=_ => { try { started(); } catch { } };
        Frames observed=(_,data,count)=>vad.Append(data,count);
        nint output=0;
        try {
            int status=kat_capture_default_ex(check,signal,observed,0,seconds,out output,out int count);
            GC.KeepAlive(check);GC.KeepAlive(signal);GC.KeepAlive(observed);
            if (control()==2 || status==2) return null;
            if (status==3) return null;
            if (status==4) throw new UnauthorizedAccessException("Windows microphone access denied.");
            if (status is not (0 or 6) || output==0 || count<=0 || count>MaximumSamples)
                throw new InvalidOperationException("Default Windows input unavailable or recording interrupted.");
            float[] data=GC.AllocateUninitializedArray<float>(count);
            const int block=64*1024;
            for(int offset=0;offset<count;offset+=block){
                token.ThrowIfCancellationRequested();
                Marshal.Copy(output+offset*sizeof(float),data,offset,Math.Min(block,count-offset));
            }
            return new CapturedSpeech(data,status==6);
        } finally { if (output!=0) kat_media_release(output); }
    }
}
