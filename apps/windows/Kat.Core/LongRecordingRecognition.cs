namespace Kat.Core;

public sealed record DetectedSpeech(string Text,string Language);
public sealed class SpeechLanguageUncertainException:InvalidOperationException
{
    public SpeechLanguageUncertainException():base("Cannot confidently detect a supported source. Choose the source language manually."){}
}

// Only adjacent clips share PCM. Comparing against the accumulated transcript
// can erase words from an earlier phrase, especially after an empty ASR result.
internal sealed class RecordingTranscript
{
    private string previous="";
    internal string Text{get;private set;}="";
    internal string Add(string? recognized,bool overlap)
    {
        string current=recognized?.Trim()??"";
        string addition=NemoRecognizer.NewWords(previous,current,overlap);
        previous=current;
        if(addition.Length!=0){
            Text=NemoRecognizer.Append(Text,addition,false);
            if(Text.Length>100_000)throw new InvalidDataException("Recording transcript exceeds the translation bound.");
        }
        return addition;
    }
}

/// Existing recognizers retain their qualified <=120 s input contract.
/// A continuous longer recording is partitioned at observed Silero pauses;
/// only a bounded overlap is used when no quiet boundary exists. No segment
/// output is published by this whole-file path. Live microphone updates
/// use LiveVoice before reaching this fallback.
public static class LongRecordingRecognition
{
    internal record Slice(int Start,int End,bool Overlap);
    internal static IReadOnlyList<Slice> Partition(int samples,IReadOnlyList<int>? observed)
    {
        if(samples<=0||samples>RecordingSession.MaximumSamples)throw new ArgumentOutOfRangeException(nameof(samples));
        if(samples<=WaveInput.MaximumSamples)return new[]{new Slice(0,samples,false)};
        int[] boundaries=(observed??Array.Empty<int>()).Where(x=>x>0&&x<samples).Distinct().Order().ToArray();
        const int rate=16000,max=WaveInput.MaximumSamples,minimum=90*rate,overlap=rate/2;
        var slices=new List<Slice>();int start=0;bool overlapping=false;
        while(start<samples)
        {
            int end=Math.Min(samples,start+max);bool final=end==samples;
            // Reserve the same three seconds of fresh audio for a forced
            // final cut as for a pause. Otherwise a 120 s + one sample clip
            // sends almost exclusively repeated audio to the last decode.
            if(!final)end=Math.Min(end,samples-3*rate);
            int quiet=final?0:boundaries.LastOrDefault(x=>x>=start+minimum&&x<=end);
            if(quiet!=0)end=quiet;
            slices.Add(new(start,end,overlapping));
            if(final)break;
            overlapping=quiet==0;start=overlapping?end-overlap:end;
        }
        return slices;
    }
    public static async Task<string?> Run(CapturedSpeech audio,Func<float[],CancellationToken,Task<string?>> recognize,CancellationToken cancel)
    {
        var slices=Partition(audio.Samples.Length,audio.QuietBoundaries);
        var transcript=new RecordingTranscript();
        foreach(var part in slices)
        {
            cancel.ThrowIfCancellationRequested();
            var chunk=slices.Count==1?audio.Samples:audio.Samples.AsSpan(part.Start,part.End-part.Start).ToArray();
            string? next=await recognize(chunk,cancel);
            cancel.ThrowIfCancellationRequested();
            transcript.Add(next,part.Overlap);
        }
        return transcript.Text.Length==0?null:transcript.Text;
    }

    // Each bounded nonempty segment must agree acoustically; the completed
    // transcript must also pass the existing local text LID confidence gate.
    // Unsupported, ambiguous or disagreeing segment IDs are rejected; this
    // does not detect every switch inside one segment. Publish only at completion.
    public static async Task<DetectedSpeech?> RunAutomatic(CapturedSpeech audio,
        Func<float[],CancellationToken,Task<DetectedSpeech?>> recognize,CancellationToken cancel)
    {
        var slices=Partition(audio.Samples.Length,audio.QuietBoundaries);
        var transcript=new RecordingTranscript();
        string? code=null;
        foreach(var part in slices)
        {
            cancel.ThrowIfCancellationRequested();
            var chunk=slices.Count==1?audio.Samples:audio.Samples.AsSpan(part.Start,part.End-part.Start).ToArray();
            var next=await recognize(chunk,cancel);
            cancel.ThrowIfCancellationRequested();
            if(next!=null&&!string.IsNullOrWhiteSpace(next.Text)){
                if(!WhisperRecognizer.Supports(next.Language)||code!=null&&code!=next.Language)throw new SpeechLanguageUncertainException();
                code=next.Language;
            }
            transcript.Add(next?.Text,part.Overlap);
        }
        string text=transcript.Text;
        if(code==null||text.Length==0)return null;
        var confirmed=await TextLanguageDetector.DetectAsync(text,cancel);
        cancel.ThrowIfCancellationRequested();
        if(confirmed?.Code!=code)throw new SpeechLanguageUncertainException();
        return new(text,code);
    }
}
