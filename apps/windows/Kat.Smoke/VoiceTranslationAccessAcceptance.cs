using Kat.Core;

namespace Kat.Smoke;
internal static class VoiceTranslationAccessAcceptance
{
    internal static async Task Run()
    {
        var from=VoxPackage.Languages.Single(l=>l.Code=="en");var to=VoxPackage.Languages.Single(l=>l.Code=="ru");
        const string speech="Not today.";int connected=0,local=0,remote=0;
        bool Connected(){connected++;return true;}
        Task<string> Local(CancellationToken t){t.ThrowIfCancellationRequested();local++;return Task.FromResult("local");}
        Task<string> Remote(string input,Language source,Language target,CancellationToken t){
            t.ThrowIfCancellationRequested();if(input!=speech||source!=from||target!=to)throw new Exception("Unexpected transcript payload.");remote++;return Task.FromResult("remote");
        }
        foreach(var mode in new[]{TranslationAccess.Offline,TranslationAccess.Automatic}){
            VoiceTranslationAccess.CheckBeforeCapture(mode,false,()=>throw new Exception("Local route read account."));
            if(await VoiceTranslationAccess.TranslateAsync(mode,true,speech,from,to,Remote,Local,CancellationToken.None)!=("local",false))
                throw new Exception("Voice Auto or Offline used network.");
        }
        try{VoiceTranslationAccess.CheckBeforeCapture(TranslationAccess.Online,false,Connected);throw new Exception("Online recorded without transcript consent.");}catch(PlanException e) when(e.Problem==PlanProblem.Denied){}
        if(connected!=0||remote!=0||local!=2)throw new Exception("Unapproved or Auto account/network call.");
        try{VoiceTranslationAccess.CheckBeforeCapture(TranslationAccess.Online,true,()=>false);throw new Exception("Online recorded when signed out.");}catch(PlanException e) when(e.Problem==PlanProblem.SignedOut){}
        VoiceTranslationAccess.CheckBeforeCapture(TranslationAccess.Online,true,Connected);
        if(await VoiceTranslationAccess.TranslateAsync(TranslationAccess.Online,true,speech,from,to,Remote,Local,CancellationToken.None)!=("remote",true)||connected!=1||remote!=1)
            throw new Exception("Online exact transcript route failed.");
        try{await VoiceTranslationAccess.TranslateAsync(TranslationAccess.Online,false,speech,from,to,Remote,Local,CancellationToken.None);throw new Exception("Unapproved network.");}catch(PlanException e) when(e.Problem==PlanProblem.Denied){}
        foreach(var problem in new[]{PlanProblem.Network,PlanProblem.Refused,PlanProblem.SignedOut}){
            try{await VoiceTranslationAccess.TranslateAsync(TranslationAccess.Online,true,speech,from,to,(_,_,_,_)=>throw new PlanException(problem),Local,CancellationToken.None);throw new Exception("Online fell back.");}
            catch(PlanException e) when(e.Problem==problem){}
        }
        using var cancel=new CancellationTokenSource();cancel.Cancel();
        try{await VoiceTranslationAccess.TranslateAsync(TranslationAccess.Online,true,speech,from,to,Remote,Local,cancel.Token);throw new Exception("Cancelled route continued.");}catch(OperationCanceledException){}
        if(local!=2||remote!=1)throw new Exception("Unexpected local/remote retry.");
        Console.WriteLine("VOICE_TRANSLATION_ACCESS_PASS Offline/Auto local regardless of account/consent; explicit Online separate consent/connected before capture, exact recognized text+language IDs only, no silent fallback, cancellation.");
    }
}
