using Kat.Core;

namespace Kat.Smoke;
internal static class TranslationModelRoutingAcceptance
{
    public static void Run()
    {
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
