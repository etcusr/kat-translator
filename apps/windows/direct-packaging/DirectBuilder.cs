using System.Diagnostics;
using System.Reflection.PortableExecutable;
using System.Security.Cryptography;
using System.Text.Json;
using Kat.Core;
internal static class DirectBuilder {
 static void Exec(string exe,params string[] args){var s=new ProcessStartInfo(exe){UseShellExecute=false};foreach(var a in args)s.ArgumentList.Add(a);using var p=Process.Start(s)??throw new IOException("Tool failed");p.WaitForExit();if(p.ExitCode!=0)throw new IOException("Tool exit "+p.ExitCode);}
 static void NoLinks(string path){for(var d=new DirectoryInfo(path);d!=null;d=d.Parent)if(d.Exists&&d.Attributes.HasFlag(FileAttributes.ReparsePoint))throw new IOException("Linked directory");}
 internal static void Run(string[] args){
 if(!OperatingSystem.IsWindows()||args.Length!=7||args[6]!="--unsigned-preview-owner-approved")throw new ArgumentException("build arch X.Y.Z.N output native publicKeySPKI ISCC --unsigned-preview-owner-approved");
 string arch=args[0],root=Path.GetFullPath(Environment.CurrentDirectory),output=Path.GetFullPath(args[2]),native=Path.GetFullPath(args[3]),compiler=Path.GetFullPath(args[5]);
 if(!DirectUpdateChannel.Supported(arch)||!Version.TryParse(args[1],out var version)||version.ToString()!=args[1]||version.Revision<=0||new[]{version.Major,version.Minor,version.Build,version.Revision}.Any(x=>x<0||x>65535)||(version.Major==0&&version.Minor==0&&version.Build==0))throw new InvalidDataException("Public non-fixture version required");
 var pin=Convert.FromBase64String(args[4]);if(!DirectUpdateChannel.IsValidPublicKey(pin))throw new InvalidDataException("P-256 SPKI public pin required");
 if(!File.Exists(Path.Combine(root,"apps/windows/Kat.Desktop/Kat.Desktop.csproj")))throw new IOException("Repository root required");
 string build=Path.Combine(root,".build"),nativeRoot=Path.Combine(build,"windows-"+arch);
 if(!output.StartsWith(build+Path.DirectorySeparatorChar,StringComparison.OrdinalIgnoreCase)||!native.StartsWith(nativeRoot+Path.DirectorySeparatorChar,StringComparison.OrdinalIgnoreCase))throw new IOException("Build-local paths required");
 NoLinks(output);NoLinks(native);NoLinks(Path.GetDirectoryName(compiler)!);
 if(File.GetAttributes(compiler).HasFlag(FileAttributes.ReparsePoint)||Convert.ToHexString(SHA256.HashData(File.ReadAllBytes(compiler)))!="F02FA0E5F237B47D7ED1EDAE9B991866EC94FE02AF61EB6A73E94F92FE8E0604")throw new InvalidDataException("Pinned official Inno Setup 6.7.4 ISCC required");
 Directory.CreateDirectory(output);string asset=$"kat-translator-{version.ToString(3)}-{version.Revision}-{arch}-setup.exe",result=Path.Combine(output,asset);if(File.Exists(result))throw new IOException("Refusing to overwrite release candidate");
 string stage=Path.Combine(output,"direct-stage-"+Guid.NewGuid().ToString("N"));Directory.CreateDirectory(stage);bool complete=false;
 void CheckPe(string path){using var f=File.OpenRead(path);using var pe=new PEReader(f);if(pe.PEHeaders.CoffHeader.Machine!=(arch=="arm64"?Machine.Arm64:Machine.Amd64))throw new InvalidDataException("Native architecture mismatch: "+Path.GetFileName(path));}
 void Copy(string name){string from=Path.Combine(native,name),to=Path.Combine(stage,name);NoLinks(Path.GetDirectoryName(from)!);if(File.GetAttributes(from).HasFlag(FileAttributes.ReparsePoint))throw new IOException("Linked input");Directory.CreateDirectory(Path.GetDirectoryName(to)!);File.Copy(from,to);if(name.EndsWith(".dll")||name.EndsWith(".exe"))CheckPe(to);}
 try{
 Exec("dotnet","publish",Path.Combine(root,"apps/windows/Kat.Desktop/Kat.Desktop.csproj"),"-c","Release","-r","win-"+arch,"--self-contained","true","-p:DebugType=None","-p:DebugSymbols=false","-p:KatDirectPreview=true","-p:KatDirectUpdateFixture=false","-p:KatIsolatedPackageFixture=false","-p:KatRegionCandidate=false","-p:KatAudioShareCandidate=false","-p:KatDirectUpdateFeedKey="+args[4],"-p:Version="+version,"-p:AssemblyVersion="+version,"-p:FileVersion="+version,"--artifacts-path",Path.Combine(build,"windows-"+arch,"direct-production-obj"),"-o",stage);
    var files=new List<string>{@"licenses\dotnet-LICENSE.txt",@"licenses\dotnet-ThirdPartyNotices.txt",@"licenses\desktop-LICENSE.txt",@"licenses\dotnet-AdditionalNotices.txt",
        "KatVoxRuntime.dll","KatWhisperRuntime.dll","KatOCRRuntime.dll","KatLanguageRuntime.dll","KatIndexRuntime.dll","KatShareRuntime.dll","KatPlaybackRuntime.dll",
        "onnxruntime.dll","onnxruntime_providers_shared.dll","lid.176.ftz","Index-ENGINE-LICENSE.txt","Index-Model-Card.md","Index-Model-LICENSE.txt","Index-NOTICE.txt",
        "LanguageIdentification-NOTICE.txt","ORT-LICENSE.txt","ORT-Privacy.md","ORT-ThirdPartyNotices.txt","PP-OCR-LICENSE.txt","VoxNexus-ENGINE.txt","Whisper-ENGINE.txt",
        @"speech-worker\Kat-Speech-NOTICE.txt",@"speech-worker\KatRecognitionWorker.exe",@"speech-worker\KatSpeechWorker.exe",@"speech-worker\onnxruntime.dll",
        @"speech-worker\onnxruntime_providers_shared.dll",@"speech-worker\ORT-LICENSE.txt",@"speech-worker\ORT-ThirdPartyNotices.txt",@"speech-worker\Sherpa-LICENSE.txt",
        @"speech-worker\sherpa-onnx-c-api.dll",@"speech-worker\silero_vad.onnx",@"tiny-asr-worker\KatTinyWorker.exe",@"tiny-asr-worker\NOTICE.txt",
        @"tiny-asr-worker\Silero-LICENSE.txt",@"tiny-asr-worker\TinyASR-LICENSE.txt",@"tiny-asr-worker\TinyASR-README.md",@"tiny-asr-worker\tinyasr-vad.onnx"};

 if(arch=="arm64")files.Add("KatIndexRuntimeDot.dll");foreach(string name in files)Copy(name);CheckPe(Path.Combine(stage,"KatTranslator.exe"));
 foreach(var f in Directory.EnumerateFiles(stage,"*",SearchOption.AllDirectories)){
 NoLinks(Path.GetDirectoryName(f)!);if(File.GetAttributes(f).HasFlag(FileAttributes.ReparsePoint))throw new IOException("Linked output");string ext=Path.GetExtension(f).ToLowerInvariant();
 if(ext is ".pfx" or ".pem" or ".key" or ".gguf" or ".zip" or ".log" or ".sqlite" or ".db" or ".part" or ".wav" or ".mp3" or ".pdb")throw new InvalidDataException("Unexpected private/model file: "+Path.GetFileName(f));
 if(ext==".onnx"&&Path.GetFileName(f) is not("silero_vad.onnx" or "tinyasr-vad.onnx"))throw new InvalidDataException("Unexpected bundled model");
 }
 var inventory=Directory.EnumerateFiles(stage,"*",SearchOption.AllDirectories).Order().Select(f=>new{file=Path.GetRelativePath(stage,f),size=new FileInfo(f).Length,sha256=Convert.ToHexString(SHA256.HashData(File.ReadAllBytes(f))).ToLowerInvariant()}).ToArray();
 Exec(compiler,"/Qp","/DKatSource="+stage,"/DKatOutput="+output,"/DKatVersion="+version,"/DKatAssetVersion="+version.ToString(3)+"-"+version.Revision,"/DKatArch="+arch,Path.Combine(root,"apps/windows/direct-packaging/Kat.iss"));
 var resource=FileVersionInfo.GetVersionInfo(result);if(!DirectUpdateChannel.InstallerResourcesMatch(resource.ProductName,resource.FileVersion,arch,version))throw new InvalidDataException("Installer resource identity mismatch");
 File.WriteAllText(result+".inventory.json",JsonSerializer.Serialize(new{version=version.ToString(),arch,publicKeySha256=Convert.ToHexString(SHA256.HashData(pin)),installer=asset,size=new FileInfo(result).Length,sha256=Convert.ToHexString(SHA256.HashData(File.ReadAllBytes(result))),files=inventory},new JsonSerializerOptions{WriteIndented=true}));
 complete=true;Console.WriteLine("UNSIGNED_DIRECT_PREVIEW_CANDIDATE "+asset+"; not signed-feed/publication acceptance");
 }finally{if(Directory.Exists(stage))Directory.Delete(stage,true);if(!complete&&File.Exists(result))File.Delete(result);}
 }
}
