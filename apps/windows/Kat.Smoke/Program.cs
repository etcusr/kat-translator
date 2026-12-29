using Kat.Core;
using System.Runtime.InteropServices;

Console.WriteLine($"Process={RuntimeInformation.ProcessArchitecture}; OS={RuntimeInformation.OSArchitecture}; Runtime={Environment.Version}");
if(args.SequenceEqual(new[]{"--image-online-policy"})){
    Language en=VoxPackage.Languages.Single(l=>l.Code=="en"),ru=VoxPackage.Languages.Single(l=>l.Code=="ru");
    const string input="The library opens at nine.\nAdmission costs 12 yuan.";
    int remote=0,local=0,fallback=0;PlanProblem? problem=null;
    Task<string> Network(string recognized,Language from,Language to,CancellationToken token){token.ThrowIfCancellationRequested();remote++;if(recognized!=input||from.Code!="en"||to.Code!="ru")throw new Exception("Recognized image payload changed.");return problem.HasValue?Task.FromException<string>(new PlanException(problem.Value)):Task.FromResult("online");}
    Task<string> Local(CancellationToken t){t.ThrowIfCancellationRequested();local++;return Task.FromResult("offline");}
    async Task<(string,bool)> Test(TranslationAccess a,bool consent,CancellationToken t=default)=>await ImageTextRoute.TranslateAsync(a,consent,input,en,ru,Network,Local,()=>fallback++,t);
    if(await Test(TranslationAccess.Offline,false)!=("offline",false)||await Test(TranslationAccess.Automatic,false)!=("offline",false)||remote!=0||local!=2||fallback!=1)throw new Exception("Offline/consent gate failed.");
    try{await Test(TranslationAccess.Online,false);throw new Exception("Unapproved online allowed.");}catch(PlanException e) when(e.Problem==PlanProblem.Denied){}
    if(await Test(TranslationAccess.Online,true)!=("online",true)||remote!=1)throw new Exception("Explicit remote route failed.");
    problem=PlanProblem.SignedOut;
    if(await Test(TranslationAccess.Automatic,true)!=("offline",false)||remote!=2||local!=3||fallback!=2)throw new Exception("Allowed Auto fallback failed.");
    foreach(var p in new[]{PlanProblem.Refused,PlanProblem.Invalid,PlanProblem.CredentialStorage}){
        problem=p;try{await Test(TranslationAccess.Automatic,true);throw new Exception("Unexpected fallback.");}catch(PlanException e) when(e.Problem==p){}
    }
    using var cancellation=new CancellationTokenSource();cancellation.Cancel();try{await Test(TranslationAccess.Automatic,true,cancellation.Token);throw new Exception("Cancelled route continued.");}catch(OperationCanceledException){}
    if(local!=3||fallback!=2||remote!=5)throw new Exception("Refusal/cancel unexpectedly retried.");
    Console.WriteLine("IMAGE_TEXT_ROUTE_POLICY_PASS exact recognized text only, separate approval, Online/no fallback, allowed Auto fallback, refusal/invalid/credentials/cancel stop.");return;
}
if(args.SequenceEqual(new[]{"--setup-policy"})){
    var plan=LanguageSetupPlan.Build("en",new[]{"ru","de","es","de"},false,true,true,true,"Auto",true,true,true,true,true);
    string[] ids=plan.Requirements.Select(x=>x.Id).ToArray();
    if(ids.Distinct().Count()!=ids.Length||new[]{"vox","whisper",AutoSpeechPolicy.English,AutoSpeechPolicy.Russian,"asr-tinyasr-en-ru-uk-v8","ocr-detector",OcrPackages.English.Id,OcrPackages.Russian.Id,OcrPackages.Latin.Id,SpeechVoicePackage.Id}.Any(x=>!ids.Contains(x))||plan.Unsupported.Count!=0||plan.Requirements.Single(x=>x.Id=="vox").Download!=null||ids.Any(x=>x.Contains("parakeet-v3")))throw new Exception("Auto setup requirements mismatch.");
    var other=LanguageSetupPlan.Build("en",new[]{"vi"},false,false,true,false,"Whisper",true,true,true,true,true);
    if(!other.Unsupported.SequenceEqual(new[]{"OCR: vi"})||other.Requirements.Any(x=>x.Id==OcrPackages.Latin.Id))throw new Exception("Unsupported OCR was guessed.");
    var absent=LanguageSetupPlan.Build("en",new[]{"ru"},false,true,false,false,"TinyASR",true,false,true,true,true);
    if(absent.Unsupported.Count!=2||absent.Requirements.Count!=1)throw new Exception("Absent runtime not gated.");
    var approved=plan.Requirements.Where(x=>x.Download!=null).Select(x=>x.ConsentKey!).ToHashSet(StringComparer.Ordinal);
    var downloadable=plan.Requirements.Where(x=>x.Download!=null).ToArray();
    if(approved.Contains(null!)||!LanguageSetupPlan.CanDownloadAutomatically(downloadable,approved,true)||
        LanguageSetupPlan.CanDownloadAutomatically(plan.Requirements,approved,true)||LanguageSetupPlan.CanDownloadAutomatically(downloadable,approved,false)||
        LanguageSetupPlan.CanDownloadAutomatically(downloadable,new HashSet<string>(),true)||LanguageSetupPlan.CanDownloadAutomatically(Array.Empty<SetupRequirement>(),approved,true))
        throw new Exception("Exact consent/download/network gate failed.");
    var first=ModelDownload.Whisper;
    var changed=first with{Sha256=new string('a',64)};
    if(LanguageSetupPlan.TransferIdentity(new[]{first})==LanguageSetupPlan.TransferIdentity(new[]{changed})||
        LanguageSetupPlan.TransferIdentity(new[]{first})==LanguageSetupPlan.TransferIdentity(new[]{first with{Bytes=first.Bytes+1}})||
        LanguageSetupPlan.TransferIdentity(new[]{first,ModelDownload.Detector})!=LanguageSetupPlan.TransferIdentity(new[]{ModelDownload.Detector,first}))
        throw new Exception("Consent transfer identity is not exact or canonical.");
    var required=LanguageSetupPlan.Build("en",new[]{"ru"},false,false,true,false,"Whisper",true,true,true,true,true,true);
    if(required.Unsupported.Count!=0||required.Requirements.Any(x=>x.Id==OcrPackages.Russian.Id)||!required.Requirements.Any(x=>x.Id==OcrPackages.English.Id))
        throw new Exception("Current-mode OCR requested unrelated language download.");
    SetupPlan VoicePair(bool reverse)=>LanguageSetupPlan.Build("zh",new[]{"en"},false,false,false,true,"Auto",
        true,true,true,true,true,requiredCurrentPair:true,requiresTranslation:false,includeReverse:reverse);
    if(VoicePair(false).Unsupported.Count!=0||!VoicePair(true).Unsupported.SequenceEqual(new[]{"TTS: zh"}))
        throw new Exception("Two-way voice setup ignored the reverse output language.");
    Console.WriteLine("LANGUAGE_SETUP_POLICY_PASS exact unique model requirements, two-way voice, no v3 Auto, unsupported/runtime and import-only gates.");return;
}
if(args.SequenceEqual(new[]{"--model-management"})){await Kat.Smoke.ModelManagementAcceptance.Run();return;}
if(args.SequenceEqual(new[]{"--model-import"})){await ModelImportAcceptance.RunAsync();return;}
if(args.SequenceEqual(new[]{"--model-import-timing"})){await ModelImportAcceptance.Timing();return;}
if(args.SequenceEqual(new[]{"--audio-import"})){await AudioImportAcceptance.RunAsync();return;}
if(args.Length==2&&args[0]=="--repeated-paragraphs"){await RepeatedParagraphAcceptance.Run(args[1]);return;}
if(args.SequenceEqual(new[]{"--translation-model-routing"})){Kat.Smoke.TranslationModelRoutingAcceptance.Run();return;}
if(args.SequenceEqual(new[]{"--ocr-reading-order"})){OcrReadingOrderAcceptance.Run();return;}
if(args.SequenceEqual(new[]{"--voice-translation-access"})){await Kat.Smoke.VoiceTranslationAccessAcceptance.Run();return;}
if(args.SequenceEqual(new[]{"--overlay-palette"})){Kat.Smoke.OverlayPaletteAcceptance.Run();return;}
if(args.SequenceEqual(new[]{"--image-overlay-policy"})){ImageQualityAcceptance.Policy();return;}
if(args.SequenceEqual(new[]{"--image-quality-compare"})){await ImageQualityAcceptance.Compare();return;}
if(args.SequenceEqual(new[]{"--speech-overlap"})){Kat.Smoke.BoundaryAcceptance.Overlap();return;}
if(args.SequenceEqual(new[]{"--worker-pcm"})){WorkerAudioAcceptance.Policy();return;}
if(args.Length==2&&args[0]=="--worker-pcm-native"){await WorkerAudioAcceptance.Native(args[1]);return;}
if(args.Length==3&&args[0]=="--whisper-timing"){
    using var recognizer=new WhisperRecognizer();
    var speech=await WaveInput.ReadAsync(args[2],CancellationToken.None);
    await recognizer.PreloadAsync(args[1],CancellationToken.None);
    for(int pass=0;pass<2;pass++){
        var clock=System.Diagnostics.Stopwatch.StartNew();
        var value=await recognizer.RecognizeAsync(args[1],speech,"ru",CancellationToken.None);
        clock.Stop();
        if(string.IsNullOrWhiteSpace(value))throw new InvalidDataException("Empty Whisper result.");
        var digest=System.Security.Cryptography.SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(value));
        Console.WriteLine($"WHISPER_TIMING cpus={Environment.ProcessorCount} pass={pass+1} samples={speech.Length} ms={clock.ElapsedMilliseconds} transcript_sha256={Convert.ToHexString(digest)}");
    }
    return;
}
if(args.Length==2&&args[0]=="--literal-text"){await Kat.Smoke.BoundaryAcceptance.LiteralText(args[1]);return;}
if(args.SequenceEqual(new[]{"--lid-quality"})){await Kat.Smoke.BoundaryAcceptance.Detect();return;}
if(args.SequenceEqual(new[]{"--auto-asr-policy"})){AutoSpeechAcceptance.Policy();return;}
if(args.SequenceEqual(new[]{"--adaptive-asr-policy"})){AdaptiveSpeechAcceptance.Policy();return;}
if(args.Length==2&&args[0]=="--adaptive-asr-fast"){await AdaptiveSpeechAcceptance.Actual(args[1]);return;}
if(args.Length==2&&args[0]=="--adaptive-asr-full"){await AdaptiveSpeechAcceptance.Actual(args[1],true);return;}
if(args.Length==2&&args[0]=="--auto-asr-route"){await AutoSpeechAcceptance.Route(args[1]);return;}
if(args.Length==2&&args[0]=="--asr-compare-ru"){await AutoSpeechAcceptance.CompareRussian(args[1]);return;}
if(args.Length==2&&args[0]=="--auto-asr-specialists"){await AutoSpeechAcceptance.PublicSubset(args[1],specialists:true);return;}
if(args.Length==2&&args[0]=="--auto-asr-whisper"){await AutoSpeechAcceptance.PublicSubset(args[1]);return;}
if(args.Length==2&&args[0]=="--auto-asr-tiny-qualification"){await AutoSpeechAcceptance.PublicSubset(args[1],true);return;}
if(args.Length==3&&args[0]=="--asr-memory"){await AsrMemoryAcceptance.Run(args[1],args[2]);return;}
if(args.Length==4&&args[0]=="--nemo-corpus"){await NemoAcceptance.Corpus(args[1],args[2],args[3]);return;}
if(args.Length==4&&args[0] is "--nemo" or "--nemo-mini"){await NemoAcceptance.Run(args[1],args[2],args[3],args[0]=="--nemo-mini");return;}
if(args.Length==4&&args[0] is "--tiny" or "--tiny-mini" or "--tiny-long"){await TinyAcceptance.Run(args[1],args[2],args[3],args[0]=="--tiny-mini",args[0]=="--tiny");return;}
if(args.SequenceEqual(new[]{"--live-voice-test"})){await LiveVoiceAcceptance.Run();return;}
if(args.Length==5&&args[0]=="--live-voice-native"){await LiveVoiceAcceptance.Native(args[1],args[2],args[3],args[4]);return;}
if(args.SequenceEqual(new[]{"--recording-policy-test"})){WhisperRepairTests.Run();await RecordingPolicyAcceptance.Run();return;}
if(args.Length==2&&args[0]=="--recording-vad-test"){await RecordingPolicyAcceptance.ActualVad(args[1]);return;}
if(args.SequenceEqual(new[]{"--speech-pipeline"})){await SpeechAcceptance.Pipeline();return;}
if(args.Length==2&&args[0]=="--speech"){await SpeechAcceptance.Run(args[1]);return;}
if(args.Length==2&&args[0]=="--speech-synthesis"){await SpeechAcceptance.Synthesize(args[1]);return;}
if(args.Length==2&&args[0]=="--speech-long-check"){await SpeechAcceptance.LongCheck(args[1]);return;}
if(args.Length==2&&args[0]=="--speech-chunk-check"){await SpeechAcceptance.ChunkCheck(args[1]);return;}
if(args.Length==2&&args[0]=="--speech-production-coverage"){await SpeechAcceptance.ProductionCoverage(args[1]);return;}
if(args.SequenceEqual(new[]{"--index-portable-probe"})){await IndexAcceptance.PortableProbe();return;}
if(args.SequenceEqual(new[]{"--index-route-self-test"})){await IndexAcceptance.RouteTest();return;}
if(args.Length==2&&args[0]=="--index-mini"){await IndexAcceptance.Mini(args[1]);return;}
if(args.Length==2&&args[0]=="--index-bench"){await IndexAcceptance.Bench(args[1]);return;}
if(args.Length==3&&args[0]=="--index"){await IndexAcceptance.Run(args[1],args[2]);return;}
if(args.SequenceEqual(new[]{"--stream-fragments"})){PlanProtocolAcceptance.Fragments();return;}
if(args.SequenceEqual(new[]{"--plan-self-test"})){await PlanProtocolAcceptance.Run();return;}
if(args.SequenceEqual(new[]{"--download-self-test"})){await DownloadAcceptance.Run();return;}
if(args.Length==2&&args[0]=="--detect-only")
{
    foreach(var (name,code) in new[]{("en-nasa","en"),("ru-wikinews","ru"),("zh-wikinews","zh"),
              ("en-eu","en"),("de-eu","de"),("fr-eu","fr"),("es-nasa","es")})
        if((await TextLanguageDetector.DetectAsync(File.ReadAllText(Path.Combine(args[1],name+".txt")),CancellationToken.None))?.Code!=code)
            throw new Exception("Language detection mismatch: "+name);
    foreach(string ambiguous in new[]{"12345","gift","chat","!","😀"})
        if(await TextLanguageDetector.DetectAsync(ambiguous,CancellationToken.None)!=null)throw new Exception("Expected ambiguous input to be rejected.");
    Console.WriteLine("PASS: seven same licensed article language IDs and five ambiguous/no-letter fixtures, exact verified shared model on this process architecture.");
    return;
}


