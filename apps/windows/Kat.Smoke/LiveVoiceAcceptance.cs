using Kat.Core;

internal static class LiveVoiceAcceptance
{
    private static void Check(bool condition,string message)
    {
        if(!condition)throw new Exception(message);
    }

    internal static async Task Run()
    {
        // A single reused 512-sample Silero frame buffer, just like capture.
        var session=new RecordingSession();
        var raw=new List<float>();
        void Feed(int frames,bool speech)
        {
            var frame=new float[512];
            for(int i=0;i<frames;i++){
                Array.Fill(frame,(float)raw.Count);
                session.ObserveFrame!(frame,speech);
                raw.AddRange(frame);
            }
            Array.Clear(frame);
        }
        var first=new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var release=new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        int reads=0;
        var translated=new List<string>();
        async Task<CapturedSpeech?> Capture()
        {
            Feed(80,true);Feed(16,false);
            await first.Task.WaitAsync(TimeSpan.FromSeconds(5));
            // Force a backlog, then a continuous segment and a manual stop
            // inside a frame. Deferred work must use the exact sample offsets.
            for(int i=0;i<6;i++){Feed(80,true);Feed(16,false);}
            Feed(500,true);Feed(48,true);
            raw.AddRange(new float[317]);
            release.SetResult();
            return new(raw.ToArray(),false);
        }
        async Task<DetectedSpeech?> Recognize(float[] samples,CancellationToken cancel)
        {
            int n=++reads;
            if(n==2)await release.Task.WaitAsync(cancel);
            int start=n<=8?(n-1)*96:7*96+500-16;
            int length=n<=7?96*512:n==8?500*512:64*512+317;
            Check(samples[0]==start*512&&samples.Length==length,"Lost or repeated audio at a cut.");
            return new(n<=7?"Echo.":n==8?"Start the engine.":"THE engine, please.","en");
        }
        Task<string> Translate(DetectedSpeech speech,CancellationToken cancel)
        {
            translated.Add(speech.Text);
            return Task.FromResult("["+speech.Text+"]");
        }
        var final=await LiveVoice.CaptureAsync(session,Capture,Recognize,Translate,
            x=>{if(x.Translation=="[Echo.]")first.TrySetResult();},CancellationToken.None);
        Check(reads==9&&translated.Count==9&&translated.Take(7).All(x=>x=="Echo.")&&translated.Last()=="please.",
            "Paused repetition or forced overlap changed.");
        Check(final.Result?.Speech.Text==string.Join(" ",translated)&&final.Result.Translation==
            string.Join(" ",translated.Select(x=>"["+x+"]"))&&session.ObserveFrame==null,"Final did not match previews.");

        var entered=new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        using var cts=new CancellationTokenSource();
        async Task<CapturedSpeech?> Abort()
        {
            Feed(80,true);Feed(16,false);await entered.Task.WaitAsync(TimeSpan.FromSeconds(5));cts.Cancel();return null;
        }
        async Task<string> Slow(DetectedSpeech speech,CancellationToken cancel)
        {
            entered.SetResult();await Task.Delay(Timeout.Infinite,cancel);return "late";
        }
        Task<DetectedSpeech?> Read(float[] pcm,CancellationToken cancel)=>Task.FromResult<DetectedSpeech?>(new("one","en"));
        int published=0;
        try{
            await LiveVoice.CaptureAsync(session,Abort,Read,Slow,_=>published++,cts.Token);
            throw new Exception("Cancel returned a result.");
        }catch(OperationCanceledException){}
        Check(published==1&&session.ObserveFrame==null,"Late draft after cancellation.");

        Task<CapturedSpeech?> One()
        {
            Feed(80,true);Feed(16,false);Feed(25,false);return Task.FromResult<CapturedSpeech?>(new(new float[121*512],false));
        }
        var original=await LiveVoice.CaptureAsync(session,One,Read,null,_=>{},CancellationToken.None);
        Check(original.Result is {Translation:null,Speech.Text:"one"},"Transcript-only route or trailing silence failed.");
        Task<CapturedSpeech?> Onset()
        {
            Feed(80,true);Feed(16,false);Feed(25,false);
            var samples=new float[121*512+213];samples[^1]=0.1f;
            return Task.FromResult<CapturedSpeech?>(new(samples,false));
        }
        var onset=await LiveVoice.CaptureAsync(session,Onset,Read,null,_=>{},CancellationToken.None);
        Check(onset.Result?.Speech.Text=="one one","Sub-frame onset after silence was discarded.");
        // A 30-second silence timeout admits an entire 16-second chunk
        // of background noise. It has no new speech, even after overlap.
        async Task QuietGap(bool forced)
        {
            int calls=0;
            Task<CapturedSpeech?> Gap()
            {
                if(forced)Feed(500,true);
                else {Feed(80,true);Feed(16,false);}
                Feed(forced?484:500,false);
                Feed(80,true);Feed(16,false);
                return Task.FromResult<CapturedSpeech?>(new(new float[((forced?984:596)+96)*512],false));
            }
            Task<DetectedSpeech?> Hear(float[] pcm,CancellationToken cancel)
            {
                calls++;
                return Task.FromResult<DetectedSpeech?>(new(pcm.Length==500*512&&(!forced||calls>1)?"phantom":"again","en"));
            }
            var replay=await LiveVoice.CaptureAsync(session,Gap,Hear,null,_=>{},CancellationToken.None);
            Check(calls==2&&replay.Result?.Speech.Text=="again again","A full Silero-negative chunk reached ASR or dropped a repeated phrase.");
        }
        await QuietGap(false);
        await QuietGap(true);
        // The 16 s limit fell exactly before a pause. The second "again"
        // belongs to a different phrase, with no replayed speech in its PCM.
        async Task PauseAfterCut(bool stopEarly)
        {
            int calls=0;
            var phrases=new List<string>();
            Task<CapturedSpeech?> Paused()
            {
                raw.Clear();
                Feed(500,true);Feed(16,false);
                if(stopEarly)Feed(24,true);
                else {Feed(80,true);Feed(16,false);}
                return Task.FromResult<CapturedSpeech?>(new(raw.ToArray(),false));
            }
            Task<DetectedSpeech?> Hear(float[] pcm,CancellationToken cancel)
            {
                if(++calls==2)
                    Check(pcm[0]==500*512&&pcm.Length==(stopEarly?40:112)*512,"Previous phrase leaked across a pause.");
                return Task.FromResult<DetectedSpeech?>(new("again","en"));
            }
            var replay=await LiveVoice.CaptureAsync(session,Paused,Hear,(s,c)=>{
                phrases.Add(s.Text);return Task.FromResult("ещё");
            },_=>{},CancellationToken.None);
            Check(calls==2&&phrases.SequenceEqual(new[]{"again","again"})&&
                replay.Result is {Speech.Text:"again again",Translation:"ещё ещё"},"Repeated word lost after forced cut and pause.");
        }
        await PauseAfterCut(false);
        await PauseAfterCut(true);
        async Task PartialAfterCut()
        {
            int calls=0;
            Task<CapturedSpeech?> CaptureTail()
            {
                raw.Clear();Feed(500,true);Feed(16,false);raw.Add(.1f);
                return Task.FromResult<CapturedSpeech?>(new(raw.ToArray(),false));
            }
            Task<DetectedSpeech?> HearTail(float[] pcm,CancellationToken cancel)
            {
                if(++calls==2)Check(pcm.Length==16*512+1&&pcm[0]==500*512,"Partial onset replayed old speech.");
                return Task.FromResult<DetectedSpeech?>(new("again","en"));
            }
            var replay=await LiveVoice.CaptureAsync(session,CaptureTail,HearTail,null,_=>{},CancellationToken.None);
            Check(calls==2&&replay.Result?.Speech.Text=="again again","Partial onset after forced cut lost.");
        }
        await PartialAfterCut();
        int segment=0;
        Task<CapturedSpeech?> EmptyMiddle()
        {
            raw.Clear();
            Feed(500,true);Feed(484,true);Feed(48,true);
            return Task.FromResult<CapturedSpeech?>(new(raw.ToArray(),false));
        }
        var separated=await LiveVoice.CaptureAsync(session,EmptyMiddle,(_,_)=>Task.FromResult<DetectedSpeech?>(
            ++segment==2?null:new("again","en")),null,_=>{},CancellationToken.None);
        Check(segment==3&&separated.Result?.Speech.Text=="again again","Live deduplication crossed an empty ASR result.");
        var failure=await LiveVoice.CaptureAsync(session,One,Read,null,_=>throw new IOException(),CancellationToken.None);
        Check(failure is {Audio:not null,Result:null},"A preview failure lost the recording.");

        entered=new(TaskCreationOptions.RunContinuationsAsynchronously);
        using var racing=new CancellationTokenSource();
        bool exited=false;
        async Task<CapturedSpeech?> Race()
        {
            var audio=await One();await entered.Task.WaitAsync(TimeSpan.FromSeconds(5));racing.Cancel();return audio;
        }
        async Task<string> ShuttingDown(DetectedSpeech speech,CancellationToken cancel)
        {
            try{return await Slow(speech,cancel);}
            finally{await Task.Delay(20);exited=true;}
        }
        try{
            await LiveVoice.CaptureAsync(session,Race,Read,ShuttingDown,_=>{},racing.Token);
            throw new Exception("Stop/Cancel race returned a result.");
        }catch(OperationCanceledException){}
        Check(exited,"Window could dispose models before cancellation finished.");
        Console.WriteLine("LIVE_VOICE_PASS preview before Stop, queue overflow, intentional repeats, forced overlap, pause after cut, empty ASR, final PCM tail, silence, cancellation, Stop race, fallback.");
    }

