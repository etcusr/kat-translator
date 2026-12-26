using System.Diagnostics;
using System.Security.Cryptography;
using System.Text.Json;
using Kat.Core;

internal static class TinyAcceptance
{
    // Exact previously accepted synthetic test corpus; no audio generation.
    internal static readonly (string Name,string Sha,string Lang,string Gold,string Mac)[] Fixtures=[
        ("00-en-quiet.wav","fb51c2ad06ae9f88471b7d8f8297fd1fcf7ee4529dd7fb331df5c75f92fded14","en","Yes.","Yes."),
        ("00-en-snr0.wav","39b21b321b08784338fae229549ac379166b174389190af408a290507b31426f","en","Yes.","Yes."),
        ("00-en-snr10.wav","36fbe7c67dadf29f0ccc67f79dba69b6842bc13df8fedc93959f08f148b19110","en","Yes.","Yes."),
        ("00-en-standard.wav","080f22a4221924d96c9a361e9449cf286deaa46552fccdd429415f6f739bf452","en","Yes.","Yes."),
        ("01-en-quiet.wav","c0ecdc216de70787157f3aa50984119ef5986ab60dff4321d1929bd4b683f296","en","Not today.","Not today."),
        ("01-en-standard.wav","30b5817bbf57134147592716e731041aa36dad1c974f77d142e502fd82d2fcd2","en","Not today.","Not today."),
        ("02-en-standard.wav","f096a5364b470845b8be0df349faf95e1af75dceefaf56148c3d0b842c73dc08","en","Turn left at the bridge.","Turn left at the bridge."),
        ("03-en-standard.wav","222990c155e115a529fbbcec949bf9ee86b00f24dbc8415c370be671907bd70f","en","Meet me by the blue door.","Meet me by the blue door."),
        ("04-ru-quiet.wav","e459ed5fbfa92c1d9a44bc801a57c0a0458f597c2d559abde2e7efa664175d34","ru","Нет.","Нет."),
        ("04-ru-snr0.wav","669125423f00833f22d373a9f4c96f99b24dd9d6e8f2525eade2e0b59c39ee96","ru","Нет.",""),
        ("04-ru-snr10.wav","f6b2ab234adeeffd05baf72e8791309abc6484665bec0978bd33bca1af44fb23","ru","Нет.","Нет."),
        ("04-ru-standard.wav","53023aa068df168ee88b42fecd636cd6e11f1d3005d61c37eec7d500bb6ece13","ru","Нет.","Нет."),
        ("05-ru-quiet.wav","e69ee8c60a849cb7b158c885d98da80cc144baf955840d8682f925d0551f4f04","ru","Можно завтра?","Можно завтра?"),
        ("05-ru-standard.wav","638c69cbd3eb2f0c7e03eaefa232968b44614d79fff36fcc5096cd1b2968968c","ru","Можно завтра?","Можно завтра?"),
        ("06-ru-standard.wav","59e4535847cdc8aab168d3ab6f9264724387df51d4add21e36b94de1e28303fd","ru","Откройте окно, пожалуйста.","Откройте окно, пожалуйста."),
        ("07-ru-standard.wav","a18fed3984af361da20b1a54f88de4cf5ac8401841439bdeda5fb8ffb01a9e59","ru","Встречаемся возле синей двери.","Встречаемся возле синей двери."),
    ];
    public static async Task Run(string model,string directory,string whisper,bool mini,bool compareWhisper=true)
    {
        if(!TinyRecognizer.RuntimeAvailable)throw new Exception("Tiny runtime unavailable.");
        var pack=TinyPackages.All.Single(x=>x.Slug=="en-ru-uk");
        await pack.ImportAsync(model,CancellationToken.None);
        var audio=new List<((string Name,string Sha,string Lang,string Gold,string Mac) Meta,float[] Samples)>();
        foreach(var f in Fixtures.Where(x=>!mini||x.Name is "00-en-standard.wav" or "04-ru-standard.wav"))
        {
            string path=Path.Combine(directory,f.Name);
            await using(var stream=File.OpenRead(path))
                if(!Convert.ToHexString(await SHA256.HashDataAsync(stream)).Equals(f.Sha,StringComparison.OrdinalIgnoreCase))throw new Exception("Fixture SHA mismatch.");
            audio.Add((f,await WaveInput.ReadAsync(path,CancellationToken.None)));
        }
        using var tiny=new TinyRecognizer();int exact=0;
        foreach(var (f,pcm) in audio)
        {
            var clock=Stopwatch.StartNew();
            var value=await tiny.RecognizeAsync(pack,pcm,f.Lang,CancellationToken.None);
            if((value??"")==f.Mac)exact++;
            Console.WriteLine(JsonSerializer.Serialize(new{engine="tiny",f.Name,f.Gold,expected=f.Mac,text=value??"",ms=clock.Elapsed.TotalMilliseconds}));
        }
        if(await tiny.RecognizeAsync(pack,new float[16000],"en",CancellationToken.None)!=null)throw new Exception("Silence produced text.");
        try{await tiny.RecognizeAsync(pack,audio[0].Samples,"zh",CancellationToken.None);throw new Exception("Unsupported language was accepted.");}catch(ArgumentException){}
        var reference=audio.FirstOrDefault(x=>x.Meta.Name=="01-en-standard.wav");
        if(reference.Samples==null)reference=audio.First(x=>x.Meta.Lang=="en");
        var repeated=Enumerable.Repeat(reference.Samples.Concat(new float[16000]).ToArray(),45).SelectMany(x=>x).ToArray();
        using(var cancel=new CancellationTokenSource(10))
        {try{await tiny.RecognizeAsync(pack,repeated,"en",cancel.Token);throw new Exception("Cancellation was ignored.");}catch(OperationCanceledException){}}
        string? recovered=await tiny.RecognizeAsync(pack,reference.Samples,"en",CancellationToken.None);
        if((recovered??"")!=reference.Meta.Mac)throw new Exception("Tiny recovery changed accepted output.");
        if(!mini)
        {
            var clock=Stopwatch.StartNew();
            var value=await tiny.RecognizeAsync(pack,repeated,"en",CancellationToken.None);
            int phrases=System.Text.RegularExpressions.Regex.Matches(value??"", "Not today",System.Text.RegularExpressions.RegexOptions.IgnoreCase).Count;
            Console.WriteLine(JsonSerializer.Serialize(new{engine="tiny-long",samples=repeated.Length,expected=45,phrases,ms=clock.Elapsed.TotalMilliseconds}));
            if(phrases!=45)throw new Exception("Long derived speech omitted a repeated phrase.");
        }
        await tiny.UnloadAsync();if(tiny.IsLoaded)throw new Exception("Tiny did not unload.");
        Console.WriteLine($"TINY_MATCH_MAC {exact}/{audio.Count} CANCEL_REUSE_PASS");
        if(mini||!compareWhisper)return;
        using var other=new WhisperRecognizer();
        foreach(var (f,pcm) in audio)
        {
            var clock=Stopwatch.StartNew();
            var value=await other.RecognizeAsync(whisper,pcm,f.Lang,CancellationToken.None);
            Console.WriteLine(JsonSerializer.Serialize(new{engine="whisper",f.Name,f.Gold,text=value??"",ms=clock.Elapsed.TotalMilliseconds}));
        }
        await other.UnloadAsync();
        Console.WriteLine("TINY_ACCEPTANCE_PASS");
    }
}
