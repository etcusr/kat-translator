namespace Kat.Core;

public sealed record DetectedSpeech(string Text,string Language);
public sealed class SpeechLanguageUncertainException:InvalidOperationException
{
    public SpeechLanguageUncertainException():base("Cannot confidently detect a supported source. Choose the source language manually."){}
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
            int quiet=final?0:boundaries.LastOrDefault(x=>x>=start+minimum&&x<=end&&x<=samples-3*rate);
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
        if(slices.Count==1)return await recognize(audio.Samples,cancel);
        string text="";
        foreach(var part in slices)
        {
            cancel.ThrowIfCancellationRequested();
            var chunk=audio.Samples.AsSpan(part.Start,part.End-part.Start).ToArray();
            string? next=await recognize(chunk,cancel);
            cancel.ThrowIfCancellationRequested();
            if(string.IsNullOrWhiteSpace(next))continue;
            text=NemoRecognizer.Append(text,next,part.Overlap);
            if(text.Length>100_000)throw new InvalidDataException("Recording transcript exceeds the translation bound.");
        }
        return string.IsNullOrWhiteSpace(text)?null:text;
    }

    // Each bounded nonempty segment must agree acoustically; the completed
    // transcript must also pass the existing local text LID confidence gate.
    // Unsupported, ambiguous or disagreeing segment IDs are rejected; this
    // does not detect every switch inside one segment. Publish only at completion.
    public static async Task<DetectedSpeech?> RunAutomatic(CapturedSpeech audio,
        Func<float[],CancellationToken,Task<DetectedSpeech?>> recognize,CancellationToken cancel)
    {
        var slices=Partition(audio.Samples.Length,audio.QuietBoundaries);string text="";string? code=null;
        foreach(var part in slices)
        {
            cancel.ThrowIfCancellationRequested();
            var chunk=slices.Count==1?audio.Samples:audio.Samples.AsSpan(part.Start,part.End-part.Start).ToArray();
            var next=await recognize(chunk,cancel);
            cancel.ThrowIfCancellationRequested();
            if(next==null||string.IsNullOrWhiteSpace(next.Text))continue;
            if(!WhisperRecognizer.Supports(next.Language)||code!=null&&code!=next.Language)throw new SpeechLanguageUncertainException();
            code=next.Language;text=NemoRecognizer.Append(text,next.Text,part.Overlap);
            if(text.Length>100_000)throw new InvalidDataException("Recording transcript exceeds the translation bound.");
        }
        if(code==null||string.IsNullOrWhiteSpace(text))return null;
        var confirmed=await TextLanguageDetector.DetectAsync(text,cancel);
        cancel.ThrowIfCancellationRequested();
        if(confirmed?.Code!=code)throw new SpeechLanguageUncertainException();
        return new(text,code);
    }
}
