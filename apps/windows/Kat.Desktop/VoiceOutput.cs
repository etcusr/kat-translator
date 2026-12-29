using Kat.Core;
using System.IO;
using System.Media;
namespace Kat.Desktop;

/// One explicit or opted-in automatic playback; optional history archive records
/// only the same complete generated PCM, never another inference.
internal sealed class VoiceOutput:IDisposable
{
    private readonly SpeechService speech=new();
    private CancellationTokenSource? active;
    private TaskCompletionSource? ended;
    internal IEnumerable<(long Working,long Peak,long Private)> WorkerMemory()
    {if(speech.WorkerMemory() is var stats&&stats.HasValue)yield return stats.Value;}
    internal bool Playing=>active!=null;
    internal event Action? Changed;
    private double speed=1;
    private HistoryPlaybackControl? control;
    private static readonly double[] Rates=[1,1.25,1.5,2];
    internal double Speed{get=>speed;set{if(!Rates.Contains(value))value=1;speed=value;if(control?.State.Ready==true)control.RequestRate(Array.IndexOf(Rates,value));}}
    internal HistoryPlaybackControl.Snapshot Controls=>control?.State??default;
    internal bool Controlled=>controlled!=null;
    internal bool CanSelectSpeed(double value)=>Rates.Contains(value)&&(controlled!=null?control?.State.Ready!=true||(control.State.Capabilities&(1u<<Array.IndexOf(Rates,value)))!=0:value<=1.5);
    internal void PauseResume()=>control?.RequestPause();
    internal bool Automatic{get;set;}
    private readonly Func<byte[],CancellationToken,Task> playback;
    private readonly Func<byte[],HistoryPlaybackControl,CancellationToken,Task>? controlled;
    internal VoiceOutput(Func<byte[],CancellationToken,Task>? playback=null,Func<byte[],HistoryPlaybackControl,CancellationToken,Task>? controlled=null)
    {
        this.playback=playback??Play;
        this.controlled=controlled??(playback==null&&NativeHistoryPlayback.Available?NativeHistoryPlayback.Play:null);
    }
    // False means speech completed but the optional archive was unavailable.
    internal async Task<bool> Toggle(string text,string language,Func<Task> freeIndex,Guid? archiveId=null)
    {
        if(active!=null){Stop();return true;}
        if(!SpeechService.ReadyFor(language))return true;
        using var token=new CancellationTokenSource();active=token;ended=new(TaskCreationOptions.RunContinuationsAsynchronously);Changed?.Invoke();
        try{
            await freeIndex();token.Token.ThrowIfCancellationRequested();
            using var archive=archiveId.HasValue&&await Task.Run(()=>LocalHistory.SpeechEligible(archiveId.Value,text,language),token.Token)
                ?new SpeechArchive():null;
            if(!CanSelectSpeed(Speed))throw new IOException("Selected playback rate unavailable.");
            // Mac speed changes playback, not the synthesized words. Use the
            // same normal-rate PCM for native rate/pause and for opt-in archive.
            await speech.SpeakAsync(text,language,controlled!=null?1:Speed,async(audio,cancel)=>{
                var wave=await Task.Run(()=>HistoryMedia.Speech(audio),cancel);
                cancel.ThrowIfCancellationRequested();
                if(controlled!=null){
                    var progress=new Progress<int>(_=>{if(active==token)Changed?.Invoke();});
                    var owned=new HistoryPlaybackControl(()=>((IProgress<int>)progress).Report(0),Array.IndexOf(Rates,Speed));control=owned;
                    try{await controlled(wave,owned,cancel);}finally{control=null;Changed?.Invoke();}
                }else await playback(wave,cancel);
                cancel.ThrowIfCancellationRequested();archive?.Append(wave);
            },token.Token);
            token.Token.ThrowIfCancellationRequested();
            if(archive==null)return true;
            if(archive.Failed)return false;
            return await Task.Run(()=>LocalHistory.AttachSpeech(archiveId!.Value,text,language,archive.Finish,token.Token),token.Token);
        }
        catch(OperationCanceledException) when(token.IsCancellationRequested){return true;}
        finally{control=null;active=null;var done=ended;ended=null;done?.TrySetResult();Changed?.Invoke();}
    }
    // Current capture is kept in memory only. Explicit playback follows the
    // same single-owner cancellation, pause and rate path; no archive write.
    internal async Task ToggleOriginal(float[] samples)
    {
        if(active!=null){Stop();return;}
        using var token=new CancellationTokenSource();active=token;ended=new(TaskCreationOptions.RunContinuationsAsynchronously);Changed?.Invoke();
        try{
            byte[] wave=await Task.Run(()=>HistoryMedia.Audio(samples),token.Token);token.Token.ThrowIfCancellationRequested();
            if(controlled!=null){
                var progress=new Progress<int>(_=>{if(active==token)Changed?.Invoke();});
                var owned=new HistoryPlaybackControl(()=>((IProgress<int>)progress).Report(0),Array.IndexOf(Rates,Speed));control=owned;
                await controlled(wave,owned,token.Token);
            }else{
                if(Speed!=1)throw new IOException("Selected playback rate unavailable.");
                await playback(wave,token.Token);
            }
        }catch(OperationCanceledException) when(token.IsCancellationRequested){}
        finally{control=null;active=null;var done=ended;ended=null;done?.TrySetResult();Changed?.Invoke();}
    }
    private static async Task Play(byte[] wave,CancellationToken cancel)
    {
        // Only the requested existing model's complete PCM, confined to memory.
        cancel.ThrowIfCancellationRequested();
        using var wav=new MemoryStream(wave,writable:false);
        using var player=new SoundPlayer(wav);
        await Task.Run(player.Load,cancel).ConfigureAwait(false);
        await PlaySynchronous(player.PlaySync,player.Stop,cancel).ConfigureAwait(false);
    }

    // PlaySync has no "started" callback. A single Stop can land after
    // registration but before the native call starts. Keep ownership of
    // this player until that call actually returns, without adding a timer
    // between successfully played speech fragments.
    internal static async Task PlaySynchronous(Action play,Action stop,CancellationToken cancel)
    {
        cancel.ThrowIfCancellationRequested();
        var playback=Task.Run(()=>{cancel.ThrowIfCancellationRequested();play();},cancel);
        try{await playback.WaitAsync(cancel).ConfigureAwait(false);}
        catch(OperationCanceledException) when(cancel.IsCancellationRequested){
            while(!playback.IsCompleted){
                try{stop();}
                catch(Exception e) when(e is InvalidOperationException or System.ComponentModel.Win32Exception or PlatformNotSupportedException){}
                if(!playback.IsCompleted)await Task.WhenAny(playback,Task.Delay(25)).ConfigureAwait(false);
            }
            await playback.ConfigureAwait(false);
            throw;
        }
        cancel.ThrowIfCancellationRequested();
    }
    internal void Stop()=>active?.Cancel();
    internal async Task Unload()
    {var pending=ended?.Task;Stop();if(pending!=null)await pending;await speech.UnloadAsync();}
    public void Dispose(){Stop();speech.Dispose();}
}
