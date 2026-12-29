using Kat.Core;
using System.Text.Json;

internal static class AdaptiveSpeechAcceptance
{
    static void Need(bool condition,string message){if(!condition)throw new Exception(message);}
    internal static void Policy()
    {
        AdaptiveRecognition.Score Score(string id,int errors,long warm,long cold=0,int critical=0)=>new(id,errors,100,critical,5,5,warm,cold,warm,0.2,100);
        string a=AutoSpeechPolicy.English,b=AutoSpeechPolicy.Compact;
        var empty=new Dictionary<string,double>();
        Need(AdaptiveRecognition.Choose(new[]{Score(a,2,200),Score(b,2,50)},a,empty)==b,"Equal quality did not select faster.");
        Need(AdaptiveRecognition.Choose(new[]{Score(a,2,200),Score(b,4,50)},a,empty)==b,"Material 2pp trade failed.");
        Need(AdaptiveRecognition.Choose(new[]{Score(a,2,200),Score(b,5,50)},a,empty)==a,"Inferior quality promoted without extreme benefit.");
        Need(AdaptiveRecognition.Choose(new[]{Score(a,2,2000),Score(b,7,50)},a,empty)==b,"Extreme 5pp trade failed.");
        Need(AdaptiveRecognition.Choose(new[]{Score(a,2,2000),Score(b,8,50)},a,empty)==a,"Quality gap exceeded.");
        Need(AdaptiveRecognition.Choose(new[]{Score(a,2,100),Score(b,0,1,critical:1)},a,empty)==a,"Critical failure promoted.");
        Need(AdaptiveRecognition.Choose(new[]{Score(a,0,100),Score(b,0,10)},a,new Dictionary<string,double>{{a,.03},{b,.07}})==a,"Broad floor ignored.");
        Need(AdaptiveRecognition.Choose(new[]{Score(a,0,1) with{Completed=4}},a,empty)==null,"Incomplete promoted.");
        Need(AdaptiveRecognition.Edits(AdaptiveRecognition.Tokens("Don't. НЕ"),AdaptiveRecognition.Tokens("DON’T не"))==0,"Common normalization.");
        Need(AdaptiveRecognition.Edits([],["слово"])==1&&AdaptiveRecognition.Edits(["a","b","c"],["a","d"])==2&&
            AdaptiveRecognition.Edits(["a","d"],["a","b","c"])==2,"Asymmetric edit distance.");
        var shortText=Enumerable.Repeat("x",1000).ToArray();
        var longText=Enumerable.Repeat("x",5000).ToArray();
        long start=GC.GetAllocatedBytesForCurrentThread();
        int edits=AdaptiveRecognition.Edits(shortText,longText);
        long allocated=GC.GetAllocatedBytesForCurrentThread()-start;
        Need(edits==4000&&allocated<16384&&AdaptiveRecognition.Edits(longText,shortText)==5000,"Calibration size limits or scratch buffers.");
        Console.WriteLine($"EDIT_DISTANCE_PASS allocated_bytes={allocated}");
        var device=new AutoSpeechPolicy.Device(16UL<<30,8UL<<30,8UL<<30,true);
        AutoSpeechPolicy.Candidate[] models=[new(a,true,false),new(b,true,false),new("Whisper",true,false)];
        Need(AutoSpeechPolicy.Resolve("en",device,models,b) is {Backend:"TinyASR",Calibrated:true,Fallback:false},"Measured route not honored.");
        Need(AutoSpeechPolicy.Resolve("en",device,models.Where(x=>x.Id!=b),b) is {Backend:AutoSpeechPolicy.English,Fallback:true,Calibrated:false},"Missing measured candidate fallback.");
        // A full calibration prefers Whisper. Below its cold-start
        // reserve both other models fit. Use their measured quality
        // instead of falling back to the first model in the catalog.
        const string ru=AutoSpeechPolicy.Russian,w=AutoSpeechPolicy.Whisper;
        AutoSpeechPolicy.Candidate[] russian=[new(ru,true,false),new(w,true,false),new(b,true,false)];
        var profile=new AdaptiveRecognition.Profile("test",w,[Score(ru,12,100),Score(w,1,100),Score(b,3,100)]);
        var tight=device with{Available=1UL<<30};
        Need(AdaptiveRecognition.Resolve("ru",device,russian,profile) is {Backend:w,Fallback:false,Calibrated:true},"Measured winner changed without memory pressure.");
        Need(AdaptiveRecognition.Resolve("ru",tight,russian,profile) is {Backend:AutoSpeechPolicy.Compact,Fallback:true,Calibrated:true},"Measured fallback quality lost under RAM pressure.");
        Need(AdaptiveRecognition.Resolve("ru",device with{Commit=1UL<<30},russian,profile)?.Backend==b,"Commit pressure ignored.");
        Need(AdaptiveRecognition.Resolve("ru",tight,russian.Select(x=>x.Id==w?x with{Loaded=true}:x),profile)?.Backend==w,"Loaded reserve ignored.");
        Need(AdaptiveRecognition.Resolve("ru",tight,russian,null)?.Backend==ru,"Unmeasured baseline changed.");
        var failed=profile with{Scores=[Score(ru,12,100),Score(w,1,100),Score(b,0,10,critical:1)]};
        Need(AdaptiveRecognition.Resolve("ru",tight,russian,failed)?.Backend==ru,"Failed calibration candidate used as fallback.");
        Need(!AdaptiveRecognition.Safe(Score(ru,0,-1))&&!AdaptiveRecognition.Safe(Score(ru,0,100) with{TailMs=90}),"Invalid measured timing accepted for fallback.");
        Need(!AdaptiveRecognition.Supports("uk")&&!AdaptiveRecognition.Supports("de"),"Unqualified route admitted.");
        Need(AdaptiveRecognition.QualifiedPrior(a)&&AdaptiveRecognition.QualifiedPrior(b)&&AdaptiveRecognition.QualifiedPrior(AutoSpeechPolicy.Russian)&&AdaptiveRecognition.QualifiedPrior(AutoSpeechPolicy.Whisper)&&!AdaptiveRecognition.QualifiedPrior("parakeet-v3-int8-20261214"),"Qualified model pins.");
        Need(AdaptiveRecognition.IdleCpuAllowed(new AdaptiveRecognition.CpuSample(10,20),new AdaptiveRecognition.CpuSample(60,100))&&!AdaptiveRecognition.IdleCpuAllowed(new AdaptiveRecognition.CpuSample(10,20),new AdaptiveRecognition.CpuSample(20,100))&&
            !AdaptiveRecognition.IdleCpuAllowed(null,new AdaptiveRecognition.CpuSample(60,100))&&!AdaptiveRecognition.IdleCpuAllowed(new AdaptiveRecognition.CpuSample(10,20),new AdaptiveRecognition.CpuSample(9,100)),"Idle CPU admission.");
        Console.WriteLine("ADAPTIVE_ASR_POLICY_PASS quality/critical/completeness/broad floor, material/extreme speed, measured/fallback readiness, no new language promotion.");
    }
    internal static async Task Actual(string language,bool full=false)
    {
        string[] paths=new[]{"-fast","-all"}.Select(x=>Path.Combine(VoxPackage.StorageRoot,"asr-calibration-"+language+x+".json")).ToArray();
        var prior=paths.Select(p=>File.Exists(p)?File.ReadAllBytes(p):null).ToArray();
        try{
            foreach(string path in paths)if(File.Exists(path))File.Delete(path);
            Need(AdaptiveRecognition.CanRun(language,full),"Verified calibration plan unavailable.");
            var profile=await AdaptiveRecognition.Run(language,full,null,CancellationToken.None);
            Need(profile!=null&&profile.Scores.Length>=2&&profile.Scores.All(s=>s.Completed==5),"Incomplete profile.");
            Need(profile!.Winner!=null&&AdaptiveRecognition.Current(language)?.Key==profile.Key,"Valid measured selection missing.");
            var selected=RecognitionRoute.Select(language,null,null,null);
            Need(selected is {Calibrated:true}&&selected.Backend==profile.Winner,"Actual Auto didn't select measured winner.");
            foreach(var score in profile.Scores)Console.WriteLine(JsonSerializer.Serialize(new{language,full,score}));
            Console.WriteLine("ADAPTIVE_ASR_REAL_WINNER "+language+" "+profile.Winner);
            var expected=File.ReadAllBytes(paths[full?1:0]);
            using(var cancel=new CancellationTokenSource(30)){
                try{await AdaptiveRecognition.Run(language,true,null,cancel.Token);}catch(OperationCanceledException){}
            }
            Need(expected.SequenceEqual(File.ReadAllBytes(paths[full?1:0]))&&AdaptiveRecognition.Current(language)?.Winner==profile.Winner,"Cancelled rerun altered completed profile.");
            File.WriteAllBytes(paths[full?1:0],JsonSerializer.SerializeToUtf8Bytes(profile with{Key=new string('0',64)}));
            Need(AdaptiveRecognition.Current(language)==null,"Mismatched calibration key accepted.");
            File.WriteAllBytes(paths[full?1:0],JsonSerializer.SerializeToUtf8Bytes(profile with{Winner="parakeet-v3-int8-20261214"}));
            Need(AdaptiveRecognition.Current(language)==null,"Unqualified cached winner accepted.");
            File.WriteAllBytes(paths[full?1:0],expected);
            Need(AdaptiveRecognition.Current(language)?.Winner==profile.Winner,"Valid profile did not reload.");
            Console.WriteLine("ADAPTIVE_ASR_REAL_PROFILE_PASS "+language);
        }finally{
            for(int i=0;i<paths.Length;i++){
                if(prior[i]!=null)File.WriteAllBytes(paths[i],prior[i]!);
                else if(File.Exists(paths[i]))File.Delete(paths[i]);
            }
        }
        Console.WriteLine("ADAPTIVE_ASR_CACHE_RESTORED "+language);
    }
}
