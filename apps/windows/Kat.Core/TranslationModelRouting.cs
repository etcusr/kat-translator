namespace Kat.Core;

// The current Apple selectable order is VoxNexus then Index9B. Auto resolves
// installed compatible candidates before proposing a package; explicit Vox
// changes route for an unsupported pair, never the saved user's choice.
public enum TranslationModelPreference { Auto, VoxNexus, Index9B }
public enum TranslationBackend { VoxNexus, Index9B }
public readonly record struct TranslationModelAvailability(bool VoxAvailable,bool IndexAvailable,bool VoxReady,bool IndexReady);
public readonly record struct TranslationModelDecision(TranslationBackend Backend,bool Ready);
public static class TranslationModelRouting
{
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
