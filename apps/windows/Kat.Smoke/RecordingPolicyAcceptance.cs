using Kat.Core;
using System.Buffers;
using System.Runtime.InteropServices;

internal static class RecordingPolicyAcceptance
{
    private sealed class PacketPool:ArrayPool<float>
    {
        private readonly HashSet<float[]> outstanding=[];
        internal int Count=>outstanding.Count;
        public override float[] Rent(int minimumLength){
            var data=new float[minimumLength+7];
            outstanding.Add(data);
            return data;
        }
        public override void Return(float[] array,bool clearArray=false){
            if(!clearArray||!outstanding.Remove(array))throw new Exception("Uncleared or double-returned PCM.");
            Array.Clear(array);
        }
    }

    private static void PacketChecks()
    {
        var pool=new PacketPool();
        var queue=new RecordingPackets(pool);
        if(queue.TryWrite(0,512)||queue.TryWrite([])||queue.TryWrite(new float[32001]))
            throw new Exception("Invalid callback accepted.");
        float[] source=[-0.25f,0f,0.5f];
        for(int i=0;i<256;i++)
            if(!queue.TryWrite(source))throw new Exception("Packet queue filled early.");
        source[0]=1;
        if(queue.TryWrite(source)||pool.Count!=256)throw new Exception("Queue overflow leaked PCM.");
        if(!queue.Reader.TryRead(out var first)||first.Count!=3||first[0]!=-0.25f||first[2]!=0.5f)
            throw new Exception("Packet did not preserve the exact callback range.");
        queue.Release(first);
        queue.Complete();
        if(queue.TryWrite(source))throw new Exception("Packet accepted after stop.");
        queue.Drain();
        if(pool.Count!=0)throw new Exception("Pending PCM not returned after stop.");

        // A 30-minute capture at 16 kHz with 10 ms packets, on one thread
        // to isolate PCM handoff allocations from VAD traffic and inference.
        const int length=160,packets=180000;
        var samples=new float[length];
        var pin=GCHandle.Alloc(samples,GCHandleType.Pinned);
        try{
            nint address=pin.AddrOfPinnedObject();
            var native=new RecordingPackets(ArrayPool<float>.Shared);
            void Transfer(int index)
            {
                samples[0]=index;samples[^1]=-index;
                if(!native.TryWrite(address,length))throw new Exception("Callback rejected.");
                samples[0]=-1;
                if(!native.Reader.TryRead(out var block)||block.Count!=length||block[0]!=index||block[length-1]!=-index)
                    throw new Exception("Native callback copied the wrong samples.");
                native.Release(block);
            }
            for(int i=0;i<1000;i++)Transfer(i);
            long start=GC.GetAllocatedBytesForCurrentThread();
            for(int i=0;i<packets;i++)Transfer(i);
            long allocated=GC.GetAllocatedBytesForCurrentThread()-start;
            native.Complete();
            if(allocated>packets*length*sizeof(float)/10)throw new Exception("PCM packets still allocate per callback.");
            Console.WriteLine($"RECORDING_PACKETS_PASS packets={packets} payload_bytes={packets*length*sizeof(float)} allocated_bytes={allocated}");
        }finally{pin.Free();}
    }

    private sealed class DispatcherProbe:SynchronizationContext
    {
        internal int Posts;
        public override void Post(SendOrPostCallback d,object? state)
        {
            Interlocked.Increment(ref Posts);
            base.Post(d,state);
        }
    }
    private static async Task CaptureChecks()
    {
        var dispatcher=new DispatcherProbe();
        using var release=new ManualResetEventSlim();
        var recording=new RecordingSession((_,started)=>{
            if(!release.Wait(TimeSpan.FromSeconds(10)))throw new Exception("Recording not released.");
            started();
            return new(new float[]{-1f,0f,1f},false);
        });
        var saved=SynchronizationContext.Current;
        Task<CapturedSpeech?> pending;
        try{
            SynchronizationContext.SetSynchronizationContext(dispatcher);
            pending=recording.StartAsync(()=>{},CancellationToken.None);
        }finally{SynchronizationContext.SetSynchronizationContext(saved);release.Set();}
        var result=await pending;
        if(dispatcher.Posts!=0||result?.Samples.Length!=3)throw new Exception("Recording validation waited on the UI.");
        foreach(float bad in new[]{float.NaN,float.PositiveInfinity,-1.01f,1.01f}){
            var broken=new RecordingSession((_,_)=>new(new float[]{0f,bad},false));
            try{await broken.StartAsync(()=>{},CancellationToken.None);throw new Exception("Invalid capture accepted.");}
            catch(InvalidDataException){}
        }
        using var cancel=new CancellationTokenSource();
        var abandoned=new RecordingSession((_,_)=>{cancel.Cancel();return new(new float[]{float.NaN},false);});
        try{await abandoned.StartAsync(()=>{},cancel.Token);throw new Exception("Cancelled clip returned.");}
        catch(OperationCanceledException) when(cancel.IsCancellationRequested){}
    }

