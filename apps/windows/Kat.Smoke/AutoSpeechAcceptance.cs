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
    internal static async Task PublicSubset(string directory,bool tiny=false,bool specialists=false)
    {
        // Fixed prior licensed public corpus: all existing public negative
        // sentences in EN/RU + one ordinary sentence per language.
        var ids=new HashSet<string>{
            "pk-en-fleurs-000","pk-en-fleurs-004","pk-en-fleurs-006","pk-en-fleurs-009","pk-en-libri-11","pk-en-libri-23","pk-en-libri-35",
            "pk-ru-fleurs-000","pk-ru-fleurs-009","pk-ru-fleurs-028","pk-ru-fleurs-037","pk-ru-fleurs-038","pk-ru-fleurs-039"};
        using var doc=JsonDocument.Parse(await File.ReadAllTextAsync(Path.Combine(directory,"parakeet-ab-full.json")));
        using var recognizer=new WhisperRecognizer();using var compact=new TinyRecognizer();using var nemo=new NemoRecognizer();int count=0;
        var totals=new Dictionary<string,(int edits,int words,int count)>();
        // Keep one model warm per language. Use the installed, hash-verified
        // packages, without importing or saving any performance profile.
        foreach(var f in doc.RootElement.EnumerateArray().OrderBy(f=>specialists?f.GetProperty("language").GetString():""))
        {
            string id=f.GetProperty("id").GetString()!;
            if(!ids.Contains(id))continue;
            string language=f.GetProperty("language").GetString()!,gold=f.GetProperty("gold").GetString()!,sha=f.GetProperty("pcmsha256").GetString()!;
            int frames=f.GetProperty("frames").GetInt32();
            byte[] raw=await File.ReadAllBytesAsync(Path.Combine(directory,id+".pcm"));
            if(raw.Length!=frames*2||!Convert.ToHexString(SHA256.HashData(raw)).Equals(sha,StringComparison.OrdinalIgnoreCase))throw new InvalidDataException("Public corpus PCM mismatch.");
            float[] samples=new float[frames];for(int i=0;i<frames;i++)samples[i]=System.Buffers.Binary.BinaryPrimitives.ReadInt16LittleEndian(raw.AsSpan(i*2))/32768f;
            var clock=Stopwatch.StartNew();
            string engine=specialists?(language=="ru"?AutoSpeechPolicy.Russian:AutoSpeechPolicy.English):tiny?"TinyASR":"Whisper";
            string? value=await RecognitionRoute.Run(engine,recognizer,compact,samples,language,CancellationToken.None,nemo);
            double ms=clock.Elapsed.TotalMilliseconds;
            var expected=AdaptiveRecognition.Tokens(gold);
            int edits=AdaptiveRecognition.Edits(expected,AdaptiveRecognition.Tokens(value??""));
            var old=totals.GetValueOrDefault(language);
            totals[language]=(old.edits+edits,old.words+expected.Length,old.count+1);
            Console.WriteLine(JsonSerializer.Serialize(new{engine,id,language,gold,frames,text=value??"",ms}));count++;
        }
        foreach(var (language,score) in totals)
            Console.WriteLine($"ASR_WORD_EDITS {language} clips={score.count} edits={score.edits} words={score.words}");
        if(count!=ids.Count)throw new Exception("Fixed corpus subset missing.");
        await recognizer.UnloadAsync();await compact.UnloadAsync();Console.WriteLine((specialists?"SPECIALIST_SUBSET_PASS ":tiny?"TINY_AUTO_SUBSET_PASS ":"WHISPER_AUTO_SUBSET_PASS ")+count);
    }
    // Compare installed models on the same recordings. Do not import
    // packages or alter Auto profiles. The manifest also pins each PCM.
    internal static async Task CompareRussian(string directory)
    {
        byte[] manifest=await File.ReadAllBytesAsync(Path.Combine(directory,"parakeet-ab-full.json"));
        if(Convert.ToHexString(SHA256.HashData(manifest))!="76008B73730C6D800AC304876C41D3912CA907624B2C67EA883E5F8EA0685E94")
            throw new InvalidDataException("Expected the pinned Windows comparison corpus.");
        using var doc=JsonDocument.Parse(manifest);
        using var w=new WhisperRecognizer();using var tiny=new TinyRecognizer();using var nemo=new NemoRecognizer();
        var rows=doc.RootElement.EnumerateArray().Where(f=>f.GetProperty("language").GetString()=="ru")
            .OrderBy(f=>f.GetProperty("source").GetString(),StringComparer.Ordinal).ToArray();
        foreach(var engine in new[]{AutoSpeechPolicy.Compact,AutoSpeechPolicy.Russian}){
            foreach(var group in rows.GroupBy(f=>f.GetProperty("condition").GetString())){
                int errors=0,words=0,misses=0,falseAlarms=0,negations=0,clips=0;
                var clock=Stopwatch.StartNew();
                foreach(var f in group){
                    string id=f.GetProperty("id").GetString()!;
                    var raw=await File.ReadAllBytesAsync(Path.Combine(directory,id+".pcm"));
                    var pcm=new float[f.GetProperty("frames").GetInt32()];
                    if(raw.Length!=pcm.Length*2||!Convert.ToHexString(SHA256.HashData(raw)).Equals(f.GetProperty("pcmsha256").GetString(),StringComparison.OrdinalIgnoreCase))
                        throw new InvalidDataException("Corpus PCM mismatch.");
                    for(int i=0;i<pcm.Length;i++)pcm[i]=System.Buffers.Binary.BinaryPrimitives.ReadInt16LittleEndian(raw.AsSpan(i*2))/32768f;
                    string text=await RecognitionRoute.Run(engine,w,tiny,pcm,"ru",CancellationToken.None,nemo)??"";
                    var gold=AdaptiveRecognition.Tokens(f.GetProperty("gold").GetString()!);
                    var actual=AdaptiveRecognition.Tokens(text);
                    if(gold.Length==0&&actual.Length>0)falseAlarms++;
                    if(gold.Length>0&&actual.Length==0)misses++;
                    if(gold.Count(x=>x=="не"||x=="нет")!=actual.Count(x=>x=="не"||x=="нет"))negations++;
                    words+=gold.Length;errors+=AdaptiveRecognition.Edits(gold,actual);clips++;
                }
                Console.WriteLine($"ASR_RU {engine} {group.Key} clips={clips} edits={errors}/{words} empty={misses} false={falseAlarms} negation_count_diff={negations} elapsed_ms={clock.ElapsedMilliseconds}");
            }
        }
        Console.WriteLine($"RU_COMPARE_PASS {rows.Length} clips per engine");
    }
}
