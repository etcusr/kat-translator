namespace Kat.Core;

/// Explicit ASR choice only; no silent model/language downgrade.
public static class RecognitionRoute
{
    public static string Label(string choice)=>NemoPackages.Find(choice)?.Title??choice;
    public static bool Supports(string choice,string language)=>language=="auto"?SupportsAutomaticLanguage(choice):choice=="Auto"?WhisperRecognizer.Supports(language):NemoPackages.Find(choice) is { } nemo?nemo.Languages.Contains(language):choice=="TinyASR"?TinyPackages.ForLanguage(language)!=null:choice=="Whisper"&&WhisperRecognizer.Supports(language);
    public static bool Ready(string choice,string language,WhisperRecognizer? whisper=null,TinyRecognizer? tiny=null,NemoRecognizer? worker=null)=>language=="auto"?ReadyAutomaticLanguage(choice,whisper):choice=="Auto"?Select(language,whisper,tiny,worker)!=null:NemoPackages.Find(choice) is { } nemo?NemoRecognizer.RuntimeAvailable&&nemo.Present&&nemo.Languages.Contains(language):
        choice=="TinyASR"?TinyRecognizer.RuntimeAvailable&&TinyPackages.ForLanguage(language,true)!=null:
        choice=="Whisper"&&WhisperRecognizer.Supports(language)&&File.Exists(WhisperPackage.InstalledPath);
    public static bool SupportsAutomaticLanguage(string choice)=>choice is "Auto" or "Whisper";
    public static bool ReadyAutomaticLanguage(string choice,WhisperRecognizer? whisper=null)
        =>SupportsAutomaticLanguage(choice)&&TextLanguageDetector.Available&&WhisperReady()&&
          (choice=="Whisper"||AutoSpeechPolicy.Admitted("Whisper",AutoSpeechPolicy.Current(),whisper?.IsLoaded==true));
    public static async Task<DetectedSpeech?> RunAutomaticLanguage(string choice,WhisperRecognizer whisper,TinyRecognizer? tiny,NemoRecognizer? nemo,CapturedSpeech audio,CancellationToken token)
    {
        token.ThrowIfCancellationRequested();
        if(!SupportsAutomaticLanguage(choice))throw new SpeechLanguageUncertainException();
        // Release the other recognizers before checking memory for a fresh
        // multilingual Whisper. Never alter the user's selected ASR model.
        if(tiny!=null)await tiny.UnloadAsync();
        if(nemo!=null)await nemo.UnloadAsync();
        token.ThrowIfCancellationRequested();
        if(!ReadyAutomaticLanguage(choice,whisper))throw new AutoSpeechUnavailableException();
        return await LongRecordingRecognition.RunAutomatic(audio,(samples,cancel)=>whisper.RecognizeAutoAsync(WhisperPackage.InstalledPath,samples,cancel),token);
    }

    /// One local, ordered inference lane shared by the main and quick windows.
    /// Explicit Online still waits for the final authorized ASR transcript.
    public static async Task<(CapturedSpeech? Audio,LiveVoiceResult? Result)> RunLive(
        RecordingSession session,Func<Task<CapturedSpeech?>> acquire,
        string choice,WhisperRecognizer whisper,TinyRecognizer? tiny,NemoRecognizer? nemo,IndexTranslator? index,
        Language source,Language target,bool twoWay,TranslationAccess access,
        Action<AutoSpeechPolicy.Decision> onDecision,
        Func<string,Language,Language,CancellationToken,Task<string>> local,
        Action<LiveVoiceResult> preview,CancellationToken token)
    {
        async Task<DetectedSpeech?> Recognize(float[] samples,CancellationToken cancel)
        {
            // Index9B and the larger ASR models need not fit simultaneously.
            if(index!=null)await index.UnloadAsync();
            if(source.Code=="auto")
                return await RunAutomaticLanguage(choice,whisper,tiny,nemo,new(samples,false),cancel);
            Task<string?> Read(Language from)=>Run(choice,whisper,tiny,samples,from.Code,cancel,nemo,onDecision);
            var text=await Read(source);
            if(twoWay&&Ready(choice,target.Code,whisper,tiny,nemo)&&
                (text==null||(await TextLanguageDetector.DetectAsync(text,cancel,IndexTranslator.RuntimeAvailable))?.Code!=source.Code))
            {
                var other=await Read(target);
                if(other!=null&&(await TextLanguageDetector.DetectAsync(other,cancel,IndexTranslator.RuntimeAvailable))?.Code==target.Code)
                    return new(other,target.Code);
            }
            return text==null?null:new(text,source.Code);
        }
        Task<string> Translate(DetectedSpeech speech,CancellationToken cancel)
        {
            var from=source.Code=="auto"?VoxPackage.Languages.Single(l=>l.Code==speech.Language):source;
            var to=target;
            if(twoWay&&speech.Language==target.Code)(from,to)=(target,source);
            return local(speech.Text,from,to,cancel);
        }
        var capture=await LiveVoice.CaptureAsync(session,acquire,Recognize,
            VoiceTranslationAccess.RequiresLocal(access)?Translate:null,preview,token);
        if(source.Code=="auto"&&capture.Result?.Speech is { } speech&&
            (await TextLanguageDetector.DetectAsync(speech.Text,token))?.Code!=speech.Language)
            throw new SpeechLanguageUncertainException();
        return capture;
    }

