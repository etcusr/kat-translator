using System.Threading.Channels;

namespace Kat.Core;

public sealed record LiveVoiceResult(DetectedSpeech Speech,string? Translation);

/// Uses the recorder's exact Silero frames. Only complete phrases go to the
/// local models. The authoritative recording is kept for Stop and history.
public static class LiveVoice
{
    private const int Frame=RecordingSilence.FrameSize;
    // At 16 kHz a frame is 32 ms. Prefer 512 ms of silence after
    // ~3 s, allow shorter breaks after 12 s, cap continuous audio at 16 s.
    private const int Minimum=96*Frame, ShortPauseAfter=375*Frame, Maximum=500*Frame, Overlap=16*Frame;
    private readonly record struct Cut(int Start,int End,bool Overlapping);

    // One writer on the VAD loop. Never wait for ASR or translation there.
    // If inference falls behind, keep just cut offsets for replay at Stop
    // (at most one per three seconds of the bounded recording).
    private sealed class Planner
    {
        private readonly float[] buffer=new float[Maximum];
        private int start,count,quiet,fresh;
        private bool voiced,overlap;
        internal readonly Channel<(Cut Cut,float[] Samples)> Ready=Channel.CreateBounded<(Cut,float[])>(
            new BoundedChannelOptions(2){SingleReader=true,SingleWriter=true});
        internal readonly List<Cut> Deferred=[];
        internal void Observe(float[] frame,bool speech)
        {
            // A forced boundary can land just before a natural pause. Once
            // the next phrase starts after 512 ms of silence, remove only
            // the previous clip's replay and keep all new samples as pre-roll.
            if(speech&&!voiced&&overlap&&quiet>=16){
                start+=Overlap;
                count-=Overlap;
                if(Deferred.Count==0)Array.Copy(buffer,Overlap,buffer,0,count);
                overlap=false;
            }
            if(Deferred.Count==0)frame.CopyTo(buffer,count);
            count+=Frame;
            voiced|=speech;
            quiet=speech?0:quiet+1;
            int pauseFrames=count>=ShortPauseAfter?6:16;
            if(count<Maximum&&(!voiced||count<Minimum||quiet<pauseFrames))return;
            bool forced=quiet<6;
            fresh=start+count;
            if(voiced){
                var cut=new Cut(start,fresh,overlap);
                if(Deferred.Count!=0||!Ready.Writer.TryWrite((cut,buffer[..count])))Deferred.Add(cut);
            }
            // With a long silence timeout, a full chunk can contain no
            // new speech at all. Retain the onset for the next chunk but
            // never decode the background or deduplicate across this gap.
            int keep=forced||!voiced?Overlap:0;
            if(keep!=0&&Deferred.Count==0)Array.Copy(buffer,count-keep,buffer,0,keep);
            start+=count-keep;
            count=keep;
            overlap=forced;
            quiet=0;
            voiced=false;
        }

        internal void Finish(CapturedSpeech audio)
        {
            float[] samples=audio.Samples;
            // WASAPI can end mid-frame. A short onset after a quiet spell
            // may not have reached Silero's speech threshold yet.
            if(start+count>samples.Length)throw new InvalidDataException("Captured speech changed length.");
            if(fresh<samples.Length&&(voiced||!audio.SilenceStopped&&samples.AsSpan(fresh).ContainsAnyExcept(0f)))
            {
                // A manual stop can also catch a sub-frame onset after this
                // pause, before Observe sees another positive VAD frame.
                bool afterPause=overlap&&!voiced&&quiet>=16;
                Deferred.Add(new(afterPause?start+Overlap:start,samples.Length,overlap&&!afterPause));
            }
        }
    }

    /// The consumer deliberately retains the caller's context so window
    /// updates are serialized with Stop/Cancel. Model work is asynchronous.
    internal static async Task<(CapturedSpeech? Audio,LiveVoiceResult? Result)> CaptureAsync(
        RecordingSession session,Func<Task<CapturedSpeech?>> acquire,
        Func<float[],CancellationToken,Task<DetectedSpeech?>> recognize,
        Func<DetectedSpeech,CancellationToken,Task<string>>? translate,
        Action<LiveVoiceResult> preview,CancellationToken token)
    {
        using var lifetime=CancellationTokenSource.CreateLinkedTokenSource(token);
        var cancel=lifetime.Token;
        var planner=new Planner();
        var transcript=new RecordingTranscript();
        string result="";
        string? language=null;
        async Task Process(Cut cut,float[] pcm)
        {
            cancel.ThrowIfCancellationRequested();
            var next=await recognize(pcm,cancel);
            cancel.ThrowIfCancellationRequested();
            if(next!=null&&!string.IsNullOrWhiteSpace(next.Text)){
                if(language!=null&&next.Language!=language)throw new SpeechLanguageUncertainException();
                language=next.Language;
            }
            string addition=transcript.Add(next?.Text,cut.Overlapping);
            if(addition.Length==0||language==null)return;
            string text=transcript.Text;
            preview(new(new(text,language),translate==null?null:result));
            if(translate==null)return;
            var translated=await translate(new(addition,language),cancel);
            cancel.ThrowIfCancellationRequested();
            if(string.IsNullOrWhiteSpace(translated))throw new InvalidDataException("Empty voice translation.");
            result=NemoRecognizer.Append(result,translated,false);
            preview(new(new(text,language),result));
        }
        async Task Consume()
        {
            await foreach(var part in planner.Ready.Reader.ReadAllAsync(cancel))
                await Process(part.Cut,part.Samples);
        }
        session.ObserveFrame=planner.Observe;
        var consumer=Consume();
        CapturedSpeech? audio=null;
        try
        {
            audio=await acquire();
        }
        finally
        {
            session.ObserveFrame=null;
            planner.Ready.Writer.TryComplete();
            if(audio==null){
                lifetime.Cancel();
                try{await consumer;}catch(Exception) when(cancel.IsCancellationRequested){}
            }
        }
        if(audio==null){token.ThrowIfCancellationRequested();return (null,null);}
        try
        {
            // Join even if cancellation raced with a successful Stop. The
            // windows may only release or reuse their models after this.
            await consumer;
            token.ThrowIfCancellationRequested();
            if(language==null&&planner.Deferred.Count==0)return (audio,null);
            planner.Finish(audio);
            foreach(var cut in planner.Deferred)
                await Process(cut,audio.Samples[cut.Start..cut.End]);
            token.ThrowIfCancellationRequested();
            return (audio,language==null?null:new(new(transcript.Text,language),translate==null?null:result));
        }
        catch(Exception ex) when(ex is not SpeechLanguageUncertainException and not OutOfMemoryException)
        {
            // A provisional model/UI failure must not throw away the
            // recording. The caller retries its existing complete ASR path.
            token.ThrowIfCancellationRequested();
            return (audio,null);
        }
    }
}
