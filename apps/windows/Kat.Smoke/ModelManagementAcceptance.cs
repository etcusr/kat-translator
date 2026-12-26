using Kat.Core;
using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Security.Cryptography;

namespace Kat.Smoke;

internal static class ModelManagementAcceptance
{
    private sealed class InlineProgress(Action<long> report):IProgress<long>{public void Report(long value)=>report(value);}
    private sealed class Fake(Func<HttpRequestMessage,HttpResponseMessage> respond):HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request,CancellationToken token){token.ThrowIfCancellationRequested();return Task.FromResult(respond(request));}
    }
    internal static async Task Run()
    {
        string root=Path.Combine(Path.GetTempPath(),"kat-model-management-"+Guid.NewGuid().ToString("N"));Directory.CreateDirectory(root);
        try{
            byte[] data=new byte[(2<<20)+37];new Random(59).NextBytes(data);
            string file=Path.Combine(root,"synthetic-model");byte[] old="old verified model"u8.ToArray();
            var model=new DownloadModel("synthetic",new("https://huggingface.co/test"),file,data.Length,Convert.ToHexString(SHA256.HashData(data)).ToLowerInvariant());
            async Task Scenario(bool cancel,bool badRange,bool ignoresRange)
            {
                File.WriteAllBytes(file,old);var pause=new DownloadPauseControl();using var lifetime=new CancellationTokenSource(TimeSpan.FromSeconds(10));
                var paused=new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);int requests=0;long next=-1;
                using var client=new HttpClient(new Fake(request=>{
                    int count=Interlocked.Increment(ref requests);
                    long? offset=request.Headers.Range?.Ranges.Single().From;
                    if(count==1){if(offset.HasValue)throw new Exception("Fresh request incorrectly resumed.");return new(HttpStatusCode.OK){Content=new ByteArrayContent(data)};}
                    next=offset??-1;if(next!=(1<<20))throw new Exception("Resume offset is not exact committed bytes.");
                    if(ignoresRange)return new(HttpStatusCode.OK){Content=new ByteArrayContent(data)};
                    var content=new ByteArrayContent(data[(int)next..]);
                    content.Headers.ContentRange=new ContentRangeHeaderValue(badRange?next-1:next,data.Length-1,data.Length);
                    return new(HttpStatusCode.PartialContent){Content=content};
                }));
                bool first=true;
                var work=ModelDownload.StageAsync(client,model,new InlineProgress(n=>{
                    if(first&&n==(1<<20)){first=false;pause.Pause();paused.TrySetResult();}
                }),lifetime.Token,pause);
                await paused.Task.WaitAsync(lifetime.Token);
                await Task.Delay(100,lifetime.Token);
                if(!pause.Paused||work.IsCompleted||requests!=1||!File.ReadAllBytes(file).SequenceEqual(old)||Directory.GetFiles(root,"*.part").Length!=1)
                    throw new Exception("Pause did not retain the owned stage and previous installation.");
                if(cancel)lifetime.Cancel();else pause.Resume();
                if(cancel||badRange){
                    try{await work;throw new Exception("Cancelled/invalid range succeeded.");}
                    catch(OperationCanceledException) when(cancel){}
                    catch(InvalidDataException) when(badRange){}
                    if(!File.ReadAllBytes(file).SequenceEqual(old))throw new Exception("Previous installed file changed.");
                }else{await work;if(requests!=2||!File.ReadAllBytes(file).SequenceEqual(data))throw new Exception("Resumed package not exact.");}
                if(Directory.GetFiles(root,"*.part").Length!=0)throw new Exception("Unowned stage left behind.");
            }
            await Scenario(false,false,false);
            await Scenario(false,false,true);
            await Scenario(false,true,false);
            await Scenario(true,false,false);
            Console.WriteLine("MODEL_TRANSFER_PAUSE_PASS actual shared downloader with synthetic HTTP, no traffic: retained stage, exact Range, ignored range safely restarts, invalid range rejected, cancel paused cleans and preserves old.");
            string other=Path.Combine(root,"other"),prefs=Path.Combine(root,"prefs");File.WriteAllText(other,"other model");File.WriteAllText(prefs,"user settings");
            string pkg=Path.Combine(root,"registered-dir");Directory.CreateDirectory(pkg);
            string a=Path.Combine(pkg,"a"),b=Path.Combine(pkg,"b"),unknown=Path.Combine(pkg,"unknown");File.WriteAllText(a,"a");File.WriteAllText(b,"b");File.WriteAllText(unknown,"unrelated");
            try{ModelPackageRemoval.RemoveExactDirectory(root,pkg,new[]{"a","b"});throw new Exception("Unexpected package entry removed.");}catch(IOException){}
            if(!File.Exists(a)||!File.Exists(b)||!File.Exists(unknown))throw new Exception("Unexpected package contents altered.");
            File.Delete(unknown);ModelPackageRemoval.RemoveExactDirectory(root,pkg,new[]{"a","b"});
            if(Directory.Exists(pkg)||!File.Exists(other)||File.ReadAllText(prefs)!="user settings")throw new Exception("Package scope not exact.");
            string notInside=Path.Combine(root,"..","outside-sentinel");
            try{ModelPackageRemoval.RemoveExactFile(root,notInside);throw new Exception("Outside path accepted.");}catch(IOException){}
            var unknownModel=new DownloadModel("outside",new("https://huggingface.co/test"),file,data.Length,model.Sha256);
            try{ModelPackageRemoval.Remove(unknownModel);throw new Exception("Unregistered package accepted.");}catch(InvalidDataException){}
            ModelPackageRemoval.RemoveExactFile(root,file);
            if(File.Exists(file)||!File.Exists(other)||File.ReadAllText(prefs)!="user settings")throw new Exception("Exact file removal escaped target.");
            Console.WriteLine("MODEL_PACKAGE_REMOVE_PASS isolated fixture only: exact package/file, unexpected entries reject before removal, outside/unregistered reject, other model/settings untouched.");
        }finally{Directory.Delete(root,true);}
    }
}
