namespace Kat.Core;

public sealed record NemoFile(string Name,string Url,long Bytes,string Sha256);
public sealed record NemoModelPack(string Id,string Title,string Family,string License,string Source,IReadOnlyList<string> Languages,IReadOnlyList<NemoFile> Files)
{
    public string Path=>System.IO.Path.Combine(VoxPackage.StorageRoot,"models",Id);
    public long Bytes=>Files.Sum(f=>f.Bytes);
    public IEnumerable<DownloadModel> Downloads=>Files.Select(f=>new DownloadModel(Title+" · "+f.Name,new(f.Url),System.IO.Path.Combine(Path,f.Name),f.Bytes,f.Sha256));
    private bool Basic(string path)
    {
        var dir=new DirectoryInfo(path);
        if(!dir.Exists||dir.Attributes.HasFlag(FileAttributes.ReparsePoint))return false;
        var entries=dir.GetFileSystemInfos();
        return entries.Length==Files.Count&&entries.All(e=>e is FileInfo&&!e.Attributes.HasFlag(FileAttributes.ReparsePoint))&&
            Files.All(f=>entries.Any(e=>e.Name==f.Name&&((FileInfo)e).Length==f.Bytes));
    }
    public bool Present{get{try{return Basic(Path);}catch(IOException){return false;}catch(UnauthorizedAccessException){return false;}}}
    private async Task VerifyDirectory(string directory,CancellationToken token)
    {
        if(!Basic(directory))throw new InvalidDataException("Missing or unexpected speech model package files.");
        foreach(var f in Files)await VoxPackage.VerifyFileAsync(System.IO.Path.Combine(directory,f.Name),f.Bytes,f.Sha256,token);
    }
    public Task VerifyAsync(CancellationToken token)=>VerifyDirectory(Path,token);
    // Exact catalog directories are imported atomically: verify the staged
    // regular files, never publish an incomplete package or remove prior bytes
    // before every file passes. No generic archive extraction.
    public Task ImportAsync(string directory,CancellationToken token)
        =>ImportToAsync(directory,Path,token);
    internal Task ImportToAsync(string directory,string destination,CancellationToken token)
        =>Task.Run(()=>ImportDirectory(directory,destination,token),token);
    private async Task ImportDirectory(string directory,string destination,CancellationToken token)
    {
        if(!Basic(directory))throw new InvalidDataException("Missing or unexpected speech model package files.");
        if(System.IO.Path.GetFullPath(directory).Equals(System.IO.Path.GetFullPath(destination),StringComparison.OrdinalIgnoreCase)){
            await VerifyDirectory(directory,token);return;
        }
        if(Basic(destination)){
            bool intact=true;
            try{await VerifyDirectory(destination,token);}catch(InvalidDataException){intact=false;}
            if(intact){await VerifyDirectory(directory,token);return;}
        }
        string parent=System.IO.Path.GetDirectoryName(destination)!;Directory.CreateDirectory(parent);
        if(new DriveInfo(System.IO.Path.GetPathRoot(parent)!).AvailableFreeSpace<Bytes+16*1024*1024)throw new IOException("Not enough storage.");
        string stage=System.IO.Path.Combine(parent,".nemo-stage-"+Guid.NewGuid().ToString("N"));
        string retired=System.IO.Path.Combine(parent,".nemo-retired-"+Guid.NewGuid().ToString("N"));bool moved=false;
        Directory.CreateDirectory(stage);
        try{
            foreach(var f in Files)VoxPackage.CopyToStage(System.IO.Path.Combine(directory,f.Name),System.IO.Path.Combine(stage,f.Name),f.Bytes,f.Sha256,token);
            await VerifyDirectory(stage,token);token.ThrowIfCancellationRequested();
            if(Directory.Exists(destination)){
                var old=new DirectoryInfo(destination);
                if(old.Attributes.HasFlag(FileAttributes.ReparsePoint)||old.GetFileSystemInfos().Any(e=>e is not FileInfo||
                    (e.Attributes&(FileAttributes.ReadOnly|FileAttributes.ReparsePoint))!=0||!Files.Any(f=>f.Name==e.Name)))
                    throw new InvalidDataException("Unexpected existing speech package.");
                token.ThrowIfCancellationRequested();
                Directory.Move(destination,retired);moved=true;
            }
            try{Directory.Move(stage,destination);}
            catch{if(moved&&!Directory.Exists(destination)){Directory.Move(retired,destination);moved=false;}throw;}
            if(moved){Directory.Delete(retired,true);moved=false;}
        }finally{if(Directory.Exists(stage))Directory.Delete(stage,true);}
    }
    // Forward synchronously into the caller's progress sink. Capturing the
    // dispatcher twice could deliver an older file's bytes after completion.
    private sealed class OffsetProgress(IProgress<long> progress,long offset):IProgress<long>
    {
        public void Report(long bytes)=>progress.Report(offset+bytes);
    }
    public async Task DownloadAsync(IProgress<long>? progress,CancellationToken token,DownloadPauseControl? pause=null)
    {
        // Per-file exact pinned download supports retry; package is not ready
        // until every required file and the overall manifest checks.
        if(Directory.Exists(Path)&&new DirectoryInfo(Path).Attributes.HasFlag(FileAttributes.ReparsePoint))throw new InvalidDataException("Speech package is linked.");
        long total=0;
        foreach(var f in Downloads){
            if(pause!=null)await pause.WaitAsync(token);
            try{await ModelDownload.VerifyAsync(f,token);}catch(Exception ex) when(ex is IOException or InvalidDataException){
                await ModelDownload.InstallAsync(f,progress==null?null:new OffsetProgress(progress,total),token,pause);
            }
            total+=f.Bytes;progress?.Report(total);
        }
        await VerifyAsync(token);
    }
}

public static partial class NemoPackages
{
    public static string DetectorPath=>System.IO.Path.Combine(AppContext.BaseDirectory,"speech-worker","silero_vad.onnx");
    public const long DetectorBytes=643854;
    public const string DetectorSha="9e2449e1087496d8d4caba907f23e0bd3f78d91fa552479bb9c23ac09cbb1fd6";
    public static NemoModelPack? Find(string choice)=>All.FirstOrDefault(x=>x.Id==choice);
}
