using Kat.Core;
using System.Buffers.Binary;
using System.IO;
using System.Media;

namespace Kat.Desktop;

/// Explicit playback of one already-retained, verified original or result speech.
/// No model inference, recording, additional file or automatic audio.
internal sealed class HistoryAudioPlayback
{
    private readonly Func<Guid,byte[]> read;
    private readonly Func<Guid,byte[]> readSpeech;
    private readonly Func<byte[],CancellationToken,Task> play;
    private readonly Func<byte[],HistoryPlaybackControl,CancellationToken,Task>? controlled;
    private HistoryPlaybackControl? control;
    private CancellationTokenSource? active;
    internal Guid? PlayingId{get;private set;}
    internal bool PlayingSpeech{get;private set;}
    internal bool Stopping=>active?.IsCancellationRequested==true;
    internal event Action? Changed;
    internal bool Controlled=>controlled!=null;
    internal HistoryPlaybackControl.Snapshot Controls=>control?.State??default;
    internal void PauseResume(){if(!Stopping)control?.RequestPause();}
    internal void ChangeRate(int rate){if(!Stopping)control?.RequestRate(rate);}
    internal HistoryAudioPlayback(Func<Guid,byte[]>? read=null,Func<byte[],CancellationToken,Task>? play=null,Func<Guid,byte[]>? readSpeech=null,
        Func<byte[],HistoryPlaybackControl,CancellationToken,Task>? controlled=null)
    {
        this.read=read??(id=>LocalHistory.ReadPayload(id));
        this.readSpeech=readSpeech??LocalHistory.ReadSpeechPayload;
        this.play=play??PlayLocal;
        this.controlled=controlled??(play==null&&NativeHistoryPlayback.Available?NativeHistoryPlayback.Play:null);
    }
    internal async Task ToggleAsync(Guid id,Func<Task> prepare,bool speech=false)
    {
        if(active!=null){if(PlayingId==id&&PlayingSpeech==speech)Stop();return;}
        using var token=new CancellationTokenSource();active=token;PlayingId=id;PlayingSpeech=speech;
        try{
            Changed?.Invoke();
            await prepare();token.Token.ThrowIfCancellationRequested();
            // The store verifies exact size+SHA and owned path before return.
            var bytes=await Task.Run(()=>speech?readSpeech(id):read(id),token.Token);token.Token.ThrowIfCancellationRequested();
            if(speech)HistoryMedia.ValidateSpeech(bytes);else Validate(bytes);
            if(controlled!=null){
                // Construct on the UI context; native progress reports cannot
                // change a later playback's controls.
                var identity=token;
                var progress=new Progress<int>(_=>{if(active==identity)Changed?.Invoke();});
                var owned=new HistoryPlaybackControl(()=>((IProgress<int>)progress).Report(0));control=owned;
                await controlled(bytes,owned,token.Token);
            }else await play(bytes,token.Token);
            token.Token.ThrowIfCancellationRequested();
        }catch(OperationCanceledException) when(token.IsCancellationRequested){}
        finally{control=null;active=null;PlayingId=null;PlayingSpeech=false;Changed?.Invoke();}
    }
    internal void Stop()
    {
        if(active==null||active.IsCancellationRequested)return;
        active.Cancel();Changed?.Invoke();
    }
    internal static void Validate(byte[] bytes)
    {
        // Only the canonical format written by HistoryMedia.Audio. A valid
        // hash alone is not license to pass arbitrary WAV chunks to a player.
        ReadOnlySpan<byte> b=bytes;
        if(b.Length<46||b.Length>44+2L*RecordingSession.MaximumSamples||(b.Length-44)%2!=0||
           !b[..4].SequenceEqual("RIFF"u8)||BinaryPrimitives.ReadUInt32LittleEndian(b[4..])!=(uint)(b.Length-8)||
           !b.Slice(8,8).SequenceEqual("WAVEfmt "u8)||BinaryPrimitives.ReadUInt32LittleEndian(b[16..])!=16||
           BinaryPrimitives.ReadUInt16LittleEndian(b[20..])!=1||BinaryPrimitives.ReadUInt16LittleEndian(b[22..])!=1||
           BinaryPrimitives.ReadUInt32LittleEndian(b[24..])!=16000||BinaryPrimitives.ReadUInt32LittleEndian(b[28..])!=32000||
           BinaryPrimitives.ReadUInt16LittleEndian(b[32..])!=2||BinaryPrimitives.ReadUInt16LittleEndian(b[34..])!=16||
           !b.Slice(36,4).SequenceEqual("data"u8)||BinaryPrimitives.ReadUInt32LittleEndian(b[40..])!=(uint)(b.Length-44))
            throw new InvalidDataException("Invalid retained original WAV.");
    }
    internal static async Task PlayLocal(byte[] bytes,CancellationToken cancel)
    {
        cancel.ThrowIfCancellationRequested();
        using var stream=new MemoryStream(bytes,writable:false);
        using var player=new SoundPlayer(stream);
        await Task.Run(player.Load,cancel);cancel.ThrowIfCancellationRequested();
        // Nonblocking playback with cancellation serialized against start:
        // stop cannot race before an explicit Play and allow later audio.
        object gate=new();bool started=false,stopped=false;
        void StopPlayer(){
            lock(gate){
                if(!started||stopped)return;stopped=true;
                try{player.Stop();}catch(Exception e) when(e is InvalidOperationException or System.ComponentModel.Win32Exception or PlatformNotSupportedException){}
            }
        }
        using var registration=cancel.Register(StopPlayer);
        try{
            lock(gate){cancel.ThrowIfCancellationRequested();player.Play();started=true;}
            // Exact PCM duration plus a small scheduling margin; no temp files.
            int rate=BinaryPrimitives.ReadInt32LittleEndian(bytes.AsSpan(24));
            await Task.Delay(TimeSpan.FromSeconds((bytes.Length-44)/(2.0*rate))+TimeSpan.FromMilliseconds(250),cancel);
        }finally{StopPlayer();}
    }
}