foreach (string sample in new[] { "The total is 12.50 dollars. Please wait here.", "第一句话。第二句话。第三句话。", "One two three", "emoji 😀 words here" }) {
    var parts = VoxTranslator.Split(sample) ?? throw new Exception("Expected split");
    if (parts.left + parts.separator + parts.right != sample) throw new Exception("Split changed source");
    if (parts.left.EndsWith("12.") || parts.right.StartsWith("50")) throw new Exception("Split decimal");
}
if (VoxTranslator.Split("NoBoundaries") != null) throw new Exception("Unsafe split");
if(args.Length is not (1 or 3)) throw new ArgumentException("Pass verified Kat Q4_0 GGUF; optional exact Whisper model and existing synthetic fixture.");
using var engine = new VoxTranslator();
await engine.LoadAsync(args[0], CancellationToken.None);
var previous = "";
var result = await engine.TranslateAsync("The library opens at nine every morning.\n\nOn Sundays the library is closed.", "en", "ru", s => previous = s, CancellationToken.None);
if (!result.Contains("\n\n") || !result.Any(c => c >= 'А' && c <= 'я') || result != previous)
    throw new Exception("Translation/paragraph/draft gate failed.");
using var stop = new CancellationTokenSource();
try {
    await engine.TranslateAsync(string.Join("\n\n", Enumerable.Repeat("Please speak slowly today.", 80)), "en", "ru", _ => stop.Cancel(), stop.Token);
    throw new Exception("Cancellation failed");
} catch (OperationCanceledException) { }
var recovered = await engine.TranslateAsync("Good morning.", "en", "ru", _ => {}, CancellationToken.None);
if (!recovered.Any(c => c >= 'А' && c <= 'я')) throw new Exception("Reuse failed");
string finalDraft="";
var spaced=await engine.TranslateAsync("  Good morning.\r\n\r\n\tGood morning.\n","en","ru",x=>finalDraft=x,CancellationToken.None);
if(finalDraft!=spaced||spaced!="  "+recovered+"\r\n\r\n\t"+recovered+"\n")
    throw new Exception("Vox draft or output lost structural whitespace.");
