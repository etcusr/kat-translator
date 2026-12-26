using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;

namespace Kat.Desktop;

/// One owned playback. UI requests are distinct from successfully applied native
/// state, supported rates are reported by the selected decoder, not guessed.
internal sealed class HistoryPlaybackControl(Action changed,int initialRate=0)
{
    internal static readonly string[] RateLabels=["1×","1.25×","1.5×","2×"];
    internal record struct Snapshot(bool Ready,uint Capabilities,bool Paused,int Rate,bool WantPaused,int WantRate)
    {
        internal bool Pending=>Paused!=WantPaused||Rate!=WantRate;
        internal bool CanPause=>Ready&&(Paused||(Capabilities&16)!=0);
        internal bool CanRate=>Ready&&(Capabilities&15u)!=0;
    }
    private readonly object gate=new();
    private Snapshot current=new(false,0,false,0,false,Math.Clamp(initialRate,0,3));
    internal Snapshot State{get{lock(gate)return current;}}
    internal bool RequestPause()
    {
        lock(gate){if(!current.CanPause||current.Pending)return false;current=current with{WantPaused=!current.Paused};}
        changed();return true;
    }
    internal bool RequestRate(int rate)
    {
        lock(gate){
            if(!current.Ready||rate is <0 or >3||(current.Capabilities&(1u<<rate))==0||current.WantRate==rate)return false;
            current=current with{WantRate=rate};
        }
        changed();return true;
    }
    internal void Update(uint caps,bool paused,int rate)
    {
        bool updated;
        lock(gate){
            var next=current with{Ready=true,Capabilities=caps,Paused=paused,Rate=rate};
            updated=next!=current;current=next;
        }
        if(updated)changed();
    }
}

internal static class NativeHistoryPlayback
{
    private const string Library="KatPlaybackRuntime.dll";
    private const DllImportSearchPath Paths=DllImportSearchPath.ApplicationDirectory|DllImportSearchPath.System32;
    [DllImport(Library,CallingConvention=CallingConvention.Cdecl),DefaultDllImportSearchPaths(Paths)]
    private static extern uint KatPlaybackVersion();
    [DllImport(Library,CallingConvention=CallingConvention.Cdecl),DefaultDllImportSearchPaths(Paths)]
    private static extern int KatPlaybackOpen([In]byte[] bytes,uint size,out nint owner);
    [DllImport(Library,CallingConvention=CallingConvention.Cdecl),DefaultDllImportSearchPaths(Paths)]
    private static extern int KatPlaybackStatus(nint owner,out int state,out uint caps,out long position);
    [DllImport(Library,CallingConvention=CallingConvention.Cdecl),DefaultDllImportSearchPaths(Paths)]
    private static extern int KatPlaybackPlay(nint owner,int play);
    [DllImport(Library,CallingConvention=CallingConvention.Cdecl),DefaultDllImportSearchPaths(Paths)]
    private static extern int KatPlaybackRate(nint owner,int rate);
    [DllImport(Library,CallingConvention=CallingConvention.Cdecl),DefaultDllImportSearchPaths(Paths)]
    private static extern void KatPlaybackClose(nint owner);

    private static readonly Lazy<bool> Present=new(()=>{
        try{return KatPlaybackVersion()==1;}catch(DllNotFoundException){return false;}catch(EntryPointNotFoundException){return false;}catch(BadImageFormatException){return false;}
    });
    internal static bool Available=>Present.Value;
    internal static Task Play(byte[] bytes,HistoryPlaybackControl control,CancellationToken cancel)=>
        Task.Run(()=>{
            try{Run(bytes,control,cancel);}
            catch(OperationCanceledException) when(cancel.IsCancellationRequested){throw;}
            catch(Exception e) when(e is IOException or TimeoutException or ExternalException or InvalidOperationException or ArgumentException or DllNotFoundException or EntryPointNotFoundException or BadImageFormatException){
                throw new RetainedPlaybackUnavailableException(e);
            }
        },cancel);
    private static void Check(int result){if(result<0)Marshal.ThrowExceptionForHR(result);}
    private static void Run(byte[] bytes,HistoryPlaybackControl control,CancellationToken cancel)
    {
        cancel.ThrowIfCancellationRequested();
        // Keep the entire COM lifetime on a single MTA thread. No application
        // UI/worker callback may call the native MediaPlayer directly.
        Check(KatPlaybackOpen(bytes,(uint)bytes.Length,out var owner));
        if(owner==0)throw new IOException("Could not open retained playback.");
        try{
            int state;uint caps;long position;
            var opening=Stopwatch.StartNew();
            do{
                cancel.ThrowIfCancellationRequested();Check(KatPlaybackStatus(owner,out state,out caps,out position));
                if(state==3)throw new IOException("Could not open retained playback.");
                if(state!=0)break;
                if(opening.Elapsed>TimeSpan.FromSeconds(15))throw new TimeoutException("Retained playback opening timed out.");
                cancel.WaitHandle.WaitOne(30);
            }while(true);
            if(state!=1)throw new IOException("No open retained playback.");
            // Serializes cancellation with start and later control requests:
            // cancellation observed before the lock cannot start/resume audio.
            object commandGate=new();
            using var registration=cancel.Register(()=>{lock(commandGate){}});
            bool Command(Func<int> change){
                int result;
                lock(commandGate){cancel.ThrowIfCancellationRequested();result=change();}
                if(result>=0)return true;
                // The user can press Pause/rate as the last frame ends:
                // native End winning that race is a normal completion.
                cancel.ThrowIfCancellationRequested();
                Check(KatPlaybackStatus(owner,out int now,out _,out _));
                if(now==2)return false;
                Check(result);return false;
            }
            int rate=control.State.WantRate;
            if(rate!=0){
                if((caps&(1u<<rate))==0)throw new IOException("Selected playback rate unavailable.");
                if(!Command(()=>KatPlaybackRate(owner,rate)))return;
            }
            if(!Command(()=>KatPlaybackPlay(owner,1)))return;
            bool paused=false;long lastPosition=position;
            var progress=Stopwatch.StartNew();
            control.Update(caps,paused,rate);
            while(true){
                cancel.ThrowIfCancellationRequested();
                Check(KatPlaybackStatus(owner,out state,out caps,out position));
                if(state==2)return;
                if(state!=1)throw new IOException("Retained playback stopped unexpectedly.");
                var request=control.State;
                if(request.WantRate!=rate){
                    if(!Command(()=>KatPlaybackRate(owner,request.WantRate)))return;
                    rate=request.WantRate;progress.Restart();
                }
                if(request.WantPaused!=paused){
                    if(!Command(()=>KatPlaybackPlay(owner,request.WantPaused?0:1)))return;
                    paused=request.WantPaused;progress.Restart();
                }
                control.Update(caps,paused,rate);
                if(lastPosition!=position||paused){lastPosition=position;progress.Restart();}
                else if(progress.Elapsed>TimeSpan.FromSeconds(20))throw new TimeoutException("Retained playback made no progress.");
                // Bounded local poll; cancellation wakes immediately, paused
                // playback needs no inference loop or resynthesis.
                cancel.WaitHandle.WaitOne(paused?100:40);
            }
        }finally{KatPlaybackClose(owner);}
    }
}

internal sealed class RetainedPlaybackUnavailableException(Exception inner):IOException("Retained audio output unavailable.",inner) {}
