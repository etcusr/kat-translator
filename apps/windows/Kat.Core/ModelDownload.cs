using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Security.Cryptography;

namespace Kat.Core;

public sealed record DownloadModel(string Name, Uri Url, string Path, long Bytes, string Sha256);

public static class ModelDownload
{
    // Exact current shared model descriptors, not arbitrary URLs or new weights.
    public static readonly DownloadModel Whisper=new("Whisper large-v3 turbo Q8",
        new("https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-large-v3-turbo-q8_0.bin?download=true"),
        WhisperPackage.InstalledPath,WhisperPackage.Bytes,WhisperPackage.Sha256);
    public static readonly DownloadModel Index=new("Index-Translate 9B Q4_K_M",
        new("https://huggingface.co/IndexTeam/Index-Translate-9B-GGUF/resolve/d01404384ba429b93f5f63d43573812d103b5bcd/Index-Translate-9B.Q4_K_M.gguf?download=true"),
        IndexPackage.InstalledPath,IndexPackage.Bytes,IndexPackage.Sha256);
    private static DownloadModel Ocr(string name,string url,OcrModel model)=>new(name,new(url),model.Path,model.Bytes,model.Sha256);
    public static readonly DownloadModel Detector=Ocr("PP-OCR v5 detector","https://www.modelscope.cn/models/RapidAI/RapidOCR/resolve/v3.10.0/onnx/PP-OCRv5/det/ch_PP-OCRv5_det_mobile.onnx",OcrPackages.Detector);
    public static readonly DownloadModel English=Ocr("PP-OCR v5 English","https://huggingface.co/monkt/paddleocr-onnx/resolve/7b02d0a30a07ba2b92ad1ff5a8941ae2c633de65/languages/english/rec.onnx",OcrPackages.English);
    public static readonly DownloadModel Russian=Ocr("PP-OCR v5 Russian","https://huggingface.co/monkt/paddleocr-onnx/resolve/7b02d0a30a07ba2b92ad1ff5a8941ae2c633de65/languages/eslav/rec.onnx",OcrPackages.Russian);
    private const string OcrSource="https://huggingface.co/monkt/paddleocr-onnx/resolve/7b02d0a30a07ba2b92ad1ff5a8941ae2c633de65/languages/";
    public static readonly DownloadModel Latin=Ocr("PP-OCR v5 Latin · CS DE ES FR ID IT MS NL PL PT TL TR",OcrSource+"latin/rec.onnx",OcrPackages.Latin);
    public static readonly DownloadModel Chinese=Ocr("PP-OCR v5 Chinese/Japanese",OcrSource+"chinese/rec.onnx",OcrPackages.Chinese);
    public static readonly DownloadModel Korean=Ocr("PP-OCR v5 Korean",OcrSource+"korean/rec.onnx",OcrPackages.Korean);
    public static readonly DownloadModel Thai=Ocr("PP-OCR v5 Thai",OcrSource+"thai/rec.onnx",OcrPackages.Thai);
    public static IReadOnlyList<DownloadModel> OcrRecognitionModels {get;}=Array.AsReadOnly(new[]{English,Russian,Latin,Chinese,Korean,Thai});
    public static IReadOnlyList<DownloadModel> Catalog {get;}=Array.AsReadOnly(new[]{Whisper,Detector,Index,SpeechVoicePackage.Download}.Concat(OcrRecognitionModels).Concat(TinyPackages.All.Select(p=>p.Download)).Concat(NemoPackages.All.SelectMany(p=>p.Downloads)).ToArray());
    public static Task VerifyAsync(DownloadModel model,CancellationToken token)=>VoxPackage.VerifyFileAsync(model.Path,model.Bytes,model.Sha256,token);
    private static bool Approved(Uri uri,Uri publisher)=>uri.IsAbsoluteUri&&uri.Scheme=="https"&&uri.IsDefaultPort&&uri.UserInfo.Length==0&&
        (publisher.IdnHost switch {
            "huggingface.co"=>uri.IdnHost is "huggingface.co" or "us.aws.cdn.hf.co",
            "www.modelscope.cn"=>uri.IdnHost=="www.modelscope.cn",
            "github.com"=>uri.IdnHost is "github.com" or "release-assets.githubusercontent.com",
            "raw.githubusercontent.com"=>uri.IdnHost=="raw.githubusercontent.com",
            _=>false
        });
    public static async Task InstallAsync(DownloadModel model,IProgress<long>? progress,CancellationToken token,DownloadPauseControl? pause=null)
    {
        if(!Catalog.Contains(model))throw new InvalidDataException("Unknown model descriptor.");
        using var handler=new HttpClientHandler{AllowAutoRedirect=false,UseCookies=false,AutomaticDecompression=DecompressionMethods.None,
            UseDefaultCredentials=false};
        using var client=new HttpClient(handler){Timeout=TimeSpan.FromHours(2)};
        await StageAsync(client,model,progress,token,pause);
    }
    // Keep hashing, filesystem checks, stream continuations and durable flush
    // off the caller's dispatcher, including synchronously completed reads.
    internal static Task StageAsync(HttpClient client,DownloadModel model,IProgress<long>? progress,CancellationToken token,DownloadPauseControl? pause=null)
        =>Task.Run(()=>TransferAsync(client,model,progress,token,pause??new DownloadPauseControl()),token);

