namespace Kat.Core;

// The current Apple selectable order is VoxNexus then Index9B. Auto resolves
// installed compatible candidates before proposing a package; explicit Vox
// changes route for an unsupported pair, never the saved user's choice.
public enum TranslationModelPreference { Auto, VoxNexus, Index9B }
public enum TranslationBackend { VoxNexus, Index9B }
public readonly record struct TranslationModelAvailability(bool VoxAvailable,bool IndexAvailable,bool VoxReady,bool IndexReady);
public readonly record struct TranslationModelDecision(TranslationBackend Backend,bool Ready);
public readonly record struct TranslationTextProbe(TranslationAccess Access,Language? LocalSource,bool Passthrough);
public static class TranslationModelRouting
{
    private static readonly System.Text.UTF8Encoding StrictUtf8=new(false,true);
    public static Task<TranslationTextProbe> ProbeTextAsync(string input,Language source,Language target,
        TranslationAccess access,bool includeIndex,CancellationToken token,bool twoWay=false)=>
        ProbeTextAsync(input,source,target,access,includeIndex,token,twoWay,TextLanguageDetector.DetectAsync);

    // Identify an automatic source before proposing an offline package. Keep
    // the original source for a remote request and let the existing two-way
    // resolver own direction changes. A failed/uncertain optional detection
    // must not suppress an otherwise available online translation.
    internal static async Task<TranslationTextProbe> ProbeTextAsync(string input,Language source,Language target,
        TranslationAccess access,bool includeIndex,CancellationToken token,bool twoWay,
        Func<string,CancellationToken,bool,Task<Language?>> detect)
    {
        token.ThrowIfCancellationRequested();
        Language? local=source.Code=="auto"?null:source;
        if(access==TranslationAccess.Online)return new(access,local,false);
        // A list of literal data has no reliable source language. Keep the
        // user's selector, including Auto, without loading LID or a translator.
        // Explicit Online still follows its own authorization and validation.
        if(input.Length<=100_000&&IndexLanguages.Supports(target.Code)&&
           (source.Code=="auto"||IndexLanguages.Supports(source.Code))&&
           (input.Length<=4096?VoxTranslator.Verbatim(input):await Task.Run(()=>VoxTranslator.Verbatim(input),token).ConfigureAwait(false))){
            token.ThrowIfCancellationRequested();
            ValidatePassthrough(input);
            return new(TranslationAccess.Offline,source,true);
        }
        if(twoWay)return new(access,local,false);
        if(local==null){
            try{local=await detect(input,token,includeIndex).ConfigureAwait(false);}
            catch(Exception e) when(e is IOException or InvalidDataException or UnauthorizedAccessException
                or DllNotFoundException or BadImageFormatException or EntryPointNotFoundException){local=null;}
            token.ThrowIfCancellationRequested();
        }
        bool unchanged=local!=null&&local.Code==target.Code&&IndexLanguages.Supports(target.Code);
        if(unchanged)ValidatePassthrough(input);
        if(unchanged||!PlanLanguages.Supports(target.Code)||(local!=null&&!PlanLanguages.Supports(local.Code)))
            access=TranslationAccess.Offline;
        return new(access,local,unchanged);
    }

    private static void ValidatePassthrough(string input)
    {
        if(input.Length>100_000)throw new PlanException(PlanProblem.TooLarge);
        if(input.Contains('\0')||string.IsNullOrWhiteSpace(input))throw new PlanException(PlanProblem.Invalid);
        try{_=StrictUtf8.GetByteCount(input);}
        catch(System.Text.EncoderFallbackException){throw new PlanException(PlanProblem.Invalid);}
    }

    public static bool Supports(TranslationBackend backend,string source,string target)
    {
        if(source=="auto")source=target; // initial seed, resolve again after local identification.
        return backend==TranslationBackend.VoxNexus
            ? VoxPackage.Supports(source)&&VoxPackage.Supports(target)
            : IndexLanguages.Supports(source)&&IndexLanguages.Supports(target);
    }
    public static TranslationModelDecision? Resolve(TranslationModelPreference preference,string source,string target,TranslationModelAvailability availability)
    {
        TranslationModelDecision? Candidate(TranslationBackend backend)
        {
            bool vox=backend==TranslationBackend.VoxNexus;
            if(!(vox?availability.VoxAvailable:availability.IndexAvailable)||!Supports(backend,source,target))return null;
            return new(backend,vox?availability.VoxReady:availability.IndexReady);
        }
        var compact=Candidate(TranslationBackend.VoxNexus);
        var index=Candidate(TranslationBackend.Index9B);
        if(preference==TranslationModelPreference.Index9B)return index;
        if(preference==TranslationModelPreference.Auto||source=="auto")
        {
            if(compact is {Ready:true})return compact;
            if(index is {Ready:true})return index;
        }
        return compact??index;
    }
    public static bool QualitySwitchEnabled(string source,string target,TranslationModelAvailability availability,bool online,bool busy)
        => !online&&!busy&&availability.VoxAvailable&&availability.IndexAvailable&&availability.VoxReady&&availability.IndexReady&&
            Supports(TranslationBackend.VoxNexus,source,target)&&Supports(TranslationBackend.Index9B,source,target);
    // Previous Windows builds used a binary setting; the explicit true/false
    // are preserved, absence means Auto (same default as Apple).
    public static TranslationModelPreference Restore(string? current,string? legacy)
        => current switch{
            nameof(TranslationModelPreference.Auto)=>TranslationModelPreference.Auto,
            nameof(TranslationModelPreference.VoxNexus)=>TranslationModelPreference.VoxNexus,
            nameof(TranslationModelPreference.Index9B)=>TranslationModelPreference.Index9B,
            _=>legacy switch{"1"=>TranslationModelPreference.Index9B,"0"=>TranslationModelPreference.VoxNexus,_=>TranslationModelPreference.Auto}
        };
}
