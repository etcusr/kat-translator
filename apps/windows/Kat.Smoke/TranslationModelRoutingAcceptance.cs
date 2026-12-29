using Kat.Core;

namespace Kat.Smoke;
internal static class TranslationModelRoutingAcceptance
{
    private static void Capability()
    {
        const ulong GiB=1UL<<30;
        string fast=IndexTranslator.OptimizedBackend,portable=IndexTranslator.PortableBackend;
        double? Never(string _)=>throw new Exception("Ineligible device or missing model read a benchmark.");
        var low=IndexCapability.Evaluate(true,8*GiB,false,false,Never,out _);
        if(low.available||low.ready||!low.reason.Contains("11.5")||
           IndexCapability.Evaluate(true,8*GiB,true,false,Never,out _).available||
           IndexCapability.Evaluate(false,16*GiB,true,true,Never,out _).available)
            throw new Exception("Ineligible Index setup offered.");
        var plan=LanguageSetupPlan.Build("fi",new[]{"en"},false,false,false,false,"Auto",false,false,false,false,false,
            translationPreference:TranslationModelPreference.Auto,
            translationAvailability:new TranslationModelAvailability(true,low.available,true,low.ready));
        if(plan.Requirements.Count!=0||plan.Unsupported.Count!=1)throw new Exception("8 GiB machine asked to acquire Index.");
        if(IndexCapability.Evaluate(true,11*GiB+GiB/2,false,false,Never,out _) is not {available:true,ready:false})
            throw new Exception("Eligible Index download suppressed.");
        var reads=new List<string>();
        double? Read(string backend){reads.Add(backend);return backend==portable?6:5.99;}
        var measured=IndexCapability.Evaluate(true,16*GiB,true,true,Read,out var passing);
        if(!measured.ready||!reads.SequenceEqual(new[]{fast,portable})||!passing.SequenceEqual(new[]{portable}))
            throw new Exception("Receipt reread or wrong backend admitted.");
        reads.Clear();
        measured=IndexCapability.Evaluate(true,16*GiB,true,true,b=>{reads.Add(b);return null;},out passing);
        if(measured.ready||!measured.available||passing.Length!=0||!reads.SequenceEqual(new[]{fast,portable}))
            throw new Exception("Stale receipt survived a new check.");
    }

    private static async Task TextProbes()
    {
        Language Get(string code)=>IndexLanguages.All.Single(x=>x.Code==code);
        var auto=TextLanguageDetector.Automatic;
        var en=Get("en");var fi=Get("fi");var ru=Get("ru");
        const string input="\tPlease keep these spaces.\r\n";
        const TranslationAccess local=TranslationAccess.Offline,remote=TranslationAccess.Online,both=TranslationAccess.Automatic;
        int reads=0;
        Language? answer=fi;
        Task<Language?> Detect(string text,CancellationToken cancel,bool broad){
            if(text!=input||!broad)throw new Exception("Changed detector input or scope.");
            reads++;return Task.FromResult(answer);
        }
        Task<TranslationTextProbe> Probe(TranslationAccess mode,Language source,bool twoWay=false)=>
            TranslationModelRouting.ProbeTextAsync(input,source,en,mode,true,default,twoWay,Detect);
        if((await Probe(remote,auto))!=new TranslationTextProbe(remote,null,false)||
           (await Probe(remote,en))!=new TranslationTextProbe(remote,en,false)||
           (await Probe(both,en,true))!=new TranslationTextProbe(both,en,false)||
           (await Probe(both,en))!=new TranslationTextProbe(local,en,true)||
           (await Probe(local,en))!=new TranslationTextProbe(local,en,true)||
           (await Probe(both,fi))!=new TranslationTextProbe(local,fi,false)||reads!=0)
            throw new Exception("Unexpected local detection or changed explicit access.");
        if((await Probe(both,auto))!=new TranslationTextProbe(local,fi,false)||reads!=1)
            throw new Exception("Missed Index-only direction.");
        answer=ru;
        if((await Probe(both,auto))!=new TranslationTextProbe(both,ru,false)||reads!=2)
            throw new Exception("Online-compatible direction forced offline.");
        answer=en;
        if((await Probe(both,auto))!=new TranslationTextProbe(local,en,true)||reads!=3)
            throw new Exception("Identical detected language needs no model.");
        answer=null;
        if((await Probe(both,auto))!=new TranslationTextProbe(both,null,false)||
           (await Probe(local,auto))!=new TranslationTextProbe(local,null,false)||reads!=5)
            throw new Exception("Uncertain source was guessed.");
        var unavailable=await TranslationModelRouting.ProbeTextAsync(input,auto,en,both,true,default,false,
            (_,_,_)=>throw new DllNotFoundException());
        if(unavailable!=new TranslationTextProbe(both,null,false))throw new Exception("Missing LID suppressed Auto.");
        const string data=" \thttps://example.org/invoice?order=42\r\nhelp@example.org\t−12.50%  ";
        foreach(var value in new[]{data,"№ 123 456",new string('7',100000)}){
            foreach(var selection in new[]{auto,fi,ru}){
                var pass=await TranslationModelRouting.ProbeTextAsync(value,selection,en,both,true,default,false,Detect);
                if(pass!=new TranslationTextProbe(local,selection,true))throw new Exception("Data-only input requires a language or a model.");
            }
        }
        if(await TranslationModelRouting.ProbeTextAsync(data,auto,en,remote,true,default,false,Detect)!=new TranslationTextProbe(remote,null,false)||
           await TranslationModelRouting.ProbeTextAsync(data,ru,en,local,true,default,true,Detect)!=new TranslationTextProbe(local,ru,true)||
           (await TranslationModelRouting.ProbeTextAsync(data+" Please check",ru,en,both,true,default,false,Detect)).Passthrough||reads!=5)
            throw new Exception("Literal routing changed explicit Online, skipped prose or invoked LID.");
        foreach(string bad in new[]{"a\0b","\ud800",new string('x',100001)}){
            try{
                await TranslationModelRouting.ProbeTextAsync(bad,en,en,local,true,default);
                throw new Exception("Passthrough bypassed text validation.");
            }catch(PlanException e) when(e.Problem is PlanProblem.Invalid or PlanProblem.TooLarge){}
        }
        try{
            await TranslationModelRouting.ProbeTextAsync(input,auto,en,both,true,new CancellationToken(true),false,Detect);
            throw new Exception("Cancelled detection continued.");
        }catch(OperationCanceledException){}
        Console.WriteLine("TEXT_PROBE_PASS explicit, two-way, Auto, Index-only, uncertain, missing detector, identity, limits and cancellation.");
    }