    private static async Task TransferAsync(HttpClient client,DownloadModel model,IProgress<long>? progress,CancellationToken token,DownloadPauseControl pause)
    {
        token.ThrowIfCancellationRequested();
        ModelPackageRemoval.RequireOrdinaryAncestors(System.IO.Path.GetDirectoryName(model.Path)!);
        Directory.CreateDirectory(System.IO.Path.GetDirectoryName(model.Path)!);
        if(Directory.Exists(model.Path)||File.Exists(model.Path)&&File.GetAttributes(model.Path).HasFlag(FileAttributes.ReparsePoint))throw new IOException("Unexpected model destination.");
        if(new DriveInfo(System.IO.Path.GetPathRoot(model.Path)!).AvailableFreeSpace<model.Bytes+16*1024*1024)
            throw new IOException("Not enough local storage for verified download.");
        string part=model.Path+"."+Guid.NewGuid().ToString("N")+".part";
        bool owned=false;
        try
        {
            var activeTime=new System.Diagnostics.Stopwatch();
            long total=0,lastReport=-100;
            int recoveries=0;
            EntityTagHeaderValue? validator=null;
            var buffer=new byte[1<<20];var eof=new byte[1];
            using var hash=IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
            await using(var write=new FileStream(part,FileMode.CreateNew,FileAccess.Write,FileShare.None,1<<20,FileOptions.Asynchronous))
            {
                owned=true;
                while(total<model.Bytes)
                {
                    token.ThrowIfCancellationRequested();
                    var segment=await pause.BeginAsync(token);var segmentToken=segment.Token;
                    HttpResponseMessage? response=null;activeTime.Start();
                    try
                    {
                        Uri url=model.Url;long offset=total;
                        for(int hop=0;hop<=4;hop++)
                        {
                            if(!Approved(url,model.Url))throw new InvalidDataException("Download destination is not an approved publisher.");
                            using var request=new HttpRequestMessage(HttpMethod.Get,url);
                            if(offset>0){
                                request.Headers.Range=new RangeHeaderValue(offset,null);
                                if(validator!=null)request.Headers.IfRange=new RangeConditionHeaderValue(validator);
                            }
                            response=await client.SendAsync(request,HttpCompletionOption.ResponseHeadersRead,segmentToken);
                            if((int)response.StatusCode is 301 or 302 or 303 or 307 or 308)
                            {
                                var loc=response.Headers.Location;response.Dispose();response=null;
                                if(loc is null||hop==4)throw new InvalidDataException("Invalid download redirect.");
                                url=new Uri(url,loc);continue;
                            }
                            break;
                        }
                        if(response is null)throw new IOException("Publisher did not return a file.");
                        if(response.StatusCode==HttpStatusCode.OK&&response.Content.Headers.Contains("Content-Range"))
                            throw new InvalidDataException("Unexpected partial file in complete response.");
                        if(offset>0&&response.StatusCode==HttpStatusCode.OK)
                        {
                            // Servers without Range support may safely restart
                            // the temporary file. No old installed bytes changed.
                            total=offset=0;write.SetLength(0);write.Position=0;hash.GetHashAndReset();progress?.Report(0);
                        }
                        if(offset==0&&response.StatusCode!=HttpStatusCode.OK)
                            throw new IOException("Publisher did not return a complete file.");
                        var receivedTag=response.Headers.ETag;
                        if(offset>0){
                            var range=response.Content.Headers.ContentRange;
                            if(response.StatusCode!=HttpStatusCode.PartialContent||range==null||
                               !range.Unit.Equals("bytes",StringComparison.OrdinalIgnoreCase)||range.From!=offset||
                               range.To!=model.Bytes-1||range.Length!=model.Bytes)
                                throw new InvalidDataException("Unexpected publisher resume range.");
                            if(validator!=null&&receivedTag!=null&&!validator.Equals(receivedTag))
                                throw new InvalidDataException("Publisher model changed during resume.");
                        }else{
                            validator=receivedTag is {IsWeak:false}&&receivedTag.Tag!="*"?receivedTag:null;
                        }
                        if(response.Content.Headers.ContentLength is long length&&length!=model.Bytes-offset)
                            throw new InvalidDataException("Publisher model size is different.");
                        if(response.Content.Headers.ContentEncoding.Count!=0)
                            throw new InvalidDataException("Unexpected publisher content encoding.");
                        await using var read=await response.Content.ReadAsStreamAsync(segmentToken);
                        // Reuse a single idle timer per response. Bound retries to
                        // interrupted body reads, never hash, protocol or disk errors.
                        using var idle=CancellationTokenSource.CreateLinkedTokenSource(segmentToken);
                        while(total<model.Bytes)
                        {
                            segmentToken.ThrowIfCancellationRequested();
                            if(activeTime.Elapsed>TimeSpan.FromHours(2))throw new IOException("Download time limit exceeded.");
                            int count;
                            try{
                                idle.CancelAfter(TimeSpan.FromSeconds(60));
                                count=await read.ReadAsync(buffer,idle.Token);
                                if(count==0)throw new EndOfStreamException("Downloaded model ended before expected size.");
                                if(count==model.Bytes-total){
                                    // Verify EOF before crediting the last block. A
                                    // pause at 100% must never bypass the size check.
                                    idle.CancelAfter(TimeSpan.FromSeconds(60));
                                    if(await read.ReadAsync(eof,idle.Token)!=0)
                                        throw new InvalidDataException("Downloaded model exceeds expected size.");
                                }
                            }
                            catch(OperationCanceledException e) when(!segmentToken.IsCancellationRequested){
                                throw new IOException("Download stalled.",e);
                            }
                            catch(Exception e) when(e is IOException or HttpRequestException){
                                segmentToken.ThrowIfCancellationRequested();
                                if(total==0||recoveries>=2)throw;
                                recoveries++;
                                break;
                            }
                            finally{idle.CancelAfter(Timeout.InfiniteTimeSpan);}
                            if(count>model.Bytes-total)throw new InvalidDataException("Downloaded model exceeds expected size.");
                            // Commit one bounded chunk completely before honoring
                            // pause/cancel. The exact next Range starts at its end.
                            await write.WriteAsync(buffer.AsMemory(0,count),CancellationToken.None);
                            hash.AppendData(buffer,0,count);total+=count;
                            long now=activeTime.ElapsedMilliseconds;
                            if(now-lastReport>=100||total==model.Bytes){
                                progress?.Report(total);lastReport=now;
                            }
                        }
                    }
                    catch(OperationCanceledException) when(!token.IsCancellationRequested&&segmentToken.IsCancellationRequested)
                    {
                        // Explicit user pause. Close response and continue only
                        // after resume; keep the uniquely owned exact stage.
                    }
                    finally{activeTime.Stop();response?.Dispose();pause.End(segment);}
                }
                await pause.WaitAsync(token);
                if(total!=model.Bytes||!Convert.ToHexString(hash.GetHashAndReset()).Equals(model.Sha256,StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException("Downloaded model integrity check failed.");
                await write.FlushAsync(token);write.Flush(true);
            }
            do{
                await pause.WaitAsync(token);
                ModelPackageRemoval.RequireOrdinaryAncestors(System.IO.Path.GetDirectoryName(model.Path)!);
                if(Directory.Exists(model.Path)||File.Exists(model.Path)&&File.GetAttributes(model.Path).HasFlag(FileAttributes.ReparsePoint))throw new IOException("Unexpected model destination.");
            }while(pause.Paused);
            token.ThrowIfCancellationRequested();
            File.Move(part,model.Path,true);
            owned=false;
        }
        finally{if(owned)File.Delete(part);}
    }
}
