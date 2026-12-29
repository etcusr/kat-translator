using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using Kat.Core;

internal static class WorkerAudioAcceptance
{
    internal static void Policy()
    {
        foreach(int length in new[]{1,16383,16384,16385,30*16000,30*16000+1,WaveInput.MaximumSamples}){
            var clip=new float[length];
            for(int i=0;i<clip.Length;i++)clip[i]=(i%129-64)/64f;
            foreach(var (tiny,compact) in new[]{(false,false),(true,false),(true,true)}){
                int prefix=tiny?4800:0,suffix=compact&&length<=30*16000?4800:0;
                var pcm=new RecognitionPcm(clip,default,tiny,compact);
                using var buffer=new MemoryStream((length+prefix+suffix)*4);
                pcm.Write(buffer,default);
                var actual=MemoryMarshal.Cast<byte,float>(buffer.GetBuffer().AsSpan());
                if(pcm.Silent||pcm.Count!=actual.Length||pcm.Count*4!=buffer.Length||
                    actual[..prefix].IndexOfAnyExcept(0f)>=0||!actual.Slice(prefix,length).SequenceEqual(clip)||
                    actual[(prefix+length)..].IndexOfAnyExcept(0f)>=0)
                    throw new Exception("Worker PCM framing mismatch.");
            }
        }
        foreach(float invalid in new[]{1.1f,-1.1f,float.NaN,float.PositiveInfinity,float.NegativeInfinity}){
            try{_=new RecognitionPcm([1,invalid],default);throw new Exception("Invalid sample accepted.");}
            catch(ArgumentException){}
        }
        if(!new RecognitionPcm([0,-0f],default).Silent||new RecognitionPcm([float.Epsilon],default).Silent)
            throw new Exception("Digital silence threshold changed.");
        var samples=new float[WaveInput.MaximumSamples];samples[^1]=1;
        var cancelled=new CancellationToken(true);
        try{new RecognitionPcm(samples,default).Write(Stream.Null,cancelled);throw new Exception("Cancelled write continued.");}
        catch(OperationCanceledException){}
        long start=GC.GetAllocatedBytesForCurrentThread();
        var longest=new RecognitionPcm(samples,default,true,true);
        longest.Write(Stream.Null,default);
        long allocated=GC.GetAllocatedBytesForCurrentThread()-start;
        if(allocated>65536)throw new Exception("Worker PCM allocated another clip.");
        Console.WriteLine($"WORKER_PCM_PASS frames=21 bytes={longest.Count*4} allocated_bytes={allocated}");
    }

    // Public, hash-pinned fixtures only. Do not import models, modify the
    // automatic profile, use a physical device or capture private text.
    internal static async Task Native(string fixtures)
    {
        using var whisper=new WhisperRecognizer();
        using var tiny=new TinyRecognizer();
        using var nemo=new NemoRecognizer();
        foreach(var file in new[]{"01-en-standard.wav","06-ru-standard.wav"}){
            var f=TinyAcceptance.Fixtures.Single(x=>x.Name==file);
            var path=Path.Combine(fixtures,file);
            await using(var stream=File.OpenRead(path))
                if(!Convert.ToHexString(await SHA256.HashDataAsync(stream)).Equals(f.Sha,StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException("Worker WAV fixture mismatch.");
            var samples=await WaveInput.ReadAsync(path,CancellationToken.None);
            foreach(string choice in new[]{AutoSpeechPolicy.Compact,f.Lang=="en"?AutoSpeechPolicy.English:AutoSpeechPolicy.Russian}){
                Task<string?> Run(float[] input,CancellationToken token)=>RecognitionRoute.Run(choice,whisper,tiny,input,f.Lang,token,nemo);
                var text=await Run(samples,default);
                if(string.IsNullOrWhiteSpace(text))throw new Exception("Empty reference.");
                var digest=Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(text)));
                int edits=AdaptiveRecognition.Edits(AdaptiveRecognition.Tokens(f.Gold),AdaptiveRecognition.Tokens(text));
                Console.WriteLine($"WORKER_REFERENCE model={choice} lang={f.Lang} edits={edits} sha256={digest}");
                if(await Run(new float[16000],default)!=null)throw new Exception("Silence produced text.");
                var longClip=Enumerable.Repeat(samples,20).SelectMany(a=>a).ToArray();
                using var cancel=new CancellationTokenSource(15);
                try{await Run(longClip,cancel.Token);throw new Exception("Worker ignored cancellation.");}
                catch(OperationCanceledException) when(cancel.IsCancellationRequested){}
                if(await Run(samples,default)!=text)throw new Exception("Transcript changed after worker cancellation.");
            }
        }
        Console.WriteLine("WORKER_NATIVE_PASS");
    }
}
