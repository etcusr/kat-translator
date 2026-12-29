namespace Kat.Core;

public sealed record SetupRequirement(string Id,string Name,long TransferBytes,Func<CancellationToken,Task> Verify,Func<IProgress<long>?,CancellationToken,Task>? Download,string? ConsentKey=null,Func<IProgress<long>?,CancellationToken,Task>? LocalInstall=null,Func<IProgress<long>?,CancellationToken,DownloadPauseControl,Task>? PausableDownload=null);
public sealed record SetupPlan(IReadOnlyList<SetupRequirement> Requirements,IReadOnlyList<string> Unsupported);
/// Planning has no side effects. Keep model identities and Auto choices from
/// the same verified catalog as the actual runtime; never guess coverage.
public static class LanguageSetupPlan
{
    // Consent is bound to the exact package revision, including every transfer
    // identity, not to a display label or an installation path.
    public static string TransferIdentity(IEnumerable<DownloadModel> models)
    {
        var identities=models.Select(x=>new[]{x.Url.AbsoluteUri,x.Bytes.ToString(System.Globalization.CultureInfo.InvariantCulture),x.Sha256.ToLowerInvariant()})
            .OrderBy(x=>x[0],StringComparer.Ordinal).ThenBy(x=>x[1],StringComparer.Ordinal).ThenBy(x=>x[2],StringComparer.Ordinal).ToArray();
        return Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(System.Text.Json.JsonSerializer.SerializeToUtf8Bytes(identities)));
    }
    public static bool CanDownloadAutomatically(IEnumerable<SetupRequirement> missing,IReadOnlySet<string> approved,bool unrestricted)
    {
        var pending=missing.ToArray();
        return unrestricted&&pending.Length>0&&pending.All(x=>x.Download!=null&&x.ConsentKey!=null&&approved.Contains(x.ConsentKey));
    }
    private static SetupRequirement File(DownloadModel model,string id)=>new(id,model.Name,model.Bytes,t=>ModelDownload.VerifyAsync(model,t),(p,t)=>ModelDownload.InstallAsync(model,p,t),TransferIdentity(new[]{model}),PausableDownload:(p,t,c)=>ModelDownload.InstallAsync(model,p,t,c));
    private static SetupRequirement Nemo(NemoModelPack pack)=>new(pack.Id,pack.Title,pack.Bytes,pack.VerifyAsync,(p,t)=>pack.DownloadAsync(p,t),TransferIdentity(pack.Downloads),PausableDownload:(p,t,c)=>pack.DownloadAsync(p,t,c));
    public static SetupPlan Build(string primary,IEnumerable<string> targets,bool index,bool speech,bool images,bool voices,string recognition,bool speechRuntime,bool tinyRuntime,bool nemoRuntime,bool ocrRuntime,bool voiceRuntime,bool requiredCurrentPair=false,bool requiresTranslation=true,bool includeReverse=false,bool bundledVox=false,TranslationModelPreference? translationPreference=null,TranslationModelAvailability? translationAvailability=null,bool automaticSpeechSource=false)
    {
        var languages=new[]{primary}.Concat(targets).Distinct(StringComparer.Ordinal).ToArray();
        if(languages.Length<2||languages.Length>16)throw new ArgumentException("Choose 1–15 distinct target languages.");
        var requirements=new Dictionary<string,SetupRequirement>();var unsupported=new List<string>();
        void Add(SetupRequirement model)=>requirements.TryAdd(model.Id,model);
        if(requiresTranslation){
            if(translationPreference.HasValue&&translationAvailability.HasValue)
            {
                foreach(string target in languages.Skip(1))
                {
                    var route=TranslationModelRouting.Resolve(translationPreference.Value,primary,target,translationAvailability.Value);
                    if(route==null){unsupported.Add("MT: "+primary+" → "+target);continue;}
                    if(route.Value.Backend==TranslationBackend.Index9B)Add(File(ModelDownload.Index,"index"));
                    else Add(new("vox","VoxNexus · Q4_0",VoxPackage.Bytes,t=>VoxPackage.VerifyAsync(VoxPackage.InstalledPath,t),null,LocalInstall:bundledVox?VoxBundledPackage.InstallAsync:null));
                }
            }
            else{
                bool supported=languages.All(index?IndexLanguages.Supports:VoxPackage.Supports);
                if(!supported)unsupported.Add("MT: "+string.Join(", ",languages.Where(l=>!(index?IndexLanguages.Supports(l):VoxPackage.Supports(l)))));
                else if(index)Add(File(ModelDownload.Index,"index"));
                else Add(new("vox","VoxNexus · Q4_0",VoxPackage.Bytes,t=>VoxPackage.VerifyAsync(VoxPackage.InstalledPath,t),null,LocalInstall:bundledVox?VoxBundledPackage.InstallAsync:null));
            }
        }
        if(speech&&automaticSpeechSource)
        {
            if(speechRuntime&&RecognitionRoute.SupportsAutomaticLanguage(recognition))Add(File(ModelDownload.Whisper,"whisper"));
            else unsupported.Add("ASR: auto");
        }
        else if(speech)
        {
            foreach(string l in (requiredCurrentPair&&!includeReverse?new[]{primary}:languages))
            {
                if(!speechRuntime||!RecognitionRoute.Supports(recognition,l)){unsupported.Add("ASR: "+l);continue;}
                if(recognition=="Auto")
                {
                    // Local Auto preference EN/RU has tested fast routes; also
                    // include Whisper fallback, but never v3 or unsupported Tiny.
                    if(!WhisperRecognizer.Supports(l)){unsupported.Add("ASR: "+l);continue;}
                    if(requiredCurrentPair)
                    {
                        // A deliberate use of an unavailable route needs one
                        // admitted package, not every optional fallback.
                        if(RecognitionRoute.Ready("Auto",l))continue;
                        var device=AutoSpeechPolicy.Current();
                        var candidates=AutoSpeechPolicy.Candidates(l).Where(id=>AdaptiveRecognition.QualifiedPrior(id)&&
                            (id=="Whisper"?speechRuntime:id=="TinyASR"?tinyRuntime:nemoRuntime));
                        var route=candidates.FirstOrDefault(id=>AutoSpeechPolicy.Admitted(id,device));
                        if(route=="Whisper")Add(File(ModelDownload.Whisper,"whisper"));
                        else if(route=="TinyASR"&&TinyPackages.All.FirstOrDefault(x=>x.Slug=="en-ru-uk") is {} tiny)Add(File(tiny.Download,tiny.Id));
                        else if(route!=null&&NemoPackages.Find(route) is {} selected)Add(Nemo(selected));
                        else unsupported.Add("ASR: "+l);
                        continue;
                    }
                    Add(File(ModelDownload.Whisper,"whisper"));
                    if(nemoRuntime&&(l is "en" or "ru")&&NemoPackages.Find(l=="en"?AutoSpeechPolicy.English:AutoSpeechPolicy.Russian) is { } preferred)Add(Nemo(preferred));
                    if(tinyRuntime&&AdaptiveRecognition.Supports(l)&&TinyPackages.All.FirstOrDefault(x=>x.Slug=="en-ru-uk") is {} compact)Add(File(compact.Download,compact.Id));
                }
                else if(recognition=="Whisper")Add(File(ModelDownload.Whisper,"whisper"));
                else if(recognition=="TinyASR"&&tinyRuntime&&TinyPackages.ForLanguage(l) is { } pack)Add(File(pack.Download,pack.Id));
                else if(nemoRuntime&&NemoPackages.Find(recognition) is { } other)Add(Nemo(other));
                else unsupported.Add("ASR: "+l);
            }
        }
        if(images)foreach(string l in (requiredCurrentPair&&!includeReverse?new[]{primary}:languages))
        {
            if(!ocrRuntime||OcrPackages.ForLanguage(l) is not { } m){unsupported.Add("OCR: "+l);continue;}
            Add(File(ModelDownload.Detector,"ocr-detector"));
            Add(File(ModelDownload.OcrRecognitionModels.Single(x=>x.Path==m.Path),m.Id));
        }
        if(voices)foreach(string l in (requiredCurrentPair&&!includeReverse?languages.Skip(1):languages))
        {
            if(!voiceRuntime||!SpeechVoicePackage.Supports(l)){unsupported.Add("TTS: "+l);continue;}
            Add(new(SpeechVoicePackage.Id,SpeechVoicePackage.Download.Name,SpeechVoicePackage.ArchiveBytes,SpeechVoicePackage.VerifyAsync,(p,t)=>SpeechVoicePackage.DownloadAndInstallAsync(p,t),TransferIdentity(new[]{SpeechVoicePackage.Download}),PausableDownload:(p,t,c)=>SpeechVoicePackage.DownloadAndInstallAsync(p,t,c)));
        }
        return new(requirements.Values.ToArray(),unsupported);
    }
}
