using System.Diagnostics;
using System.Security.Cryptography;
using System.Text.Json;
using Kat.Core;

internal static class AutoSpeechAcceptance
{
    internal static void Policy()
    {
        const ulong GiB=1024UL*1024*1024;
        var full=new AutoSpeechPolicy.Device(16*GiB,12*GiB,12*GiB,true);
        AutoSpeechPolicy.Candidate[] rows=[new("parakeet-v2-en-int8",true,false),new("gigaam-v3-int8",true,false),new("Whisper",true,false),new("TinyASR",true,false),new("parakeet-v3-int8-20261214",true,false)];
        void Expect(string lang,AutoSpeechPolicy.Device d,IEnumerable<AutoSpeechPolicy.Candidate> c,string? backend,bool fallback=false)
        {
            var value=AutoSpeechPolicy.Resolve(lang,d,c);
            if(value?.Backend!=backend||(value!=null&&value.Fallback!=fallback))throw new Exception("Auto ASR route mismatch: "+lang);
        }
        Expect("en",full,rows,AutoSpeechPolicy.English);Expect("ru",full,rows,AutoSpeechPolicy.Russian);Expect("de",full,rows,"Whisper");
        Expect("en",full,rows.Where(x=>x.Id!=AutoSpeechPolicy.English),"Whisper",true);
        Expect("ru",full,rows.Where(x=>x.Id!=AutoSpeechPolicy.Russian),"Whisper",true);
        Expect("en",full,rows.Where(x=>x.Id=="TinyASR"||x.Id.StartsWith("parakeet-v3")),"TinyASR",true);
        Expect("de",full,rows.Where(x=>x.Id!="Whisper"),null);
        Expect("en",full with {Available=GiB,Commit=GiB},rows,"TinyASR",true);
        Expect("en",full with {Available=8*GiB,Commit=GiB},rows,"TinyASR",true);
        Expect("ru",full with {Available=GiB,Commit=GiB},rows,AutoSpeechPolicy.Russian);
        Expect("en",full with {Available=GiB/2,Commit=GiB/2},rows,null);
        Expect("en",full with {Available=GiB/2,Commit=GiB/2},rows.Select(x=>x.Id==AutoSpeechPolicy.English?x with{Loaded=true}:x),AutoSpeechPolicy.English);
        Expect("ru",full with {ArchitectureReady=false},rows,null);
        Expect("en",full,rows.Where(x=>x.Id.StartsWith("parakeet-v3")),null);
        Expect("en",full with {Total=GiB},rows,null);
        Console.WriteLine("AUTO_ASR_POLICY_PASS exact language order, no v3, installed-only, independent RAM/commit, loaded reserve, unsupported architecture, no forced other-language Tiny.");
    }
    internal static async Task Route(string wav)
    {
        using var whisper=new WhisperRecognizer();using var tiny=new TinyRecognizer();using var nemo=new NemoRecognizer();
        var samples=await WaveInput.ReadAsync(wav,CancellationToken.None);
        AutoSpeechPolicy.Decision? actual=null;
        string? text=await RecognitionRoute.Run("Auto",whisper,tiny,samples,"en",CancellationToken.None,nemo,d=>actual=d);
        if(actual?.Backend!=AutoSpeechPolicy.English||actual.Fallback||text!="Not today.")throw new Exception("Actual Auto EN route mismatch.");
        await nemo.UnloadAsync();await whisper.UnloadAsync();await tiny.UnloadAsync();
        Console.WriteLine("AUTO_ASR_ACTUAL_ROUTE_PASS");
    }
    internal static async Task PublicSubset(string directory,bool tiny=false)
    {
        // Fixed prior licensed public corpus: all existing public negative
        // sentences in EN/RU + one ordinary sentence per language.
        var ids=new HashSet<string>{
            "pk-en-fleurs-000","pk-en-fleurs-004","pk-en-fleurs-006","pk-en-fleurs-009","pk-en-libri-11","pk-en-libri-23","pk-en-libri-35",
            "pk-ru-fleurs-000","pk-ru-fleurs-009","pk-ru-fleurs-028","pk-ru-fleurs-037","pk-ru-fleurs-038","pk-ru-fleurs-039"};
        using var doc=JsonDocument.Parse(await File.ReadAllTextAsync(Path.Combine(directory,"parakeet-ab-full.json")));
        using var recognizer=new WhisperRecognizer();using var compact=new TinyRecognizer();int count=0;
        foreach(var f in doc.RootElement.EnumerateArray())
        {
            string id=f.GetProperty("id").GetString()!;
            if(!ids.Contains(id))continue;
            string language=f.GetProperty("language").GetString()!,gold=f.GetProperty("gold").GetString()!,sha=f.GetProperty("pcmsha256").GetString()!;
            int frames=f.GetProperty("frames").GetInt32();
            byte[] raw=await File.ReadAllBytesAsync(Path.Combine(directory,id+".pcm"));
            if(raw.Length!=frames*2||!Convert.ToHexString(SHA256.HashData(raw)).Equals(sha,StringComparison.OrdinalIgnoreCase))throw new InvalidDataException("Public corpus PCM mismatch.");
            float[] samples=new float[frames];for(int i=0;i<frames;i++)samples[i]=System.Buffers.Binary.BinaryPrimitives.ReadInt16LittleEndian(raw.AsSpan(i*2))/32768f;
            var clock=Stopwatch.StartNew();
            var value=tiny?await compact.RecognizeAsync(TinyPackages.ForLanguage(language,true)??throw new InvalidDataException("Tiny package absent."),samples,language,CancellationToken.None):await recognizer.RecognizeAsync(WhisperPackage.InstalledPath,samples,language,CancellationToken.None);
            Console.WriteLine(JsonSerializer.Serialize(new{engine=tiny?"TinyASR":"Whisper",id,language,gold,frames,text=value??"",ms=clock.Elapsed.TotalMilliseconds}));count++;
        }
        if(count!=ids.Count)throw new Exception("Fixed corpus subset missing.");
        await recognizer.UnloadAsync();await compact.UnloadAsync();Console.WriteLine((tiny?"TINY_AUTO_SUBSET_PASS ":"WHISPER_AUTO_SUBSET_PASS ")+count);
    }
}
