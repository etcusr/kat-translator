namespace Kat.Core;

/// <summary>Only exact registered local package files, never arbitrary user
/// paths, histories, preferences, another model, or a followed link.</summary>
public static class ModelPackageRemoval
{
    internal static void RequireOrdinaryAncestors(string path)
    {
        for(var dir=new DirectoryInfo(path);dir!=null;dir=dir.Parent)
            if(dir.Exists&&dir.Attributes.HasFlag(FileAttributes.ReparsePoint))throw new IOException("Linked package path.");
    }
    private static void RequireWithin(string root,string path)
    {
        var parent=Path.GetFullPath(root).TrimEnd(Path.DirectorySeparatorChar,Path.AltDirectorySeparatorChar)+Path.DirectorySeparatorChar;
        if(!Path.GetFullPath(path).StartsWith(parent,StringComparison.OrdinalIgnoreCase))throw new IOException("Package path outside storage.");
    }
    internal static void ValidateFile(string root,string path)
    {
        RequireWithin(root,path);RequireOrdinaryAncestors(Path.GetDirectoryName(path)!);
        if(Directory.Exists(path))throw new IOException("Package file is a directory.");
        if(File.Exists(path)&&File.GetAttributes(path).HasFlag(FileAttributes.ReparsePoint))throw new IOException("Linked package file.");
    }
    internal static void RemoveExactFile(string root,string path)
    {
        ValidateFile(root,path);if(File.Exists(path))File.Delete(path);
    }
    internal static IReadOnlyList<string> ValidateDirectory(string root,string path,IReadOnlyCollection<string> names)
    {
        RequireWithin(root,path);RequireOrdinaryAncestors(path);
        if(File.Exists(path))throw new IOException("Package directory is a file.");
        if(!Directory.Exists(path))return Array.Empty<string>();
        var entries=new DirectoryInfo(path).GetFileSystemInfos();
        if(entries.Any(x=>x is not FileInfo||x.Attributes.HasFlag(FileAttributes.ReparsePoint)||!names.Contains(x.Name,StringComparer.Ordinal)))
            throw new IOException("Unexpected file in package directory; nothing removed.");
        if(entries.Any(x=>x.Attributes.HasFlag(FileAttributes.ReadOnly)))throw new IOException("Read-only package file.");
        return entries.Select(x=>x.FullName).ToArray();
    }
    internal static void RemoveExactDirectory(string root,string path,IReadOnlyCollection<string> names)
    {
        var files=ValidateDirectory(root,path,names);
        foreach(var file in files)RemoveExactFile(root,file);
        if(Directory.Exists(path))Directory.Delete(path,false); // no recursive or wildcard delete
    }
    public static void RemoveVox()=>RemoveExactFile(VoxPackage.StorageRoot,VoxPackage.InstalledPath);
    public static void Remove(DownloadModel model)
    {
        if(!ModelDownload.Catalog.Contains(model)||NemoPackages.All.Any(p=>p.Downloads.Contains(model))||model==SpeechVoicePackage.Download)
            throw new InvalidDataException("Select the complete registered model package.");
        RemoveExactFile(VoxPackage.StorageRoot,model.Path);
    }
    public static void Remove(NemoModelPack pack)
    {
        if(!NemoPackages.All.Contains(pack))throw new InvalidDataException("Unknown registered package.");
        RemoveExactDirectory(VoxPackage.StorageRoot,pack.Path,pack.Files.Select(f=>f.Name).ToArray());
    }
    public static void RemoveVoices()
    {
        // Preflight both owned components before touching either.
        ValidateDirectory(VoxPackage.StorageRoot,SpeechVoicePackage.InstalledPath,SpeechVoicePackage.ManifestNames);
        ValidateFile(VoxPackage.StorageRoot,SpeechVoicePackage.Download.Path);
        RemoveExactDirectory(VoxPackage.StorageRoot,SpeechVoicePackage.InstalledPath,SpeechVoicePackage.ManifestNames);
        RemoveExactFile(VoxPackage.StorageRoot,SpeechVoicePackage.Download.Path);
    }
}
