using System.Diagnostics;
using System.Security.Cryptography;

namespace Kat.Core;

/// <summary>Exact existing MIT Supertonic3 package. Only verified regular
/// archive contents can become a local voice; no untrusted generic extraction.</summary>
public static class SpeechVoicePackage
{
    public const string Id="sherpa-onnx-supertonic-3-tts-int8-2026-05-11";
    public const long ArchiveBytes=128774318;
    public const string Sha256="82fa96f91c4ef8abaae3a14a3f4153facf88bed821d1f7331cec2700f432c427";
    public const string Languages="en ko ja ar bg cs da de el es et fi fr hi hr hu id it lt lv nl pl pt ro ru sk sl sv tr uk vi";
    public static bool Supports(string code)=>Languages.Split(' ').Contains(code,StringComparer.Ordinal);
    public static string InstalledPath=>Path.Combine(VoxPackage.StorageRoot,"voices",Id);
    public static readonly DownloadModel Download=new("Supertonic 3 · 31 offline voices",
        new("https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/"+Id+".tar.bz2"),
        Path.Combine(VoxPackage.StorageRoot,"voice-archives",Id+".tar.bz2"),ArchiveBytes,Sha256);
    // Exact 9 files from shared assets/catalogs/voice-manifests.json.
    private static readonly (string path,long size,string sha)[] files={
        ("LICENSE",1070,"0dfe0d0ba84416fe3879d9a34f4909d8d0137c78d1e95834177b0414ac096fa2"),
        ("README.md",19518,"a96c347945f7c8bc1673bea3525b1ac8d36fdde556e1e0a6a186052429caf863"),
        ("duration_predictor.int8.onnx",3700147,"c3eb91414d5ff8a7a239b7fe9e34e7e2bf8a8140d8375ffb14718b1c639325db"),
        ("text_encoder.int8.onnx",36416150,"c7befd5ea8c3119769e8a6c1486c4edc6a3bc8365c67621c881bbb774b9902ff"),
        ("tts.json",8253,"42078d3aef1cd43ab43021f3c54f47d2d75ceb4e75f627f118890128b06a0d09"),
        ("unicode_indexer.bin",262144,"8402ca48e5189a8950138580b0fff64db6f072f24ac07cd54ba8b2fbb9883b30"),
        ("vector_estimator.int8.onnx",78400833,"20cd86fa5c6effedfda0e7cffe5b0569ca401c440a0c3a1d72bf39286c0db3fd"),
        ("vocoder.int8.onnx",25991073,"e923d60f53f95eb1ce235f1dc33ec56d9c057823c96fa6f8acf98f32b0da6152"),
        ("voice.bin",517168,"67d5209b0ee8ce6c74105ffbe12fe6a7628aea3b4ba2fcb308a4a67938a93ce8")
    };
    internal static IReadOnlyCollection<string> ManifestNames=>files.Select(x=>x.path).ToArray();
    public static bool Installed
    {
        get{try{return Basic(InstalledPath);}catch(IOException){return false;}catch(UnauthorizedAccessException){return false;}}
    }
    private static bool Basic(string path)
    {
        var dir=new DirectoryInfo(path);
        if(!dir.Exists||dir.Attributes.HasFlag(FileAttributes.ReparsePoint))return false;
        var entries=dir.GetFileSystemInfos();
        if(entries.Length!=files.Length||entries.Any(e=>e is not FileInfo||e.Attributes.HasFlag(FileAttributes.ReparsePoint)))return false;
        return files.All(f=>entries.Any(e=>e.Name==f.path&&((FileInfo)e).Length==f.size));
    }
    public static Task VerifyAsync(CancellationToken token)=>VerifyDirectory(InstalledPath,token);
    private static async Task VerifyDirectory(string path,CancellationToken token)
    {
        if(!Basic(path))throw new InvalidDataException("Missing or unexpected voice package files.");
        foreach(var file in files)await VoxPackage.VerifyFileAsync(Path.Combine(path,file.path),file.size,file.sha,token);
    }
    public static async Task InstallAsync(string archive,CancellationToken token)
    {
        await VoxPackage.VerifyFileAsync(archive,ArchiveBytes,Sha256,token);
        if(Installed){try{await VerifyAsync(token);return;}catch(InvalidDataException){/* Preserve old bytes until replacement verified. */}}
        string parent=Path.GetDirectoryName(InstalledPath)!;Directory.CreateDirectory(parent);
        string stage=Path.Combine(parent,".voice-install-"+Guid.NewGuid().ToString("N"));
        string retired=Path.Combine(parent,".voice-replace-"+Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(stage);
        bool oldMoved=false;
        try
        {
            if(new DriveInfo(Path.GetPathRoot(parent)!).AvailableFreeSpace<180*1024*1024)throw new IOException("Not enough storage.");
            // OS tar is used only after exact known archive SHA verification.
            // Archive audited: one top-level directory, nine flat ordinary
            // files, no traversal/symlinks/hardlinks/devices.
            string tar=Path.Combine(Environment.SystemDirectory,"tar.exe");
            if(!File.Exists(tar))throw new IOException("Windows tar support unavailable.");
            var info=new ProcessStartInfo(tar){UseShellExecute=false,CreateNoWindow=true,RedirectStandardOutput=true,RedirectStandardError=true};
            foreach(string item in new[]{"-xjf",archive,"-C",stage})info.ArgumentList.Add(item);
            using var process=Process.Start(info)??throw new IOException("Could not extract voice model.");
            using var registration=token.Register(()=>{try{if(!process.HasExited)process.Kill();}catch(InvalidOperationException){}catch(System.ComponentModel.Win32Exception){}});
            var stdout=process.StandardOutput.BaseStream.CopyToAsync(Stream.Null);var stderr=process.StandardError.BaseStream.CopyToAsync(Stream.Null);
            await process.WaitForExitAsync(CancellationToken.None);await Task.WhenAll(stdout,stderr);token.ThrowIfCancellationRequested();
            if(process.ExitCode!=0)throw new InvalidDataException("Voice archive extraction failed.");
            if(Directory.GetFileSystemEntries(stage).Length!=1)throw new InvalidDataException("Unexpected voice archive layout.");
            string extracted=Path.Combine(stage,Id);
            await VerifyDirectory(extracted,token);token.ThrowIfCancellationRequested();
            if(Directory.Exists(InstalledPath))
            {
                var oldDirectory=new DirectoryInfo(InstalledPath);
                if(oldDirectory.Attributes.HasFlag(FileAttributes.ReparsePoint)||oldDirectory.GetFileSystemInfos().Any(e=>e is not FileInfo||e.Attributes.HasFlag(FileAttributes.ReparsePoint)||!files.Any(f=>f.path==e.Name)))throw new InvalidDataException("Voice directory is a link.");
                Directory.Move(InstalledPath,retired);oldMoved=true;
            }
            try{Directory.Move(extracted,InstalledPath);}
            catch{if(oldMoved&&!Directory.Exists(InstalledPath)){Directory.Move(retired,InstalledPath);oldMoved=false;}throw;}
            if(oldMoved){Directory.Delete(retired,true);oldMoved=false;}
        }
        finally
        {
            if(Directory.Exists(stage))Directory.Delete(stage,true);
            // Never remove an old voice if replacing it failed. Only a verified
            // successful directory commit may delete the precise retired package.
        }
    }
    public static async Task DownloadAndInstallAsync(IProgress<long>? progress,CancellationToken token,DownloadPauseControl? pause=null)
    {
        await ModelDownload.InstallAsync(Download,progress,token,pause);
        if(pause!=null)await pause.WaitAsync(token);
        await InstallAsync(Download.Path,token);
        File.Delete(Download.Path); // our own verified download cache only
    }
}
