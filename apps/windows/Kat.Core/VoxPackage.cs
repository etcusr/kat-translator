using System.Globalization;
using System.Buffers;
using System.Security.Cryptography;

namespace Kat.Core;

// Keep these values equal to shared OfflineCore/VoxNexus.swift.
// The build script checks the shared descriptor before packaging.
public static class VoxPackage
{
    public const string Filename = "VoxNexus-MT-0.6B-Q4_0.gguf";
    public const long Bytes = 362850848;
    public const string Sha256 = "8e5bb02399d158d5d4ddf0f9a705115b60d8c2af4f301de43d2bcea7e2b9cd97";
    public const string Codes = "ar bn cs de en es fa fr gu he hi id it ja km ko mr ms my nl pl pt ru ta te th tl tr ur vi zh";
    // Compile-time only. The dedicated signed-test package never opens the
    // normal user's store or shares its instance identity.
#if KAT_DIRECT_UPDATE_FIXTURE
    public const bool DirectUpdateFixture=true;
    public const bool IsolatedPackageFixture=false;
    public const string StorageFolder="Kat translator - direct isolated test 20261226";
#elif KAT_ISOLATED_PACKAGE_FIXTURE
    public const bool DirectUpdateFixture=false;
    public const bool IsolatedPackageFixture=true;
    public const string StorageFolder="Kat translator - isolated package test 20261225";
#else
    public const bool DirectUpdateFixture=false;
    public const bool IsolatedPackageFixture=false;
    public const string StorageFolder="Kat translator";
#endif
#if KAT_DIRECT_PREVIEW
    public const bool DirectPreview=true;
#else
    public const bool DirectPreview=false;
#endif
    public static string StorageRoot => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), StorageFolder);
    public static string InstalledPath => Path.Combine(StorageRoot, "models", Filename);

    private static readonly HashSet<string> SupportedCodes=new(Codes.Split(' '),StringComparer.Ordinal);
    public static bool Supports(string code) => SupportedCodes.Contains(code);
    public static IReadOnlyList<Language> Languages { get; } = Codes.Split(' ').Select(c =>
        new Language(c, CultureInfo.GetCultureInfo(c).EnglishName, CultureInfo.GetCultureInfo(c).NativeName))
        .OrderBy(x => x.Name, StringComparer.Ordinal).ToArray();

    public static Task VerifyAsync(string path, CancellationToken token) => VerifyFileAsync(path, Bytes, Sha256, token);

    internal static Task VerifyFileAsync(string path,long bytes,string sha256,CancellationToken token)
        =>Task.Run(()=>VerifyFile(path,bytes,sha256,token),token);

    private static FileStream OpenModel(string path,long bytes)
    {
        if(!File.Exists(path))throw new InvalidDataException("Model is missing or has an unexpected size.");
        var file=new FileStream(path,FileMode.Open,FileAccess.Read,FileShare.Read,1,FileOptions.SequentialScan);
        try{
            if(file.Length!=bytes)throw new InvalidDataException("Model is missing or has an unexpected size.");
            return file;
        }catch{file.Dispose();throw;}
    }

    private static void VerifyFile(string path,long bytes,string sha256,CancellationToken token)
    {
        token.ThrowIfCancellationRequested();
        using var file=OpenModel(path,bytes);
        CheckContents(file,null,bytes,sha256,token);
    }

    // Run on a worker even for cached files. Hash the bytes passing through
    // the copy buffer, then independently verify the staged file on disk.
    internal static void CheckContents(Stream input,Stream? output,long remaining,string sha256,CancellationToken token)
    {
        using var hash=IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
        const int block=256*1024;
        byte[] buffer=ArrayPool<byte>.Shared.Rent(block);
        try{
            while(remaining>0){
                token.ThrowIfCancellationRequested();
                int count=input.Read(buffer,0,(int)Math.Min(block,remaining));
                if(count==0)throw new InvalidDataException("Model is missing or has an unexpected size.");
                hash.AppendData(buffer,0,count);
                output?.Write(buffer,0,count);
                remaining-=count;
            }
            token.ThrowIfCancellationRequested();
            if(input.ReadByte()!=-1)throw new InvalidDataException("Model is missing or has an unexpected size.");
            if(!StringComparer.OrdinalIgnoreCase.Equals(Convert.ToHexString(hash.GetHashAndReset()),sha256))
                throw new InvalidDataException("Model integrity check failed.");
        }finally{ArrayPool<byte>.Shared.Return(buffer);}
    }

    // The caller owns a fresh stage. For a multi-file package the final
    // independent check is made by VerifyDirectory over the complete set.
    internal static void CopyToStage(string source,string stage,long bytes,string sha256,CancellationToken token)
    {
        token.ThrowIfCancellationRequested();
        using var input=OpenModel(source,bytes);
        var output=new FileStream(stage,FileMode.CreateNew,FileAccess.Write,FileShare.None,1,FileOptions.SequentialScan);
        try{using(output)CheckContents(input,output,bytes,sha256,token);}
        catch{File.Delete(stage);throw;}
    }

    // Stage as a sibling and commit only after hash/size validation. Existing
    // models remain usable on failure. Never delete or overwrite the user's input.
    public static Task ImportAsync(string source, string destination, CancellationToken token) => ImportFileAsync(source, destination, Bytes, Sha256, token);

    internal static Task ImportFileAsync(string source, string destination, long bytes, string sha256, CancellationToken token)
        =>Task.Run(()=>ImportFile(source,destination,bytes,sha256,token),token);

    private static void ImportFile(string source,string destination,long bytes,string sha256,CancellationToken token)
    {
        if (StringComparer.OrdinalIgnoreCase.Equals(Path.GetFullPath(source), Path.GetFullPath(destination)))
        {
            VerifyFile(destination, bytes, sha256, token);
            return;
        }
        token.ThrowIfCancellationRequested();
        Directory.CreateDirectory(Path.GetDirectoryName(Path.GetFullPath(destination))!);
        string temporary = destination + "." + Guid.NewGuid().ToString("N") + ".part";
        CopyToStage(source,temporary,bytes,sha256,token);
        try
        {
            VerifyFile(temporary,bytes,sha256,token);
            token.ThrowIfCancellationRequested();
            File.Move(temporary, destination, overwrite: true);
        }
        catch{File.Delete(temporary);throw;}
    }
}

public record Language(string Code, string Name, string NativeName)
{
    public override string ToString() => $"{Name} · {NativeName} ({Code})";
}
