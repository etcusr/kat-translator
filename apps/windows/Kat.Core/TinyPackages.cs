using System.IO.Compression;
using System.Security.Cryptography;

namespace Kat.Core;
public sealed record TinyModelPack(string Slug,long Bytes,int ExpandedBytes,string Sha256,string Revision)
{
    public string Id=>"asr-tinyasr-"+Slug+"-v8";
    public string Path=>System.IO.Path.Combine(VoxPackage.StorageRoot,"models",Id+".tzf.gz");
    public IReadOnlyCollection<string> Languages=>Slug.Split('-').Concat(Slug switch{
        "ar"=>new[]{"arz","ary","apc"},"bg-sr-hr-bs-sl-mk"=>new[]{"sr-Latn"},"nl-sv-no-da-is-af"=>new[]{"nn"},
        "ku"=>new[]{"ckb"},"uz"=>new[]{"uz-Cyrl","en"},_=>Array.Empty<string>()
    }).ToArray();
    public string Decoder(string code)
    {
        if(!Languages.Contains(code))throw new ArgumentException("Language unsupported in this TinyASR pack.");
        return code switch{"zh"=>"zh-Hans","ku"=>"kmr","no"=>"no-Bokmål","nn"=>"no-Nynorsk","uz"=>"uz-Latn",
            "sr-Latn"=>"sr_latn","arz"=>"ar-EG","ary"=>"ar-MA","apc"=>"ar-Levantine",_=>code};
    }
    public DownloadModel Download=>new("TinyASR · "+Slug,new("https://raw.githubusercontent.com/dkaraush/tinyasr/"+Revision+"/models/"+Slug+".tzf.gz"),Path,Bytes,Sha256);
    public bool Present{get{try{var entry=new FileInfo(Path);return entry.Exists&&entry.Length==Bytes&&!entry.Attributes.HasFlag(FileAttributes.ReparsePoint);}catch(IOException){return false;}catch(UnauthorizedAccessException){return false;}}}
    public Task ImportAsync(string source,CancellationToken token)=>VoxPackage.ImportFileAsync(source,Path,Bytes,Sha256,token);
    public async Task<byte[]> ExpandedAsync(CancellationToken token)
    {
        // Hash the same compressed bytes actually decompressed; never trust a
        // mutable path after verification. Exact published expanded size bound.
        var f=new FileInfo(Path);if(!Present||f.Length!=Bytes||ExpandedBytes<=0||ExpandedBytes>50*1024*1024)throw new InvalidDataException("TinyASR package unavailable.");
        var compressed=new byte[checked((int)Bytes)];
        await using(var stream=new FileStream(Path,FileMode.Open,FileAccess.Read,FileShare.Read,65536,true))
        {
            await stream.ReadExactlyAsync(compressed,token);if(stream.ReadByte()!=-1)throw new InvalidDataException("TinyASR package size changed.");
        }
        token.ThrowIfCancellationRequested();
        if(!Convert.ToHexString(SHA256.HashData(compressed)).Equals(Sha256,StringComparison.OrdinalIgnoreCase))throw new InvalidDataException("TinyASR package SHA mismatch.");
        using var buffer=new MemoryStream(compressed,false);using var gzip=new GZipStream(buffer,CompressionMode.Decompress,false);
        byte[] expanded=new byte[ExpandedBytes];await gzip.ReadExactlyAsync(expanded,token);
        if(gzip.ReadByte()!=-1)throw new InvalidDataException("TinyASR expanded size mismatch.");
        token.ThrowIfCancellationRequested();return expanded;
    }
}
public static partial class TinyPackages
{
    public const string EngineRevision="39021c5372df3d311c9968583c60331e03ab097b";
    public static string DetectorPath=>System.IO.Path.Combine(AppContext.BaseDirectory,"tiny-asr-worker","tinyasr-vad.onnx");
    public static TinyModelPack? ForLanguage(string code,bool installedOnly=false)
    {
        var matching=All.Where(x=>x.Languages.Contains(code));
        if(installedOnly)return matching.FirstOrDefault(x=>x.Present);
        return matching.FirstOrDefault(x=>x.Present)??matching.FirstOrDefault();
    }
    internal static async Task<byte[]> DetectorAsync(CancellationToken token)
    {
        const int length=2204103;byte[] data=new byte[length];
        await using(var f=new FileStream(DetectorPath,FileMode.Open,FileAccess.Read,FileShare.Read,65536,true)){await f.ReadExactlyAsync(data,token);if(f.ReadByte()!=-1)throw new InvalidDataException("TinyASR detector size mismatch.");}
        if(!Convert.ToHexString(SHA256.HashData(data)).Equals("f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31",StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("TinyASR detector SHA mismatch.");
        return data;
    }
}
