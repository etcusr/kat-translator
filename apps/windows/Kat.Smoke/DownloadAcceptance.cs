using Kat.Core;
using System.Net;
using System.Net.Http;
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
    private sealed class Fake(Func<HttpRequestMessage,HttpResponseMessage> response):HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request,CancellationToken token)=>Task.FromResult(response(request));
    }
}