    public static void Run()
    {
        Capability();
        TextProbes().GetAwaiter().GetResult();
        var both=new TranslationModelAvailability(true,true,true,true);
        var onlyIndex=both with{VoxReady=false};
        var onlyVox=both with{IndexReady=false};
        var absent=both with{VoxReady=false,IndexReady=false};
        var noIndex=onlyVox with{IndexAvailable=false};
        void Route(TranslationModelPreference p,string s,string t,TranslationModelAvailability a,TranslationBackend? backend,bool ready=false)
        {
            var result=TranslationModelRouting.Resolve(p,s,t,a);
            if(result?.Backend!=backend||(backend.HasValue&&result?.Ready!=ready))throw new Exception($"Route mismatch: {p} {s}/{t} {result}");
        }
        Route(TranslationModelPreference.Auto,"en","ru",both,TranslationBackend.VoxNexus,true);
        Route(TranslationModelPreference.Auto,"en","ru",onlyIndex,TranslationBackend.Index9B,true);
        Route(TranslationModelPreference.Auto,"en","ru",onlyVox,TranslationBackend.VoxNexus,true);
        Route(TranslationModelPreference.Auto,"en","ru",absent,TranslationBackend.VoxNexus);
        Route(TranslationModelPreference.VoxNexus,"en","ru",onlyIndex,TranslationBackend.VoxNexus);
        Route(TranslationModelPreference.VoxNexus,"auto","ru",onlyIndex,TranslationBackend.Index9B,true);
        Route(TranslationModelPreference.Auto,"auto","ru",both,TranslationBackend.VoxNexus,true);
        Route(TranslationModelPreference.Auto,"fi","ru",both,TranslationBackend.Index9B,true);
        Route(TranslationModelPreference.VoxNexus,"ru","fi",both,TranslationBackend.Index9B,true);
        Route(TranslationModelPreference.Auto,"fi","ru",onlyVox,TranslationBackend.Index9B);
        Route(TranslationModelPreference.VoxNexus,"fi","ru",noIndex,null);
        Route(TranslationModelPreference.Index9B,"en","ru",onlyVox,TranslationBackend.Index9B);
        Route(TranslationModelPreference.Index9B,"en","ru",noIndex,null);
        Route(TranslationModelPreference.Auto,"zz","ru",both,null);
        foreach(var p in Enum.GetValues<TranslationModelPreference>())
            if(TranslationModelRouting.Restore(p.ToString(),"1")!=p)throw new Exception("Explicit preference changed.");
        if(TranslationModelRouting.Restore(null,null)!=TranslationModelPreference.Auto||
           TranslationModelRouting.Restore(null,"1")!=TranslationModelPreference.Index9B||
           TranslationModelRouting.Restore(null,"0")!=TranslationModelPreference.VoxNexus)
            throw new Exception("Legacy translation preference migration changed.");
        if(!TranslationModelRouting.QualitySwitchEnabled("en","ru",both,false,false)||
           TranslationModelRouting.QualitySwitchEnabled("fi","ru",both,false,false)||
           TranslationModelRouting.QualitySwitchEnabled("en","ru",onlyIndex,false,false)||
           TranslationModelRouting.QualitySwitchEnabled("en","ru",onlyVox,false,false)||
           TranslationModelRouting.QualitySwitchEnabled("en","ru",both,true,false)||
           TranslationModelRouting.QualitySwitchEnabled("en","ru",both,false,true))
            throw new Exception("Apple two-ready quality switch gate mismatch.");
        var plan=LanguageSetupPlan.Build("en",new[]{"ru","fi"},false,false,false,false,"Auto",false,false,false,false,false,
            translationPreference:TranslationModelPreference.Auto,translationAvailability:both);
        if(plan.Unsupported.Count!=0||!plan.Requirements.Select(x=>x.Id).Order().SequenceEqual(new[]{"index","vox"}))
            throw new Exception("Mixed pair setup lacks exact compact and Index requirements.");
        plan=LanguageSetupPlan.Build("en",new[]{"ru","fi"},false,false,false,false,"Auto",false,false,false,false,false,
            translationPreference:TranslationModelPreference.Auto,translationAvailability:onlyIndex);
        if(plan.Unsupported.Count!=0||!plan.Requirements.Select(x=>x.Id).SequenceEqual(new[]{"index"}))
            throw new Exception("Ready Index-only installation incorrectly requests Vox acquisition.");
        Console.WriteLine("TRANSLATION_MODEL_ROUTING_POLICY_PASS Auto ready-first, explicit Vox compatible pair preserved/unsupported Index, manual Index no fallback, automatic source seed/resolution, both-ready quality toggle, legacy migration.");
    }
}
