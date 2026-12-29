namespace Kat.Core;

/// Current Kat Mac reference: Voice Auto selects the best qualified local
/// recognizer/translator, not a network route. Only explicit Online may
/// send recognized speech text; neither policy accepts PCM or file paths.
public static class VoiceTranslationAccess
{
    public static TranslationAccess Effective(TranslationAccess requested)=>requested==TranslationAccess.Online?TranslationAccess.Online:TranslationAccess.Offline;
    public static bool RequiresLocal(TranslationAccess requested)=>Effective(requested)==TranslationAccess.Offline;
    public static void CheckBeforeCapture(TranslationAccess requested,bool transcriptApproved,Func<bool> connected)
    {
        if(RequiresLocal(requested))return;
        if(!transcriptApproved)throw new PlanException(PlanProblem.Denied);
        if(!connected())throw new PlanException(PlanProblem.SignedOut);
    }
    public static Task<(string result,bool online)> TranslateAsync(TranslationAccess requested,bool transcriptApproved,string transcript,Language source,Language target,
        Func<string,Language,Language,CancellationToken,Task<string>> network,Func<CancellationToken,Task<string>> local,CancellationToken token)
    {
        if(string.IsNullOrWhiteSpace(transcript))throw new ArgumentException("Recognized speech text required.");
        return PlanRouting.TextAsync(Effective(requested),transcriptApproved,t=>{
            if(!PlanLanguages.Supports(source.Code)||!PlanLanguages.Supports(target.Code))throw new PlanException(PlanProblem.Unavailable);
            return network(transcript,source,target,t);
        },local,null,token);
    }
}
