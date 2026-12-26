using System.Security.Cryptography;
using System.Text;

namespace Kat.Core;

/// Optional private local package only. Nothing here resolves a publisher URL,
/// credentials, or downloads gated model weights. A public release must not
/// include this directory without the separate model distribution review.
public static class VoxBundledPackage
{
    public const string DirectoryName = "vox-bundle";
    public static string Root => Path.Combine(AppContext.BaseDirectory, DirectoryName);
    private sealed record Pin(string Name,long Bytes,string Sha256);
    private static readonly Pin Model = new(VoxPackage.Filename,VoxPackage.Bytes,VoxPackage.Sha256);
    private static readonly Pin[] Notices =
    [
        new("LICENSE",20676,"e7dfddce21a6631b28db9f4641e9e57adda3ec77d8f7fad17dc2d7b0b4a36370"),
        new("GEMMA_TERMS",14059,"8f14717ad1cb6e783cae8dc238640e5e15315ca0cbccba58dd96cc8da5b117a8"),
        new("NOTICE",1650,"5d65145c1310e96fc41de454f509c698d6b7562f7dae5c7ff3ffa0f6cf553d8a")
    ];

    private static void LocalDirectory(string path)
    {
        path=Path.GetFullPath(path);
        if(new Uri(path).IsUnc)throw new IOException("Network bundle directory rejected.");
        for(var dir=new DirectoryInfo(path);dir!=null;dir=dir.Parent)
            if(dir.Exists&&(dir.Attributes&FileAttributes.ReparsePoint)!=0)throw new IOException("Linked bundle directory rejected.");
    }
    private static string FilePath(string root,Pin file)
    {
        LocalDirectory(root);
        var info=new FileInfo(Path.Combine(root,file.Name));
        if(!info.Exists||info.Length!=file.Bytes||(info.Attributes&FileAttributes.ReparsePoint)!=0)
            throw new InvalidDataException("Local bundle missing, linked, or incorrect size.");
        return info.FullName;
    }
    // Cheap presence/length hint only; verification happens on explicit install.
    public static bool Available => AvailableAt(Root);
    internal static bool AvailableAt(string root)
    {
        try{_ = FilePath(root,Model);foreach(var pin in Notices)_=FilePath(root,pin);return true;}
        catch(Exception ex) when(ex is IOException or UnauthorizedAccessException or ArgumentException or UriFormatException or InvalidDataException){return false;}
    }
    internal static IReadOnlyList<string> FileNames=>new[]{Model.Name}.Concat(Notices.Select(x=>x.Name)).ToArray();
    internal static async Task VerifyAsync(string root,CancellationToken token)
    {
        _=await VerifiedNoticesAsync(root,token).ConfigureAwait(false);
        await VoxPackage.VerifyAsync(FilePath(root,Model),token).ConfigureAwait(false);
    }
    public static Task<string> VerifiedNoticesAsync(CancellationToken token)=>VerifiedNoticesAsync(Root,token);
    internal static async Task<string> VerifiedNoticesAsync(string root,CancellationToken token)
    {
        var notices=new StringBuilder("Powered by VoxNexus\n\n");
        foreach(var pin in Notices)
        {
            token.ThrowIfCancellationRequested();
            string path=FilePath(root,pin);
            byte[] bytes=new byte[checked((int)pin.Bytes)];
            await using(var input=new FileStream(path,FileMode.Open,FileAccess.Read,FileShare.Read,4096,FileOptions.Asynchronous|FileOptions.SequentialScan))
            {
                if(input.Length!=pin.Bytes)throw new InvalidDataException("Local bundle notice size changed.");
                await input.ReadExactlyAsync(bytes,token).ConfigureAwait(false);
                if(input.Length!=pin.Bytes)throw new InvalidDataException("Local bundle notice size changed.");
            }
            if(!StringComparer.OrdinalIgnoreCase.Equals(Convert.ToHexString(SHA256.HashData(bytes)),pin.Sha256))
                throw new InvalidDataException("Local bundle notice integrity check failed.");
            notices.AppendLine(pin.Name).AppendLine(new UTF8Encoding(false,true).GetString(bytes)).AppendLine();
        }
        return notices.ToString();
    }
    public static Task InstallAsync(IProgress<long>? progress,CancellationToken token)=>
        InstallAsync(Root,VoxPackage.InstalledPath,progress,token);
    internal static async Task InstallAsync(string root,string destination,IProgress<long>? progress,CancellationToken token)
    {
        // Check legal texts first, then stage the exact model and hash during
        // the one-pass copy. No redundant full read, no partial install.
        _=await VerifiedNoticesAsync(root,token).ConfigureAwait(false);
        string source=FilePath(root,Model);
        destination=Path.GetFullPath(destination);
        string folder=Path.GetDirectoryName(destination)!;
        LocalDirectory(folder);
        if(!StringComparer.OrdinalIgnoreCase.Equals(Path.GetFileName(destination),Model.Name)||
           StringComparer.OrdinalIgnoreCase.Equals(destination,source)||
           File.Exists(destination)&&(File.GetAttributes(destination)&FileAttributes.ReparsePoint)!=0)
            throw new IOException("Invalid local bundle destination.");
        if(File.Exists(destination))
        {
            try
            {
                await VoxPackage.VerifyAsync(destination,token).ConfigureAwait(false);
                progress?.Report(Model.Bytes);return; // do not replace an already verified model
            }
            catch(InvalidDataException){} // explicit repair stages and verifies before replacement
        }
        Directory.CreateDirectory(folder);
        LocalDirectory(folder);
        string stage=destination+"."+Guid.NewGuid().ToString("N")+".part";
        try
        {
            using var hash=IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
            await using(var input=new FileStream(source,FileMode.Open,FileAccess.Read,FileShare.Read,1<<20,FileOptions.Asynchronous|FileOptions.SequentialScan))
            await using(var output=new FileStream(stage,FileMode.CreateNew,FileAccess.Write,FileShare.None,1<<20,FileOptions.Asynchronous|FileOptions.SequentialScan))
            {
                if(input.Length!=Model.Bytes)throw new InvalidDataException("Local bundle model size changed.");
                byte[] buffer=new byte[1<<20];long total=0,lastProgress=0;
                while(true)
                {
                    int count=await input.ReadAsync(buffer,token).ConfigureAwait(false);
                    if(count==0)break;
                    total+=count;if(total>Model.Bytes)throw new InvalidDataException("Local bundle model size changed.");
                    hash.AppendData(buffer,0,count);
                    await output.WriteAsync(buffer.AsMemory(0,count),token).ConfigureAwait(false);
                    if(total-lastProgress>=4L*1024*1024||total==Model.Bytes){lastProgress=total;progress?.Report(total);}
                }
                if(total!=Model.Bytes||!StringComparer.OrdinalIgnoreCase.Equals(Convert.ToHexString(hash.GetHashAndReset()),Model.Sha256))
                    throw new InvalidDataException("Local bundle model integrity check failed.");
                await output.FlushAsync(token).ConfigureAwait(false);
            }
            token.ThrowIfCancellationRequested();
            LocalDirectory(folder);
            if(File.Exists(destination)&&(File.GetAttributes(destination)&FileAttributes.ReparsePoint)!=0)throw new IOException("Linked bundle destination rejected.");
            File.Move(stage,destination,true);
        }
        finally{if(File.Exists(stage))File.Delete(stage);}
    }
}