    internal static async Task ActualVad(string fixture)
    {
        float[] input=await AudioFileInput.ReadAsync(fixture,CancellationToken.None);
        if(input.Length<16000||input.Length>20*16000)throw new InvalidDataException("Short public speech fixture required.");
        var saved=SynchronizationContext.Current;
        var dispatcher=new DispatcherProbe();
        Task<RecordingVad> opening;
        try{
            SynchronizationContext.SetSynchronizationContext(dispatcher);
            opening=RecordingVad.StartAsync(4,CancellationToken.None);
        }finally{SynchronizationContext.SetSynchronizationContext(saved);}
        await using var worker=await opening;
        var first=new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        worker.ObserveFrame=(frame,_)=>{
            if(!first.Task.IsCompleted&&frame.AsSpan().SequenceEqual(input.AsSpan(0,512)))first.TrySetResult();
        };
        // Split a frame between unequal native packets and leave a gap
        // longer than the reply timeout after the first completed decision.
        var pin=GCHandle.Alloc(input,GCHandleType.Pinned);
        try{
            var start=pin.AddrOfPinnedObject();
            worker.Append(start,160);
            worker.Append(start+160*sizeof(float),352);
        }finally{pin.Free();}
        await first.Task.WaitAsync(TimeSpan.FromSeconds(10));
        await Task.Delay(3200);
        foreach(var frame in input.Skip(512).Chunk(512)){worker.Append(frame);await Task.Delay(8);}
        // Exact digital silence, same local worker path as recording; no
        // microphone/device, no synthetic claim about physical capture.
        for(int i=0;i<180&&!worker.Stopped&&!worker.Failed;i++){worker.Append(new float[512]);await Task.Delay(8);}
        await worker.Complete();
        if(dispatcher.Posts!=0||worker.Failed||!worker.Stopped||!worker.HeardSpeech)
            throw new Exception("Silero used the dispatcher, timed out while idle or missed speech/silence.");
        Console.WriteLine("RECORDING_VAD_ACTUAL_PASS actual verified Silero speech and four-second silence, local fixture only.");
    }
    internal static async Task Run()
    {
        PacketChecks();
        await CaptureChecks();
        long frequency=System.Diagnostics.Stopwatch.Frequency;
        foreach(int limit in new[]{30,60,120,600,1800})
        {
            long now=0;
            var session=new RecordingSession((control,started)=>{
                now=500*frequency;
                if(control()!=0)throw new Exception("Endpoint preparation counted as recording");
                started();
                now+=(limit-1)*frequency;
                if(control()!=0)throw new Exception("Recording stopped early");
                now+=frequency;
                if(control()!=1)throw new Exception("Selected limit not propagated");
                return new CapturedSpeech(new[]{0f},false);
            },limit,()=>now);
            var result=await session.StartAsync(()=>{},CancellationToken.None);
            if(result?.ReachedLimit!=true)throw new Exception("Limit stop must be indicated");
        }
        using var cts=new CancellationTokenSource();
        var stopped=new RecordingSession((control,started)=>{started();cts.Cancel();if(control()!=2)throw new Exception("Cancellation must beat stop");return null;},30,()=>0);
        try{await stopped.StartAsync(()=>{},cts.Token);throw new Exception("Unexpected result");}catch(OperationCanceledException){}
        var neverOpen=new RecordingSession(30);neverOpen.RequestStop();
        if(await neverOpen.StartAsync(()=>throw new Exception("Never open native input"),CancellationToken.None)!=null)throw new Exception("Unexpected pre-stop input");
        var quiet=new RecordingSilence(4);
        for(int i=0;i<124;i++)if(quiet.Observe(false))throw new Exception("Silence stopped too early.");
        if(!quiet.Observe(false)||quiet.HeardSpeech)throw new Exception("Four-second silence boundary incorrect.");
        var speech=new RecordingSilence(4);speech.Observe(true);for(int i=0;i<20;i++)speech.Observe(false);speech.Observe(true);
        if(!speech.HeardSpeech||speech.Stopped||speech.Boundaries.Count!=1)throw new Exception("Real pause boundary not tracked.");
        int rate=16000;var slices=LongRecordingRecognition.Partition(250*rate,new[]{110*rate,217*rate});
        if(slices.Count!=3||slices[0].End!=110*rate||slices[1].Start!=110*rate||slices[1].End!=217*rate||slices.Any(x=>x.Overlap||x.End-x.Start>WaveInput.MaximumSamples))throw new Exception("Long recording quiet partition mismatch.");
        var forced=LongRecordingRecognition.Partition(250*rate,null);
        if(forced.Count!=3||forced[1].Start!=120*rate-rate/2||!forced[1].Overlap||forced[0].Overlap)throw new Exception("Bounded overlap partition mismatch.");
        foreach(int length in new[]{120*rate+1,121*rate,239*rate+rate/2+1,RecordingSession.MaximumSamples}){
            var parts=LongRecordingRecognition.Partition(length,null);
            if(parts[0].Start!=0||parts[^1].End!=length||parts.Any(p=>p.End-p.Start>WaveInput.MaximumSamples))
                throw new Exception("Forced recording bounds changed.");
            for(int i=1;i<parts.Count;i++)
                if(!parts[i].Overlap||parts[i-1].End-parts[i].Start!=rate/2||parts[i].End-parts[i-1].End<3*rate)
                    throw new Exception("Forced tail has too little new audio or incorrect overlap.");
        }
        var clip=new CapturedSpeech(new float[125*rate],false,QuietBoundaries:new[]{110*rate});int calls=0;
        var joined=await LongRecordingRecognition.Run(clip,(data,t)=>Task.FromResult<string?>(++calls==1?"one repeated":"repeated two"),CancellationToken.None);
        if(calls!=2||joined!="one repeated repeated two")throw new Exception("Intentional repeated words lost at quiet boundary.");
        var continuous=new CapturedSpeech(new float[250*rate],false);
        foreach(string? middle in new string?[]{null,"   ","two"}){
            calls=0;
            var transcript=await LongRecordingRecognition.Run(continuous,(data,t)=>Task.FromResult<string?>(
                (++calls) switch {1=>"one",2=>middle,_=>"one two three"}),CancellationToken.None);
            string expected=middle=="two"?"one two one two three":"one one two three";
            if(calls!=3||transcript!=expected)throw new Exception("Deduplication reached beyond the adjacent recording segment.");
        }
        calls=0;
        var adjacent=await LongRecordingRecognition.Run(continuous,(data,t)=>Task.FromResult<string?>(
            (++calls) switch {1=>"one two",2=>"two three",_=>"three four"}),CancellationToken.None);
        if(calls!=3||adjacent!="one two three four")throw new Exception("Real adjacent overlap was duplicated.");
        var shortClip=new CapturedSpeech(new float[rate],false);
        using var late=new CancellationTokenSource();
        int reads=0;
        Task<string?> Late(float[] data,CancellationToken cancel)
        {
            reads++;late.Cancel();
            return Task.FromResult<string?>("late");
        }
        for(int i=0;i<2;i++){
            try{await LongRecordingRecognition.Run(shortClip,Late,late.Token);throw new Exception("Short ASR accepted a cancelled result.");}
            catch(OperationCanceledException) when(late.IsCancellationRequested){}
        }
        if(reads!=1)throw new Exception("Cancelled short ASR started inference.");
        try{
            await LongRecordingRecognition.Run(shortClip,(_,_)=>Task.FromResult<string?>(new string('a',100001)),CancellationToken.None);
            throw new Exception("Short ASR skipped the transcript limit.");
        }catch(InvalidDataException){}
        const string original="Поезд прибудет 22.18.16 октября.";
        if(WhisperDateTimeRepair.NeedsRetry(original,"ru")||WhisperDateTimeRepair.NeedsRetry(original,"en",true)||
            !WhisperDateTimeRepair.NeedsRetry(original,"ru",true)||
            WhisperDateTimeRepair.Repair(original,"Поезд прибудет. Двадцать два восемнадцать шестнадцатого октября.")!="Поезд прибудет 22:18, 16 октября.")
            throw new Exception("Conservative date/time repair failed.");
        foreach(string retry in new[]{"Поезд прибудет двадцать два девятнадцать шестнадцатого октября.","Самолёт прибудет двадцать два восемнадцать шестнадцатого октября.","Поезд прибудет двадцать два восемнадцать шестнадцать октября."})
            if(WhisperDateTimeRepair.Repair(original,retry)!=original)throw new Exception("Unrelated/different date-time evidence changed result.");
        foreach(string value in new[]{"Версия 22.18.16.","Код 22.18.16 октября.","Встреча 22.18.31 апреля.","Встреча 122.18.16 октября.","Встреча 22.18.16 октября, автобус 23.10.17 октября."})
            if(WhisperDateTimeRepair.NeedsRetry(value,"ru",true))throw new Exception("Invalid/ambiguous triple accepted.");
        Console.WriteLine("PASS: synthetic actual shared recording control at 30/60/120/600/1800 s; exact silence, long partition, retained repeated words, preparation excluded, limit signal, cancellation and pre-stop no native input.");
    }
}
