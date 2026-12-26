using Kat.Core;
using System.Net;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
internal static class DirectTests {
 public static async Task Run(){
 using var key=ECDsa.Create(ECCurve.NamedCurves.nistP256);var pin=key.ExportSubjectPublicKeyInfo();byte[] artifact=Enumerable.Range(0,65536).Select(x=>(byte)x).ToArray();var v=new Version(0,0,0,42);
 var d=new Dictionary<string,object>{["schema"]=1,["channel"]="preview",["platform"]="windows-win32-preview",["package"]=DirectUpdateChannel.PackageName,["publisher"]=DirectUpdateChannel.Publisher,["architecture"]="arm64",["version"]="0.0.0",["build"]=42,["minWindowsBuild"]=19041,["size"]=artifact.Length,["sha256"]=Convert.ToHexString(SHA256.HashData(artifact)).ToLowerInvariant(),["url"]=DirectUpdateChannel.Asset(v,"arm64").AbsoluteUri,["notes"]=new Dictionary<string,string>{{"en","Test update"}}};
 byte[] Envelope(byte[] p)=>JsonSerializer.SerializeToUtf8Bytes(new{payload=Convert.ToBase64String(p),signature=Convert.ToBase64String(key.SignData(p,HashAlgorithmName.SHA256,DSASignatureFormat.IeeeP1363FixedFieldConcatenation))});
 byte[] Sign(Dictionary<string,object> x)=>Envelope(JsonSerializer.SerializeToUtf8Bytes(x));
 int n=0;void Check(bool ok,string s){if(!ok)throw new Exception(s);n++;}
 void Reject(Action a){try{a();}catch(InvalidDataException){n++;return;}throw new Exception("Accepted invalid metadata");}
 async Task RejectAsync(Func<Task> a){try{await a();}catch(InvalidDataException){n++;return;}catch(IOException){n++;return;}throw new Exception("Accepted invalid transfer");}
 Check(DirectUpdateChannel.InstallerResourcesMatch("Kat Translator Direct Preview arm64                         ","0.0.0.42            ","arm64",v),"Inno padded resources");
 Check(!DirectUpdateChannel.InstallerResourcesMatch("Kat Translator Direct Preview x64","0.0.0.42","arm64",v),"resource arch");
 Check(!DirectUpdateChannel.InstallerResourcesMatch("Kat Translator Direct Preview arm64","0.0.0.41","arm64",v),"resource version");
 var good=Sign(d);var rel=DirectUpdateChannel.Verify(good,pin,"arm64",DirectUpdateChannel.Publisher);
 Check(rel.Asset.Scheme=="https"&&rel.Asset.AbsoluteUri.EndsWith("arm64-setup.exe"),"fixed artifact");
 Check(DirectUpdateChannel.Eligible(rel,new(0,0,0,41),"arm64",26100),"newer");
 Check(!DirectUpdateChannel.Eligible(rel,v,"arm64",26100)&&!DirectUpdateChannel.Eligible(rel,new(0,0,0,43),"arm64",26100),"same/downgrade");
 Check(!DirectUpdateChannel.Eligible(rel,new(0,0,0,41),"x64",26100)&&!DirectUpdateChannel.Eligible(rel,new(0,0,0,41),"arm64",19040),"arch/os");
 foreach(var bad in new (string,object)[]{("channel","stable"),("platform","windows-direct"),("package","KatTranslator"),("publisher","other"),("architecture","x64"),("build",0),("build",65536),("version","00.0.0"),("size",0),("size",long.MaxValue),("sha256","bad"),("url","http://example.invalid/a.exe"),("url","https://github.com/etcusr/kat-translator/releases/download/other.exe"),("notes",new{en="https://invalid"})}){var changed=new Dictionary<string,object>(d){[bad.Item1]=bad.Item2};Reject(()=>DirectUpdateChannel.Verify(Sign(changed),pin,"arm64",DirectUpdateChannel.Publisher));}
 using var other=ECDsa.Create(ECCurve.NamedCurves.nistP256);Reject(()=>DirectUpdateChannel.Verify(good,other.ExportSubjectPublicKeyInfo(),"arm64",DirectUpdateChannel.Publisher));
 Reject(()=>DirectUpdateChannel.Verify(good[..^1],pin,"arm64",DirectUpdateChannel.Publisher));
 Reject(()=>DirectUpdateChannel.Verify(Envelope(Encoding.UTF8.GetBytes(Encoding.UTF8.GetString(JsonSerializer.SerializeToUtf8Bytes(d))[..^1]+",\"schema\":1}")),pin,"arm64",DirectUpdateChannel.Publisher));
 Reject(()=>DirectUpdateChannel.Verify(new byte[32769],pin,"arm64",DirectUpdateChannel.Publisher));
 using var copied=new MemoryStream();await DirectUpdatePackage.CopyVerifiedAsync(new MemoryStream(artifact),copied,rel,CancellationToken.None);Check(copied.ToArray().SequenceEqual(artifact),"copy");
 foreach(var a in new[]{artifact[..^1],artifact.Concat(new byte[]{1}).ToArray(),artifact.Reverse().ToArray()})await RejectAsync(()=>DirectUpdatePackage.CopyVerifiedAsync(new MemoryStream(a),new MemoryStream(),rel,CancellationToken.None));
 using var cancelled=new CancellationTokenSource();cancelled.Cancel();try{await DirectUpdatePackage.CopyVerifiedAsync(new MemoryStream(artifact),new MemoryStream(),rel,cancelled.Token);throw new Exception("cancel failed");}catch(OperationCanceledException){n++;}
 using(var c=new HttpClient(new Fake(good,rel.Asset))){var fetched=await DirectUpdateChannel.CheckWithClientAsync(c,pin,"arm64",DirectUpdateChannel.Publisher,CancellationToken.None);Check(fetched.Version==v,"feed check");}
 var root=Path.Combine(Path.GetTempPath(),"kat-direct-stage-"+Guid.NewGuid().ToString("N"));
 try{
 using(var c=new HttpClient(new Fake(artifact,rel.Asset))){var file=await DirectUpdatePackage.StageWithClientAsync(c,rel,root,CancellationToken.None);Check(File.ReadAllBytes(file).SequenceEqual(artifact),"actual stage");File.Delete(file);}
 using(var c=new HttpClient(new Fake(artifact[..^1],rel.Asset))){await RejectAsync(()=>DirectUpdatePackage.StageWithClientAsync(c,rel,root,CancellationToken.None));Check(!Directory.EnumerateFiles(root).Any(),"failed stage cleanup");}
 using(var c=new HttpClient(new Fake(artifact,rel.Asset,true))){await RejectAsync(()=>DirectUpdatePackage.StageWithClientAsync(c,rel,root,CancellationToken.None));}
 using(var c=new HttpClient(new Fake(artifact,rel.Asset))){var file=await DirectUpdatePackage.StageWithClientAsync(c,rel,root,CancellationToken.None);Check(File.Exists(file),"reuse after failure/cancel");File.Delete(file);}
 }finally{if(Directory.Exists(root))Directory.Delete(root,true);}
 Console.WriteLine("DIRECT_UPDATE_POLICY_PASS "+n+" assertions; exact signed identity, rejection, bounded staged download, cancel/reuse; no install");
 }
 sealed class Fake(byte[] bytes,Uri asset,bool redirect=false):HttpMessageHandler{protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage req,CancellationToken ct){ct.ThrowIfCancellationRequested();if(req.RequestUri!=asset&&req.RequestUri!=DirectUpdateChannel.Feed("arm64"))throw new Exception("Unexpected URL");var r=new HttpResponseMessage(redirect?HttpStatusCode.Redirect:HttpStatusCode.OK){Content=new ByteArrayContent(bytes)};if(redirect)r.Headers.Location=new("https://example.invalid/wrong.exe");return Task.FromResult(r);}}
}
