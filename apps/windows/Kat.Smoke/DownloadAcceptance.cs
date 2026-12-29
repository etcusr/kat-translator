using Kat.Core;
using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Security.Cryptography;

internal static class DownloadAcceptance
{
    internal static async Task Run()
    {
        byte[] exact="verified synthetic model fixture"u8.ToArray();
        byte[] previous="old model remains intact"u8.ToArray();
        string root=Path.Combine(Path.GetTempPath(),"Kat-download-test-"+Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        string file=Path.Combine(root,"synthetic");
        var model=new DownloadModel("synthetic",new("https://huggingface.co/test"),file,exact.Length,
            Convert.ToHexString(SHA256.HashData(exact)).ToLowerInvariant());
        try
        {
            async Task Reject(Func<HttpRequestMessage,HttpResponseMessage> respond,bool cancel=false)
            {
                await File.WriteAllBytesAsync(file,previous);
                using var token=new CancellationTokenSource();
                using var client=new HttpClient(new Fake(request=>{var response=respond(request);if(cancel)token.Cancel();return response;}));
                try{await ModelDownload.StageAsync(client,model,null,token.Token);throw new Exception("Invalid download succeeded");}
                catch(Exception e) when(e is IOException or InvalidDataException or OperationCanceledException){}
                if(!(await File.ReadAllBytesAsync(file)).SequenceEqual(previous)||Directory.EnumerateFiles(root).Count()!=1)throw new Exception("Previous file changed or staging leaked.");
            }
            HttpResponseMessage Reply(byte[] data)=>new(HttpStatusCode.OK){Content=new ByteArrayContent(data)};
            await Reject(_=>Reply(exact.Select(x=>(byte)(x^1)).ToArray()));
            await Reject(_=>Reply(new byte[exact.Length+1]));
            await Reject(_=>Reply(new byte[exact.Length-1]));
            await Reject(_=>Reply(exact),true);
            await Reject(_=>new(HttpStatusCode.Redirect){Headers={Location=new Uri("https://example.invalid/fixture")}});
            await Reject(_=>{
                var reply=Reply(exact);
                reply.Content.Headers.ContentRange=new ContentRangeHeaderValue(0,exact.Length-1,exact.Length);
                return reply;
            });
            await InterruptedBody(model,exact,previous);
            await ProgressAndEof(model,exact,previous);
            int count=0;
            using(var client=new HttpClient(new Fake(request=>{
                count++;return count==1?new(HttpStatusCode.Redirect){Headers={Location=new Uri("https://us.aws.cdn.hf.co/fixture")}}:Reply(exact); })))
                await ModelDownload.StageAsync(client,model,null,CancellationToken.None);
            if(count!=2||!(await File.ReadAllBytesAsync(file)).SequenceEqual(exact)||Directory.EnumerateFiles(root).Count()!=1)
                throw new Exception("Verified redirect/download failed");
            Console.WriteLine("PASS: verified staged model download, exact hash/size, invalid redirect, cancel and prior file retention; no network.");
        }
        finally{Directory.Delete(root,true);}
    }
    private static async Task InterruptedBody(DownloadModel model,byte[] exact,byte[] previous)
    {
        const int split=11;
        foreach(string variant in new[]{"disconnect","eof","weak","changed","repeat","bad hash"}){
            await File.WriteAllBytesAsync(model.Path,previous);
            var validator=new EntityTagHeaderValue("\"version1\"",variant=="weak");
            int requests=0;
            using var client=new HttpClient(new Fake(request=>{
                requests++;
                if(requests==1){
                    var first=new HttpResponseMessage(HttpStatusCode.OK){
                        Content=new StreamContent(new Packets(exact[..split],split,variant!="eof"))};
                    first.Content.Headers.ContentLength=exact.Length;
                    first.Headers.ETag=validator;
                    return first;
                }
                if(requests>3||request.Headers.Range?.Ranges.Single().From!=split||
                   request.Headers.IfRange?.EntityTag?.Tag!=(variant=="weak"?null:validator.Tag))
                    throw new Exception("Wrong recovery offset, validator or retry count.");
                var rest=exact[split..];
                if(variant=="bad hash")rest[0]^=1;
                var resumed=new HttpResponseMessage(HttpStatusCode.PartialContent){
                    Content=variant=="repeat"?new StreamContent(new Packets([],1,true)):new ByteArrayContent(rest)};
                resumed.Content.Headers.ContentRange=new ContentRangeHeaderValue(split,exact.Length-1,exact.Length);
                resumed.Headers.ETag=variant=="changed"?new EntityTagHeaderValue("\"version2\""):validator;
                return resumed;
            }));
            bool rejected=variant is "changed" or "repeat" or "bad hash";
            try{
                await ModelDownload.StageAsync(client,model,null,default);
                if(rejected)throw new Exception("Invalid retry installed: "+variant);
            }catch(Exception e) when(rejected&&(e is IOException or InvalidDataException)){}
            if(requests!=(variant=="repeat"?3:2)||
                !(await File.ReadAllBytesAsync(model.Path)).SequenceEqual(rejected?previous:exact)||
                Directory.GetFiles(Path.GetDirectoryName(model.Path)!,"*.part").Length!=0)
                throw new Exception("Invalid transfer result: "+variant);
        }
        Console.WriteLine("DOWNLOAD_RECOVERY_PASS network error, early EOF, strong and weak validators, changed ETag, retry cap and final digest.");
    }

    private static async Task ProgressAndEof(DownloadModel model,byte[] exact,byte[] previous)
    {
        await File.WriteAllBytesAsync(model.Path,previous);
        using var lifetime=new CancellationTokenSource(TimeSpan.FromSeconds(15));
        var pause=new DownloadPauseControl();
        using(var tooLong=new HttpClient(new Fake(_=>new(HttpStatusCode.OK){
            Content=new StreamContent(new Packets([..exact,1],exact.Length))}))){
            var progress=new InlineProgress(n=>{if(n==exact.Length){pause.Pause();pause.Resume();}});
            try{
                await ModelDownload.StageAsync(tooLong,model,progress,lifetime.Token,pause);
                throw new Exception("Pause at 100% bypassed terminal EOF check.");
            }catch(InvalidDataException){}
        }
        if(!(await File.ReadAllBytesAsync(model.Path)).SequenceEqual(previous))
            throw new Exception("Oversized chunked response replaced the old model.");

        foreach(bool abort in new[]{true,false}){
            int calls=0;
            using var full=new HttpClient(new Fake(_=>{
                calls++;return new(HttpStatusCode.OK){Content=new ByteArrayContent(exact)};
            }));
            using var end=CancellationTokenSource.CreateLinkedTokenSource(lifetime.Token);
            var paused=new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            var control=new DownloadPauseControl();
            var finished=ModelDownload.StageAsync(full,model,new InlineProgress(n=>{
                if(n==exact.Length){control.Pause();paused.TrySetResult();}
            }),end.Token,control);
            await paused.Task.WaitAsync(lifetime.Token);
            if(finished.IsCompleted||!control.Paused||!(await File.ReadAllBytesAsync(model.Path)).SequenceEqual(previous))
                throw new Exception("Final pause allowed an early commit.");
            if(abort)end.Cancel();else control.Resume();
            try{await finished;if(abort)throw new Exception("Final pause ignored cancellation.");}
            catch(OperationCanceledException) when(abort&&end.IsCancellationRequested){}
            if(calls!=1||!(await File.ReadAllBytesAsync(model.Path)).SequenceEqual(abort?previous:exact)||
               Directory.GetFiles(Path.GetDirectoryName(model.Path)!,"*.part").Length!=0)
                throw new Exception("Final pause lost data, leaked staging or repeated download.");
        }

        var data=new byte[4096];new Random(502).NextBytes(data);
        using var client=new HttpClient(new Fake(_=>new(HttpStatusCode.OK){
            Content=new StreamContent(new Packets(data,1))}));
        var messages=new List<long>();
        var many=model with{Bytes=data.Length,Sha256=Convert.ToHexString(SHA256.HashData(data))};
        await ModelDownload.StageAsync(client,many,new InlineProgress(messages.Add),lifetime.Token);
        if(messages.Count>=data.Length||messages[0]!=1||messages[^1]!=data.Length||
           !(await File.ReadAllBytesAsync(model.Path)).SequenceEqual(data))
            throw new Exception("Missing progress endpoints, too many updates or changed data.");
        using var cancel=new CancellationTokenSource();
        using var final=new HttpClient(new Fake(_=>new(HttpStatusCode.OK){Content=new ByteArrayContent(exact)}));
        try{
            await ModelDownload.StageAsync(final,model,new InlineProgress(n=>{if(n==exact.Length)cancel.Cancel();}),cancel.Token);
            throw new Exception("Installed a cancelled download.");
        }catch(OperationCanceledException) when(cancel.IsCancellationRequested){}
        if(!(await File.ReadAllBytesAsync(model.Path)).SequenceEqual(data)||
           Directory.GetFiles(Path.GetDirectoryName(model.Path)!,"*.part").Length!=0)
            throw new Exception("Cancellation after final read changed existing file or leaked staging.");
        Console.WriteLine($"DOWNLOAD_PROGRESS_PASS packets={data.Length} reports={messages.Count}, pause at EOF and final cancellation.");
    }

    private sealed class InlineProgress(Action<long> send):IProgress<long>{public void Report(long n)=>send(n);}

    // A non-seekable response prevents StreamContent from inventing a
    // Content-Length and lets the tests separate network reads from writes.
    private sealed class Packets(byte[] data,int size,bool disconnect=false):Stream
    {
        private int offset;
        public override bool CanRead=>true;
        public override bool CanSeek=>false;
        public override bool CanWrite=>false;
        public override long Length=>throw new NotSupportedException();
        public override long Position{get=>throw new NotSupportedException();set=>throw new NotSupportedException();}
        public override int Read(byte[] buffer,int start,int count)=>Read(buffer.AsSpan(start,count));
        public override int Read(Span<byte> buffer)
        {
            if(disconnect&&offset==data.Length)throw new IOException("Synthetic network interruption.");
            int count=Math.Min(Math.Min(buffer.Length,size),data.Length-offset);
            data.AsSpan(offset,count).CopyTo(buffer);offset+=count;return count;
        }
        public override ValueTask<int> ReadAsync(Memory<byte> buffer,CancellationToken cancel=default)
        {cancel.ThrowIfCancellationRequested();return new(Read(buffer.Span));}
        public override Task<int> ReadAsync(byte[] buffer,int start,int count,CancellationToken cancel)
        {cancel.ThrowIfCancellationRequested();return Task.FromResult(Read(buffer,start,count));}
        public override void Flush(){}
        public override void SetLength(long value)=>throw new NotSupportedException();
        public override long Seek(long offset,SeekOrigin origin)=>throw new NotSupportedException();
        public override void Write(byte[] buffer,int offset,int count)=>throw new NotSupportedException();
    }

    private sealed class Fake(Func<HttpRequestMessage,HttpResponseMessage> response):HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request,CancellationToken token)=>Task.FromResult(response(request));
    }
}
