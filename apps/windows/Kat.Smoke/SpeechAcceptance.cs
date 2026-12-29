using Kat.Core;

internal static class SpeechAcceptance
{
    internal static async Task Pipeline()
    {
        var timeout=TimeSpan.FromSeconds(10);
        var parts=new[]{"first","second","third"};
        if(!SpeechService.Parts("first\rsecond\u2028third","en").SequenceEqual(parts)||
           !SpeechService.Parts("first\r\n\nsecond\u2029third","ru").SequenceEqual(parts))
            throw new Exception("Paragraph boundaries changed.");
        using var cancel=new CancellationTokenSource();
        cancel.Cancel();
        try{SpeechService.Parts("first","en",cancel.Token).ToArray();throw new Exception("Planning ignored cancellation.");}
        catch(OperationCanceledException) when(cancel.IsCancellationRequested){}

        // Transfer one complete block plus an uneven tail; retain exact finite PCM.
        float[] source=new float[16387];source[0]=-1;source[16383]=.5f;source[16384]=-.25f;source[^1]=1;
        byte[] bytes=new byte[source.Length*sizeof(float)];Buffer.BlockCopy(source,0,bytes,0,bytes.Length);
        using var data=new MemoryStream(bytes);
        var received=await SpeechService.ReadSamplesAsync(data,source.Length,default);
        if(!source.SequenceEqual(received))throw new Exception("PCM copy changed samples.");
        data.Position=0;
        try{await SpeechService.ReadSamplesAsync(data,source.Length+1,default);throw new Exception("Truncated PCM accepted.");}
        catch(EndOfStreamException){}
        foreach(float invalid in new[]{float.NaN,float.PositiveInfinity,-1.01f,1.01f})
        {
            data.Position=0;BitConverter.TryWriteBytes(bytes.AsSpan(bytes.Length-4),invalid);
            try{await SpeechService.ReadSamplesAsync(data,source.Length,default);throw new Exception("Invalid PCM accepted.");}
            catch(InvalidDataException){}
        }

        static SpeechAudio Clip(int index)=>new(new[]{index/4f},16000);
        var second=new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        int generated=0,played=0;
        await SpeechService.PlayPartsAsync(parts,(part,ct)=>{
            int index=Interlocked.Increment(ref generated);
            if(part!=parts[index-1]||index>Volatile.Read(ref played)+1)throw new Exception("Incorrect synthesis order or unbounded queue.");
            if(index==2)second.TrySetResult();
            return Task.FromResult(Clip(index));
        },async (audio,ct)=>{
            int index=Interlocked.Increment(ref played);
            if(audio.Samples[0]!=index/4f)throw new Exception("Incorrect playback order.");
            if(index==1)await second.Task.WaitAsync(timeout,ct);
        },default);
        if(generated!=3||played!=3)throw new Exception("Missing or repeated phrase.");

        // A paused sink must never admit a third phrase. Both a user stop and
        // a device failure must drain pending work before the caller can retry.
        foreach(bool stop in new[]{true,false})
        {
            using var interrupted=new CancellationTokenSource();
            var began=new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var deviceFailure=new IOException("Synthetic playback failure.");
            bool drained=false;
            int delivered=0;
            try
            {
                await SpeechService.PlayPartsAsync(parts,async (part,ct)=>{
                    if(part=="first")return Clip(1);
                    if(part!="second")throw new Exception("Queued too far ahead.");
                    began.TrySetResult();
                    try{await Task.Delay(Timeout.Infinite,ct);}finally{drained=true;}
                    throw new Exception("Next synthesis was not cancelled.");
                },async (_,ct)=>{
                    delivered++;
                    await began.Task.WaitAsync(timeout,ct);
                    if(stop)interrupted.Cancel();else throw deviceFailure;
                },interrupted.Token).WaitAsync(timeout);
                throw new Exception("Playback interruption ignored.");
            }
            catch(OperationCanceledException) when(stop&&interrupted.IsCancellationRequested){}
            catch(IOException error) when(!stop&&ReferenceEquals(error,deviceFailure)){}
            if(!drained||delivered!=1)throw new Exception("Pending synthesis survived interruption.");
        }
        int prior=0;
        try{
            await SpeechService.PlayPartsAsync(parts,(part,ct)=>part=="first"?Task.FromResult(Clip(1)):
                Task.FromException<SpeechAudio>(new InvalidDataException("Synthetic failure.")),
                (_,_)=>{prior++;return Task.CompletedTask;},default);
            throw new Exception("Synthesis failure ignored.");
        }catch(InvalidDataException) when(prior==1){}
        Console.WriteLine("SPEECH_PIPELINE_PASS paragraphs, exact PCM, invalid/truncated PCM, bounded overlap, ordering, stop, device and worker errors.");
        if(SpeechService.ReadyFor("en"))await MeasureGap();
        else Console.WriteLine("SPEECH_GAP_SKIP local runtime or voice package unavailable.");
    }