    // Only the isolated fixture build may provision ASR packages. No capture
    // device, clipboard, history or network route is used by this test.
    private static bool Isolated=>VoxPackage.IsolatedPackageFixture;
    internal static async Task Native(string fixtures,string model,string vox,string choice)
    {
        if(!Isolated)throw new InvalidOperationException("Use -p:KatIsolatedPackageFixture=true.");
        using var timeout=new CancellationTokenSource(TimeSpan.FromMinutes(3));
        var cancel=timeout.Token;
        if(choice=="TinyASR"){
            var pack=TinyPackages.All.Single(x=>x.Slug=="en-ru-uk");
            if(!pack.Present)await pack.ImportAsync(model,cancel);
        }else if(choice=="Whisper"){
            if(!File.Exists(WhisperPackage.InstalledPath))await WhisperPackage.ImportAsync(model,cancel);
        }else throw new ArgumentException("Expected TinyASR or Whisper.");
        var phrase=await WaveInput.ReadAsync(Path.Combine(fixtures,"06-ru-standard.wav"),cancel);
        var tail=await WaveInput.ReadAsync(Path.Combine(fixtures,"07-ru-standard.wav"),cancel);
        var block=phrase.Concat(new float[24000]).ToArray();
        int repetitions=choice=="TinyASR"?1+60*16000/block.Length:1;
        var pcm=Enumerable.Repeat(block,repetitions).SelectMany(x=>x).Concat(tail).ToArray();
        var session=new RecordingSession();
        var first=new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var pieces=new List<string>();
        async Task<CapturedSpeech?> Acquire()
        {
            await using var worker=await RecordingVad.StartAsync(4,cancel);
            worker.ObserveFrame=session.ObserveFrame;
            int sent=0;
            foreach(var frame in pcm.Chunk(2048)){
                worker.Append(frame);await Task.Delay(5,cancel);
                sent+=frame.Length;
                // Require a translated draft before the last phrase is even
                // supplied. Wait only once for a cold model on slow hardware.
                if(sent>=block.Length&&!first.Task.IsCompleted)
                    await first.Task.WaitAsync(TimeSpan.FromSeconds(60),cancel);
            }
            await worker.Complete();
            Check(worker.HeardSpeech&&!worker.Failed&&!worker.Stopped&&first.Task.IsCompleted,"Silero fixture failed.");
            return new(pcm,false);
        }
        using var whisper=new WhisperRecognizer();
        using var tiny=new TinyRecognizer();
        using var engine=new VoxTranslator();
        async Task<string> Translate(string text,Language from,Language to,CancellationToken token)
        {
            await engine.LoadAsync(vox,token);
            var result=await engine.TranslateAsync(text,from.Code,to.Code,_=>{},token);
            pieces.Add(result);return result;
        }
        var ru=VoxPackage.Languages.Single(l=>l.Code=="ru");
        var en=VoxPackage.Languages.Single(l=>l.Code=="en");
        var final=await RecognitionRoute.RunLive(session,Acquire,choice,whisper,tiny,null,null,ru,en,false,
            TranslationAccess.Automatic,d=>Check(d.Backend==choice,"ASR changed."),Translate,
            x=>{if(!string.IsNullOrEmpty(x.Translation))first.TrySetResult();},cancel);
        Check(final.Result!=null&&pieces.Count==repetitions+1&&final.Result.Translation==string.Join(" ",pieces)
            &&final.Result.Speech.Text.Contains("окно",StringComparison.OrdinalIgnoreCase)
            &&final.Result.Speech.Text.Contains("двер",StringComparison.OrdinalIgnoreCase)
            &&pieces[0].Contains("window",StringComparison.OrdinalIgnoreCase)
            &&pieces[^1].Contains("door",StringComparison.OrdinalIgnoreCase),"Incomplete native speech result.");
        Console.WriteLine($"LIVE_VOICE_NATIVE_PASS Silero + {choice} + VoxNexus, {pcm.Length/16000}s, {pieces.Count} segments, preview before Stop, RU to EN.");
    }
}