Console.WriteLine("PASS: verified weights, actual offline EN-RU stream, paragraphs, cancel, reuse.");

if (args.Length == 3 && args[1] == "--ocr")
{
    foreach (var (file,code,target,phrase) in new[]{
        ("kat-ocr-en-test.bgra","en","ru","The library opens at nine."),
        ("kat-ocr-ru-test.bgra","ru","en","Библиотека открывается в девять.")})
    {
        string path=Path.Combine(args[2],file);
        if(new FileInfo(path).Length!=1050*160*4)
            throw new InvalidDataException("Unexpected synthetic OCR bitmap dimensions.");
        var pixels=await File.ReadAllBytesAsync(path);
        if(!Enumerable.Range(0,pixels.Length/4).Any(i=>pixels[i*4+3]!=0))
            throw new InvalidDataException("Synthetic OCR fixture is empty.");
        string? text=await OcrEngine.RecognizeAsync(new OcrImage(1050,160,pixels),code,CancellationToken.None);
        if(text!=phrase)throw new InvalidOperationException("Synthetic OCR reference mismatch.");
        string translated=await engine.TranslateAsync(text,code,target,_=>{},CancellationToken.None);
        string reference=await engine.TranslateAsync(phrase,code,target,_=>{},CancellationToken.None);
        if(translated!=reference)throw new InvalidOperationException("OCR/Vox reference mismatch.");
        Console.WriteLine("PASS: verified PP-OCR/ORT 1.28.3 and Vox same-process reference "+code);
    }
}
else if (args.Length == 3)
{
    await using var fixture = File.OpenRead(args[2]);
    string hash = Convert.ToHexString(await System.Security.Cryptography.SHA256.HashDataAsync(fixture));
    if (hash != "30B5817BBF57134147592716E731041AA36DAD1C974F77D142E502FD82D2FCD2")
        throw new InvalidDataException("Unexpected voice fixture.");
    var samples = await WaveInput.ReadAsync(args[2], CancellationToken.None);
    if (!(await AudioFileInput.ReadAsync(args[2], CancellationToken.None)).SequenceEqual(samples))
        throw new InvalidDataException("Exact PCM pathway changed.");
    foreach (var (name, sha, secs) in new[] {
        ("voice-en-44100-stereo.wav","84C8ACFE938076BAB88FCD33617DC07F872372D98E2F59927D8BD593E65BBC36",1.41225),
        ("voice-en.m4a","D517B35E4D3AD1A6364EE06C1FD22DBC3D09DC10F32DF6DB9330D2A2AF9B8433",1.41225),
        ("voice-import.mp3","5A9E3E34E925394FA98C39C18577442AC90B5952EFAF82C7BAA0591121FC97E1",5.014) })
    {
        string path=Path.Combine(Path.GetDirectoryName(Path.GetFullPath(args[2]))!,name);
        await using var f=File.OpenRead(path);
        if (Convert.ToHexString(await System.Security.Cryptography.SHA256.HashDataAsync(f))!=sha)
            throw new InvalidDataException("Unexpected conversion fixture.");
        var decoded=await AudioFileInput.ReadAsync(path,CancellationToken.None);
        if (Math.Abs(decoded.Length/16000.0-secs) > .18 || decoded.Max(Math.Abs)<.1)
            throw new InvalidDataException("Decoded duration/energy mismatch.");
        Console.WriteLine($"PASS: local decoder {name} {decoded.Length} PCM frames");
    }
    // Existing PCM only: never open WASAPI input in a guest.
    var stopped=new RecordingSession((control, started) => {
        started();
        if (control()!=1) throw new InvalidOperationException("Synthetic stop not observed.");
        return new CapturedSpeech(samples,false);
    });
    var captured=await stopped.StartAsync(stopped.RequestStop,CancellationToken.None);
    if (captured is null || !captured.Samples.SequenceEqual(samples))
        throw new InvalidOperationException("Synthetic recording data differs.");
    var neverOpen=new RecordingSession(); neverOpen.RequestStop();
    if (await neverOpen.StartAsync(() => throw new InvalidOperationException("Device opened"),CancellationToken.None)!=null)
        throw new InvalidOperationException("Stopped session produced audio.");
    Console.WriteLine("PASS: synthetic recording stop, no-device pre-stop");
    using var speech = new WhisperRecognizer();
    var transcript = await speech.RecognizeAsync(args[1], captured.Samples, "en", CancellationToken.None);
    if (!string.Equals(transcript, "Not today.", StringComparison.OrdinalIgnoreCase))
        throw new InvalidOperationException("Speech reference mismatch.");
    var translation = await engine.TranslateAsync(transcript!, "en", "ru", _ => {}, CancellationToken.None);
    var reference = await engine.TranslateAsync("Not today.", "en", "ru", _ => {}, CancellationToken.None);
    if (translation != reference || !translation.Any(c => c >= 'А' && c <= 'я'))
        throw new InvalidOperationException("Voice→Text reference mismatch.");
    Console.WriteLine("PASS: verified Q8 model, synthetic local speech recognition and Vox translation in the same process.");
}