    private static async Task MeasureGap()
    {
        using var speech=new SpeechService();
        string[] phrases={"The library is open.","Please bring your card."};
        await speech.SynthesizeAsync(phrases[0],"en",1,default);
        // Same warm worker and PCM duration. The sink simulates playing the
        // first phrase in real time; no speakers, microphone or saved audio.
        foreach(bool overlap in new[]{false,true,true,false})
        {
            int calls=0;
            var gap=new System.Diagnostics.Stopwatch();
            async Task Sink(SpeechAudio audio,CancellationToken ct)
            {
                if(++calls==1){
                    await Task.Delay(TimeSpan.FromSeconds((double)audio.Samples.Length/audio.Rate),ct);
                    gap.Start();
                }else gap.Stop();
            }
            if(overlap)await speech.SpeakAsync(string.Join("\n",phrases),"en",1,Sink,default);
            else foreach(string part in phrases)await Sink(await speech.SynthesizeAsync(part,"en",1,default),default);
            if(calls!=2)throw new Exception("Unexpected gap probe callback count.");
            Console.WriteLine($"SPEECH_GAP overlap={overlap} gap_ms={gap.Elapsed.TotalMilliseconds:F1}");
        }
    }

    internal static async Task Run(string archive)
    {
        if(!SpeechService.RuntimeAvailable)throw new Exception("Missing separate voice runtime.");
        await SpeechVoicePackage.InstallAsync(archive,CancellationToken.None);
        await SpeechVoicePackage.VerifyAsync(CancellationToken.None);
        if(!SpeechService.ReadyFor("en")||!SpeechService.ReadyFor("ru")||SpeechService.ReadyFor("zh"))throw new Exception("Voice language gating failed");
        using var speech=new SpeechService();
        await speech.VerifyRuntimeAsync(CancellationToken.None);
        using var cancel=new CancellationTokenSource();cancel.Cancel();
        try{await speech.VerifyRuntimeAsync(cancel.Token);throw new Exception("Cancel failed");}catch(OperationCanceledException){}
        await speech.VerifyRuntimeAsync(CancellationToken.None);
        await speech.UnloadAsync();
        Console.WriteLine("PASS: verified existing offline MIT package, same Sherpa/ORT worker initializes, language gate, pre-cancel, fresh initialization and unload. Synthesis/playback/mic not exercised.");
    }
    // Real pinned local inference, no playback endpoint, no microphone, no
    // audio files: only synthetic sentences and a public NASA article fixture.
    internal static async Task Synthesize(string articlePath)
    {
        if(!SpeechService.RuntimeAvailable||!SpeechVoicePackage.Installed)throw new Exception("Verified voice unavailable.");
        await SpeechVoicePackage.VerifyAsync(CancellationToken.None);
        using var speech=new SpeechService();var token=CancellationToken.None;
        var samples=new (string Language,string Text)[]{
            ("en","The library is not open on Sunday."),
            ("ru","В воскресенье библиотека не работает."),
            ("es","La biblioteca no abre el domingo."),
            ("tr","Kütüphane pazar günü açık değil."),
            ("de","Die Bibliothek ist am Sonntag nicht geöffnet."),
            ("fr","La bibliothèque est fermée le dimanche.")
        };
        var results=new List<(string Language,string Text,SpeechAudio Audio)>();
        async Task<SpeechAudio> One(string text,string language,double speed=1)
        {
            var sw=System.Diagnostics.Stopwatch.StartNew();
            SpeechAudio result=await speech.SynthesizeAsync(text,language,speed,token);
            double seconds=(double)result.Samples.Length/result.Rate;
            double rms=Math.Sqrt(result.Samples.Average(x=>(double)x*x)),peak=result.Samples.Max(x=>Math.Abs(x));
            if(seconds<0.25||seconds>120||rms<.001||peak<.01||result.Samples.Any(x=>!float.IsFinite(x)||Math.Abs(x)>1))throw new Exception("Invalid or silent synthesized waveform.");
            Console.WriteLine($"SYNTH {language} speed={speed:F2} rate={result.Rate} seconds={seconds:F3} synthesis_ms={sw.Elapsed.TotalMilliseconds:F0} RMS={rms:F4} peak={peak:F4}");
            return result;
        }
        foreach(var sample in samples)results.Add((sample.Language,sample.Text,await One(sample.Text,sample.Language)));
        // Extract the existing exact public article sentence rather than reuse a short invented phrase.
        string article=File.ReadAllText(articlePath);
        const string prefix="NASA made the news Wednesday";
        int start=article.IndexOf(prefix,StringComparison.Ordinal);
        if(start<0)throw new Exception("Public article fixture unavailable.");
        int end=article.IndexOf('.',start);
        if(end<=start||end-start>500)throw new Exception("Article sentence not found.");
        string sentence=article[start..(end+1)];
        var real=await One(sentence,"en");results.Add(("en",sentence,real));
        var slow=await One(samples[0].Text,"en",.75);var fast=await One(samples[0].Text,"en",1.5);
        if((double)slow.Samples.Length/slow.Rate<=(double)fast.Samples.Length/fast.Rate)throw new Exception("Speech speed is ineffective.");
        int count=0;
        await speech.SpeakAsync(samples[0].Text+"\n\n"+samples[0].Text,"en",1,(_,_)=>{count++;return Task.CompletedTask;},token);
        if(count!=2)throw new Exception("Paragraphs omitted.");
        using(var cancel=new CancellationTokenSource())
        {
            int delivered=0;string longText=string.Concat(Enumerable.Repeat(samples[0].Text+" ",12)).Trim();
            var active=speech.SpeakAsync(longText,"en",1,(_,_)=>{delivered++;return Task.CompletedTask;},cancel.Token);
            await Task.Delay(150);
            if(active.IsCompleted||speech.WorkerMemory()==null)throw new Exception("No active warm worker to cancel.");
            var sw=System.Diagnostics.Stopwatch.StartNew();cancel.Cancel();
            try{await active;throw new Exception("Mid-synthesis cancel ignored.");}catch(OperationCanceledException){}
            if(delivered!=0||speech.WorkerMemory()!=null)throw new Exception("Cancelled synthesis delivered audio or worker survived.");
            Console.WriteLine($"SYNTH_CANCEL_PASS {sw.Elapsed.TotalMilliseconds:F0} ms, no audio delivered.");
        }
        await One(samples[0].Text,"en");
        // Verify sequencing/stop after the first actual generated callback using
        // a synthetic playback sink, not the physical speaker or microphone.
        using(var cancel=new CancellationTokenSource())
        {
            int delivered=0;var began=new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var active=speech.SpeakAsync(samples[0].Text+"\n\n"+samples[0].Text,"en",1,async (_,ct)=>{
                delivered++;began.TrySetResult();await Task.Delay(Timeout.Infinite,ct);
            },cancel.Token);
            await began.Task.WaitAsync(TimeSpan.FromMinutes(3));cancel.Cancel();
            try{await active;throw new Exception("Playback sink cancel ignored.");}catch(OperationCanceledException){}
            if(delivered!=1)throw new Exception("Next paragraph delivered after cancellation.");
        }
        await speech.UnloadAsync();if(speech.WorkerMemory()!=null)throw new Exception("Voice worker unload failed.");
        // Independent local ASR cross-check, not an acoustic listening or MOS
        // claim. Resample in memory with a windowed low-pass sinc filter.
        using var whisper=new WhisperRecognizer();
        foreach(var sample in results)
        {
            float[] pcm=Resample(sample.Audio);
            string recognized=await whisper.RecognizeAsync(WhisperPackage.InstalledPath,pcm,sample.Language,token)??"";
            string[] words(string x)=>System.Text.RegularExpressions.Regex.Matches(x.ToLowerInvariant(),@"[\p{L}\p{N}]+").Select(m=>m.Value).ToArray();
            var a=words(sample.Text);var b=words(recognized);int[] prev=Enumerable.Range(0,b.Length+1).ToArray();
            for(int i=1;i<=a.Length;i++){var next=new int[b.Length+1];next[0]=i;for(int j=1;j<=b.Length;j++)next[j]=Math.Min(Math.Min(next[j-1]+1,prev[j]+1),prev[j-1]+(a[i-1]==b[j-1]?0:1));prev=next;}
            Console.WriteLine($"SYNTH_ASR {sample.Language} WER={100.0*prev[b.Length]/Math.Max(a.Length,1):F1}% expected={sample.Text} actual={recognized}");
        }
        await whisper.UnloadAsync();
        Console.WriteLine("SYNTHESIS_PASS six languages, public article, speed, paragraphs, warm cancellation/reuse, in-memory sink cancel, unload, local ASR cross-check.");
    }
    // Distinguish dropped TTS content from ASR early termination using a
    // second pinned recognizer and overlapping windows of the same PCM.
    internal static async Task LongCheck(string articlePath)
    {
        Console.OutputEncoding=System.Text.Encoding.UTF8;
        var article=File.ReadAllText(articlePath);int start=article.IndexOf("NASA made the news Wednesday",StringComparison.Ordinal);
        if(start<0)throw new Exception("Article missing.");int end=article.IndexOf('.',start);
        string sentence=article[start..(end+1)];
        await SpeechVoicePackage.VerifyAsync(CancellationToken.None);
        var pack=NemoPackages.Find("parakeet-v2-en-int8")??throw new Exception("Missing reference recognizer.");
        await pack.VerifyAsync(CancellationToken.None);
        if(!NemoRecognizer.RuntimeAvailable)throw new Exception("Parakeet runtime unavailable.");
        using var speech=new SpeechService();using var nemo=new NemoRecognizer();using var whisper=new WhisperRecognizer();
        async Task<SpeechAudio> Render(string text)
        {
            var sw=System.Diagnostics.Stopwatch.StartNew();
            SpeechAudio result=await speech.SynthesizeAsync(text,"en",1,CancellationToken.None);
            Console.WriteLine($"LONG_RENDER chars={text.Length} seconds={(double)result.Samples.Length/result.Rate:F3} elapsed={sw.Elapsed.TotalMilliseconds:F0}ms text={text}");
            return result;
        }
        var whole=Resample(await Render(sentence));
        for(int i=0;i<whole.Length;i+=16000)
        {
            var window=whole.Skip(i).Take(16000).ToArray();
            Console.WriteLine($"LONG_ENERGY second={i/16000} rms={Math.Sqrt(window.Average(x=>(double)x*x)):F4}");
        }
        var fullNemo=await nemo.RecognizeAsync(pack,whole,"en",CancellationToken.None);
        Console.WriteLine("LONG_FULL_PARAKEET "+fullNemo);
        var fullWhisper=await whisper.RecognizeAsync(WhisperPackage.InstalledPath,whole,"en",CancellationToken.None);
        Console.WriteLine("LONG_FULL_WHISPER "+fullWhisper);
        for(int i=0;i<whole.Length;i+=5*16000)
        {
            var part=whole.Skip(i).Take(6*16000).ToArray();
            if(part.Length<8000)break;
            Console.WriteLine($"LONG_WINDOW_WHISPER start={i/16000} "+await whisper.RecognizeAsync(WhisperPackage.InstalledPath,part,"en",CancellationToken.None));
        }
        var split=VoxTranslator.Split(sentence)??throw new Exception("Cannot split article sentence.");
        if(split.left+split.separator+split.right!=sentence)throw new Exception("Split changed source.");
        foreach(string text in new[]{split.left,split.right})
        {
            var part=Resample(await Render(text));
            Console.WriteLine("LONG_SPLIT_PARAKEET "+await nemo.RecognizeAsync(pack,part,"en",CancellationToken.None));
            Console.WriteLine("LONG_SPLIT_WHISPER "+await whisper.RecognizeAsync(WhisperPackage.InstalledPath,part,"en",CancellationToken.None));
        }
        await speech.UnloadAsync();await nemo.UnloadAsync();await whisper.UnloadAsync();
        Console.WriteLine("LONG_SPEECH_DIAGNOSTIC_COMPLETE no acoustic endpoint or saved audio.");
    }
    // Research only: find a length policy which prevents actual speech
    // omission on the same public fixture, without changing production.
    internal static async Task ChunkCheck(string articlePath)
    {
        Console.OutputEncoding=System.Text.Encoding.UTF8;
        var article=File.ReadAllText(articlePath);int start=article.IndexOf("NASA made the news Wednesday",StringComparison.Ordinal);
        if(start<0)throw new Exception("Article missing.");int end=article.IndexOf('.',start);
        var real=article[start..(end+1)];
        string[] texts={real,"The library opens at nine every morning. Visitors can read books and newspapers in the quiet room. It is not open on Sunday.",
            "The meeting is not at noon. Please meet the guide at ten past nine near the main entrance, not the north entrance."};
        await SpeechVoicePackage.VerifyAsync(CancellationToken.None);
        var pack=NemoPackages.Find("parakeet-v2-en-int8")??throw new Exception("Missing reference recognizer.");await pack.VerifyAsync(CancellationToken.None);
        using var speech=new SpeechService();using var nemo=new NemoRecognizer();
        string[] Words(string value)=>System.Text.RegularExpressions.Regex.Matches(value.ToLowerInvariant(),@"[\p{L}\p{N}]+").Select(x=>x.Value).ToArray();
        int Edits(string source,string result){var a=Words(source);var b=Words(result);int[] prev=Enumerable.Range(0,b.Length+1).ToArray();
            for(int i=1;i<=a.Length;i++){var next=new int[b.Length+1];next[0]=i;for(int j=1;j<=b.Length;j++)next[j]=Math.Min(Math.Min(next[j-1]+1,prev[j]+1),prev[j-1]+(a[i-1]==b[j-1]?0:1));prev=next;}
            return prev[b.Length];}
        IEnumerable<string> Parts(string text,int limit)
        {
            if(text.Length<=limit){yield return text;yield break;}
            var split=VoxTranslator.Split(text)??throw new Exception("No safe split.");
            if(split.left+split.separator+split.right!=text)throw new Exception("Source split changed characters.");
            foreach(var p in Parts(split.left,limit))yield return p;
            foreach(var p in Parts(split.right,limit))yield return p;
        }
        foreach(int limit in new[]{72,60,48,36})
        foreach(string text in texts)
        {
            var parts=Parts(text,limit).ToArray();
            if(!Words(string.Join(" ",parts)).SequenceEqual(Words(text)))throw new Exception("Source words changed.");
            var recognized=new List<string>();double total=0,first=0,seconds=0;
            foreach(string part in parts)
            {
                var sw=System.Diagnostics.Stopwatch.StartNew();
                SpeechAudio result=await speech.SynthesizeAsync(part,"en",1,CancellationToken.None);
                double elapsed=sw.Elapsed.TotalMilliseconds;total+=elapsed;if(first==0)first=elapsed;
                seconds+=(double)result.Samples.Length/result.Rate;
                string heard=await nemo.RecognizeAsync(pack,Resample(result),"en",CancellationToken.None)??"";
                recognized.Add(heard);
                Console.WriteLine($"CHUNK_PART cap={limit} len={part.Length} ms={elapsed:F0} edits={Edits(part,heard)} expected={part} actual={heard}");
            }
            string joined=string.Join(" ",recognized);
            Console.WriteLine($"CHUNK_TOTAL cap={limit} chars={text.Length} count={parts.Length} first_ms={first:F0} total_ms={total:F0} seconds={seconds:F3} WER={100.0*Edits(text,joined)/Words(text).Length:F1}%");
        }
        await speech.UnloadAsync();await nemo.UnloadAsync();
        Console.WriteLine("SPEECH_CHUNK_RESEARCH_COMPLETE real article and controls; no production change.");
    }
    internal static async Task ProductionCoverage(string articlePath)
    {
        Console.OutputEncoding=System.Text.Encoding.UTF8;
        var article=File.ReadAllText(articlePath);int start=article.IndexOf("NASA made the news Wednesday",StringComparison.Ordinal);
        if(start<0)throw new Exception("Article missing.");int end=article.IndexOf('.',start);
        var real=article[start..(end+1)];
        string[] texts={real,"The library opens at nine every morning. Visitors can read books and newspapers in the quiet room. It is not open on Sunday.",
            "The meeting is not at noon. Please meet the guide at ten past nine near the main entrance, not the north entrance."};
        string[] Words(string value)=>System.Text.RegularExpressions.Regex.Matches(value.ToLowerInvariant(),@"[\p{L}\p{N}]+").Select(x=>x.Value switch{"9"=>"nine","10"=>"ten",_=>x.Value}).ToArray();
        // Keep short text, indivisible tokens, Unicode and existing non-EN routes unchanged.
        string unit="The library is not open on Sunday.",word=new string('x',70),japanese=new string('日',100);
        if(!SpeechService.Parts(unit,"en").SequenceEqual(new[]{unit})||!SpeechService.Parts(word,"en").SequenceEqual(new[]{word})||
            !SpeechService.Parts(japanese,"ja").SequenceEqual(new[]{japanese})||!SpeechService.Parts(real,"ru").SequenceEqual(new[]{real})||
            !SpeechService.Parts(unit+"\n\n"+unit,"en").SequenceEqual(new[]{unit,unit}))throw new Exception("Existing short/non-English/paragraph behavior changed.");
        await SpeechVoicePackage.VerifyAsync(CancellationToken.None);
        var pack=NemoPackages.Find("parakeet-v2-en-int8")??throw new Exception("Reference recognizer missing.");await pack.VerifyAsync(CancellationToken.None);
        using var speech=new SpeechService();using var nemo=new NemoRecognizer();using var whisper=new WhisperRecognizer();
        foreach(string text in texts)
        {
            var planned=SpeechService.Parts(text,"en").ToArray();
            if(planned.Length<2||planned.Any(x=>x.Length>48)||!Words(string.Join(" ",planned)).SequenceEqual(Words(text)))throw new Exception("Production split lost source words.");
            var recognized=new List<string>();var sw=System.Diagnostics.Stopwatch.StartNew();double first=0,seconds=0;
            await speech.SpeakAsync(text,"en",1,async (audio,ct)=>{
                if(first==0)first=sw.Elapsed.TotalMilliseconds;seconds+=(double)audio.Samples.Length/audio.Rate;
                var pcm=Resample(audio);
                string heard=await nemo.RecognizeAsync(pack,pcm,"en",ct)??"";
                if(recognized.Count>=planned.Length)throw new Exception("Extra speech part.");
                string expected=planned[recognized.Count];
                if(!Words(expected).SequenceEqual(Words(heard))){
                    string second=await whisper.RecognizeAsync(WhisperPackage.InstalledPath,pcm,"en",ct)??"";
                    Console.WriteLine($"PRODUCTION_ASR_DISAGREEMENT expected={expected} parakeet={heard} whisper={second}");
                    if(!Words(expected).SequenceEqual(Words(second)))throw new Exception("Neither recognizer recovered the source part.");
                    heard=second;
                }
                recognized.Add(heard);
            },CancellationToken.None);
            string heard=string.Join(" ",recognized);
            Console.WriteLine($"PRODUCTION_SPEECH chars={text.Length} expected_parts={planned.Length} actual_parts={recognized.Count} first_ms={first:F0} seconds={seconds:F3} heard={heard}");
            if(recognized.Count!=planned.Length||!Words(text).SequenceEqual(Words(heard)))throw new Exception("Production synthesis lost words, times, negation, or order.");
        }
        await speech.UnloadAsync();await nemo.UnloadAsync();await whisper.UnloadAsync();
        Console.WriteLine("PRODUCTION_SPEECH_COVERAGE_PASS English article and controls; non-English unchanged, no acoustic endpoint.");
    }
    private static float[] Resample(SpeechAudio source)
    {
        const double target=16000;int count=checked((int)Math.Round(source.Samples.Length*target/source.Rate));
        if(count<1||count>WaveInput.MaximumSamples)throw new Exception("Resampling bounds.");
        if(source.Rate==target)return source.Samples;
        var result=new float[count];double cutoff=Math.Min(1,target/source.Rate)*.90;
        const int radius=24;
        for(int i=0;i<count;i++){
            double center=i*source.Rate/target,sum=0,weight=0;int left=(int)Math.Floor(center)-radius+1;
            for(int j=left;j<left+2*radius;j++){
                if(j<0||j>=source.Samples.Length)continue;double d=j-center;
                if(Math.Abs(d)>=radius)continue;
                double sinc=Math.Abs(d)<1e-10?cutoff:Math.Sin(Math.PI*cutoff*d)/(Math.PI*d);
                double w=sinc*(.5+.5*Math.Cos(Math.PI*d/radius));sum+=w*source.Samples[j];weight+=w;
            }
            result[i]=(float)Math.Clamp(weight==0?0:sum/weight,-1,1);
        }
        return result;
    }
}
