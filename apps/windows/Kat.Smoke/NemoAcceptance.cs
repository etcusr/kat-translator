using System.Diagnostics;
using System.Security.Cryptography;
using System.Text.Json;
using System.Text.RegularExpressions;
using Kat.Core;

internal static class NemoAcceptance
{
    internal static async Task Corpus(string choice,string model,string directory)
    {
        if(!NemoRecognizer.RuntimeAvailable)throw new Exception("NeMo runtime unavailable.");
        var pack=NemoPackages.Find(choice)??throw new Exception("Unknown model");
        await pack.ImportAsync(model,CancellationToken.None);
        string manifest=Path.Combine(directory,"parakeet-ab-full.json");
        using var doc=JsonDocument.Parse(await File.ReadAllTextAsync(manifest));
        var entries=doc.RootElement.EnumerateArray().ToArray();
        if(entries.Length!=202)throw new InvalidDataException("Unexpected fixed corpus size.");
        using var nemo=new NemoRecognizer();int count=0;
        foreach(var f in entries)
        {
            string id=f.GetProperty("id").GetString()!,language=f.GetProperty("language").GetString()!,
                gold=f.GetProperty("gold").GetString()!,source=f.GetProperty("source").GetString()!,
                condition=f.GetProperty("condition").GetString()!,sha=f.GetProperty("pcmsha256").GetString()!;
            int frames=f.GetProperty("frames").GetInt32();
            if(!Regex.IsMatch(id,@"^pk-[a-zA-Z0-9._-]+$")||frames<=0||frames>WaveInput.MaximumSamples)throw new InvalidDataException("Invalid corpus fixture descriptor.");
            if(!pack.Languages.Contains(language))continue;
            byte[] raw=await File.ReadAllBytesAsync(Path.Combine(directory,id+".pcm"));
            if(raw.Length!=frames*2||!Convert.ToHexString(SHA256.HashData(raw)).Equals(sha,StringComparison.OrdinalIgnoreCase))throw new InvalidDataException("Fixed corpus PCM mismatch.");
            float[] samples=new float[frames];for(int i=0;i<frames;i++)samples[i]=System.Buffers.Binary.BinaryPrimitives.ReadInt16LittleEndian(raw.AsSpan(i*2))/32768f;
            var clock=Stopwatch.StartNew();
            var value=await nemo.RecognizeAsync(pack,samples,language,CancellationToken.None);
            Console.WriteLine(JsonSerializer.Serialize(new{engine=choice,id,language,gold,source,condition,frames,text=value??"",ms=clock.Elapsed.TotalMilliseconds}));
            count++;
        }
        await nemo.UnloadAsync();Console.WriteLine($"NEMO_CORPUS_PASS {choice} {count}");
    }

    internal static async Task Run(string choice,string model,string directory,bool mini)
    {
        if(!NemoRecognizer.RuntimeAvailable)throw new Exception("NeMo runtime unavailable.");
        var pack=NemoPackages.Find(choice)??throw new Exception("Unknown model");
        await pack.ImportAsync(model,CancellationToken.None);
        using var nemo=new NemoRecognizer();var references=new Dictionary<string,(float[] Audio,string Text)>();
        foreach(var f in TinyAcceptance.Fixtures.Where(f=>pack.Languages.Contains(f.Lang)&&(!mini||f.Name is "00-en-standard.wav" or "04-ru-standard.wav")))
        {
            string path=Path.Combine(directory,f.Name);
            await using(var stream=File.OpenRead(path))
                if(!Convert.ToHexString(await SHA256.HashDataAsync(stream)).Equals(f.Sha,StringComparison.OrdinalIgnoreCase))throw new Exception("Fixture SHA mismatch.");
            var samples=await WaveInput.ReadAsync(path,CancellationToken.None);var clock=Stopwatch.StartNew();
            var value=await nemo.RecognizeAsync(pack,samples,f.Lang,CancellationToken.None);
            Console.WriteLine(JsonSerializer.Serialize(new{engine=choice,f.Name,f.Gold,text=value??"",ms=clock.Elapsed.TotalMilliseconds}));
            if(f.Name.EndsWith("-standard.wav")&&!string.IsNullOrWhiteSpace(value))references[f.Lang]=(samples,value);
        }
        if(references.Count==0)throw new Exception("No reference text.");
        var first=references.First();var language=first.Key;var reference=first.Value;
        if(await nemo.RecognizeAsync(pack,new float[16000],language,CancellationToken.None)!=null)throw new Exception("Silence produced text.");
        try{await nemo.RecognizeAsync(pack,reference.Audio,"zh",CancellationToken.None);throw new Exception("Unsupported language was accepted.");}catch(ArgumentException){}
        if(NemoRecognizer.Append("one two","two three",true)!="one two three"||NemoRecognizer.Append("one two","two three",false)!="one two two three")throw new Exception("Overlap policy changed.");
        using(var cancel=new CancellationTokenSource(10))
        {try{await nemo.RecognizeAsync(pack,Enumerable.Repeat(reference.Audio,20).SelectMany(x=>x).ToArray(),language,cancel.Token);throw new Exception("Cancellation ignored.");}catch(OperationCanceledException){}}
        string? recovered=await nemo.RecognizeAsync(pack,reference.Audio,language,CancellationToken.None);
        if(recovered!=reference.Text)throw new Exception("Recovery did not match previous reference.");
        if(!mini&&pack.Languages.Contains("en")){
            var f=TinyAcceptance.Fixtures.Single(f=>f.Name=="01-en-standard.wav");
            var phrase=await WaveInput.ReadAsync(Path.Combine(directory,f.Name),CancellationToken.None);
            var pcm=Enumerable.Repeat(phrase.Concat(new float[16000]).ToArray(),45).SelectMany(x=>x).ToArray();
            var clock=Stopwatch.StartNew();var value=await nemo.RecognizeAsync(pack,pcm,"en",CancellationToken.None);
            int phrases=Regex.Matches(value??"","Not today",RegexOptions.IgnoreCase).Count;
            Console.WriteLine(JsonSerializer.Serialize(new{engine=choice+"-long",expected=45,phrases,ms=clock.Elapsed.TotalMilliseconds,samples=pcm.Length}));
        }
        await nemo.UnloadAsync();if(nemo.IsLoaded)throw new Exception("Unload failed.");
        Console.WriteLine("NEMO_ACCEPTANCE_PASS");
    }
}