    private static bool WhisperReady()
    {
        try{var file=new FileInfo(WhisperPackage.InstalledPath);return File.Exists(Path.Combine(AppContext.BaseDirectory,"KatWhisperRuntime.dll"))&&file.Exists&&file.Length==WhisperPackage.Bytes&&!file.Attributes.HasFlag(FileAttributes.ReparsePoint);}
        catch(IOException){return false;}catch(UnauthorizedAccessException){return false;}
    }
    public static AutoSpeechPolicy.Decision? Select(string language,WhisperRecognizer? whisper,TinyRecognizer? tiny,NemoRecognizer? nemo)
    {
        if(!WhisperRecognizer.Supports(language))return null;
        try{
            var candidates=new List<AutoSpeechPolicy.Candidate>();
            foreach(string id in AutoSpeechPolicy.Candidates(language)){
                if(!AdaptiveRecognition.QualifiedPrior(id))continue;
                if(NemoPackages.Find(id) is { } pack)candidates.Add(new(id,NemoRecognizer.RuntimeAvailable&&pack.Present&&pack.Languages.Contains(language),nemo?.LoadedId==id));
                else if(id=="Whisper")candidates.Add(new(id,WhisperReady(),whisper?.IsLoaded==true));
                else if(AdaptiveRecognition.Compact() is { } compact)candidates.Add(new(id,TinyRecognizer.RuntimeAvailable,tiny?.LoadedId==compact.Id));
            }
            var profile=AdaptiveRecognition.Current(language);
            if(profile!=null)candidates=candidates.Select(c=>profile.Scores.FirstOrDefault(x=>x.Id==c.Id) is {} measured&&!AdaptiveRecognition.Safe(measured)?c with{Ready=false}:c).ToList();
            return AutoSpeechPolicy.Resolve(language,AutoSpeechPolicy.Current(),candidates,profile?.Winner);
        }catch(IOException){return null;}catch(System.ComponentModel.Win32Exception){return null;}
    }
    public static async Task<string?> Run(string choice,WhisperRecognizer whisper,TinyRecognizer? tiny,float[] pcm,string language,CancellationToken token,NemoRecognizer? nemo=null,Action<AutoSpeechPolicy.Decision>? onDecision=null)
    {
        token.ThrowIfCancellationRequested();
        bool automatic=choice=="Auto";
        var decision=automatic?Select(language,whisper,tiny,nemo)??throw new AutoSpeechUnavailableException():new AutoSpeechPolicy.Decision(choice,false);
        choice=decision.Backend;onDecision?.Invoke(decision);
        if(NemoPackages.Find(choice) is { } packNemo)
        {
            if(nemo==null||!NemoRecognizer.RuntimeAvailable)throw new InvalidDataException("NeMo runtime unavailable.");
            await whisper.UnloadAsync();if(tiny!=null)await tiny.UnloadAsync();token.ThrowIfCancellationRequested();
            return await nemo.RecognizeAsync(packNemo,pcm,language,token);
        }
        if(nemo!=null)await nemo.UnloadAsync();
        if(choice=="TinyASR")
        {
            var pack=(automatic?AdaptiveRecognition.Compact():TinyPackages.ForLanguage(language,true))??throw new InvalidDataException("Verified TinyASR package required.");
            if(tiny==null||!TinyRecognizer.RuntimeAvailable)throw new InvalidDataException("TinyASR runtime unavailable.");
            await whisper.UnloadAsync();token.ThrowIfCancellationRequested();
            return await tiny.RecognizeAsync(pack,pcm,language,token);
        }
        if(choice!="Whisper")throw new InvalidDataException("Unknown recognition choice.");
        if(tiny!=null)await tiny.UnloadAsync();token.ThrowIfCancellationRequested();
        return await whisper.RecognizeAsync(WhisperPackage.InstalledPath,pcm,language,token);
    }
}
