using System.IO.Compression;
using System.Net;
using System.Net.Http;
using System.Security.Cryptography;
using System.Xml;
using System.Xml.Linq;

namespace Kat.Core;

// The descriptor was verified by WindowsUpdateChannel. This component can
// stage only a bounded MSIX from the official release, never execute a file.
public static class WindowsUpdatePackage
{
    private static bool AssetRedirect(Uri uri)=>uri.IsAbsoluteUri&&uri.Scheme=="https"&&uri.IsDefaultPort&&uri.UserInfo.Length==0&&
        uri.Fragment.Length==0&&uri.IdnHost=="release-assets.githubusercontent.com"&&uri.AbsolutePath.StartsWith("/github-production-release-asset",StringComparison.Ordinal);
    public static bool VerifyIdentity(Stream package,WindowsUpdateRelease release)
    {
        try
        {
            using var zip=new ZipArchive(package,ZipArchiveMode.Read,true);
            var manifests=zip.Entries.Where(x=>x.FullName.Equals("AppxManifest.xml",StringComparison.OrdinalIgnoreCase)).ToArray();
            if(manifests.Length!=1||manifests[0].FullName!="AppxManifest.xml"||manifests[0].Length is <=0 or >65536)return false;
            using var stream=manifests[0].Open();
            using var reader=XmlReader.Create(stream,new XmlReaderSettings{DtdProcessing=DtdProcessing.Prohibit,XmlResolver=null,MaxCharactersInDocument=65536});
            var doc=XDocument.Load(reader);
            XNamespace ns="http://schemas.microsoft.com/appx/manifest/foundation/windows10";
            if(doc.Root?.Name!=ns+"Package")return false;
            var ids=doc.Root.Elements(ns+"Identity").ToArray();
            if(ids.Length!=1)return false;
            var id=ids[0];
            return (string?)id.Attribute("Name")==WindowsUpdateChannel.PackageName&&
                (string?)id.Attribute("Publisher")==release.Publisher&&
                (string?)id.Attribute("ProcessorArchitecture")==release.Architecture&&
                (string?)id.Attribute("Version")==release.Version.ToString()&&
                string.IsNullOrEmpty((string?)id.Attribute("ResourceId"));
        }
        catch(InvalidDataException){return false;}
        catch(XmlException){return false;}
    }
    public static async Task CopyVerifiedAsync(Stream input,Stream output,WindowsUpdateRelease release,CancellationToken cancel)
    {
        if(release.Size is <=0 or >WindowsUpdateChannel.MaximumPackageBytes)throw new InvalidDataException("Invalid package size.");
        using var hash=IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
        long total=0;var buffer=new byte[128*1024];
        while(true)
        {
            int n=await input.ReadAsync(buffer,cancel);if(n==0)break;
            total+=n;if(total>release.Size)throw new InvalidDataException("Package exceeds expected size.");
            hash.AppendData(buffer,0,n);await output.WriteAsync(buffer.AsMemory(0,n),cancel);
        }
        cancel.ThrowIfCancellationRequested();
        if(total!=release.Size||!Convert.ToHexString(hash.GetHashAndReset()).Equals(release.Sha256,StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("Update integrity invalid.");
    }
    public static async Task<string> StageAsync(WindowsUpdateRelease release,string root,CancellationToken cancel)
    {
        using var handler=new HttpClientHandler{AllowAutoRedirect=false,UseCookies=false,UseDefaultCredentials=false,AutomaticDecompression=DecompressionMethods.None};
        using var client=new HttpClient(handler){Timeout=Timeout.InfiniteTimeSpan};
        return await StageWithClientAsync(client,release,root,cancel);
    }
    // Same exact stage/identity/hash path for the compile-time isolated
    // file-backed test transport. Ordinary builds instantiate the fixed HTTPS handler.
    public static async Task<string> StageWithClientAsync(HttpClient client,WindowsUpdateRelease release,string root,CancellationToken cancel)
    {
        using var deadline=CancellationTokenSource.CreateLinkedTokenSource(cancel);deadline.CancelAfter(TimeSpan.FromMinutes(30));
        var token=deadline.Token;
        Directory.CreateDirectory(root);
        // Reject linked directory ancestors, including any reparse point above
        // the app-owned cache. Never trust a path from the feed.
        for(var dir=new DirectoryInfo(root);dir!=null;dir=dir.Parent)
            if((dir.Attributes&FileAttributes.ReparsePoint)!=0)throw new InvalidDataException("Linked update cache.");
        // A prior installer handoff may keep its package open. Only remove
        // old, exact app-owned names, and never follow a link.
        foreach(var old in new DirectoryInfo(root).EnumerateFiles("kat-update-*.msix",SearchOption.TopDirectoryOnly))
            if(System.Text.RegularExpressions.Regex.IsMatch(old.Name,@"\Akat-update-[0-9a-f]{32}\.msix\z")&&
                !old.Attributes.HasFlag(FileAttributes.ReparsePoint)&&old.LastWriteTimeUtc<DateTime.UtcNow.AddDays(-7))
                try{old.Delete();}catch(IOException){}catch(UnauthorizedAccessException){}
        if(new DriveInfo(Path.GetPathRoot(root)!).AvailableFreeSpace<release.Size+32*1024*1024)throw new IOException("Not enough storage.");
        string file=Path.Combine(root,"kat-update-"+Guid.NewGuid().ToString("N")+".msix");
        bool complete=false,owned=false;HttpResponseMessage? response=null;
        try
        {
            Uri uri=release.Asset;
            for(int hop=0;hop<=2;hop++)
            {
                if(hop>0&&!AssetRedirect(uri))throw new InvalidDataException("Untrusted update redirect.");
                using var request=new HttpRequestMessage(HttpMethod.Get,uri);
                request.Headers.AcceptEncoding.ParseAdd("identity");
                response=await client.SendAsync(request,HttpCompletionOption.ResponseHeadersRead,token);
                if((int)response.StatusCode is 301 or 302 or 303 or 307 or 308)
                {
                    var location=response.Headers.Location;response.Dispose();response=null;
                    if(location==null||hop==2)throw new InvalidDataException("Invalid update redirect.");
                    uri=new Uri(uri,location);continue;
                }
                break;
            }
            if(response?.StatusCode!=HttpStatusCode.OK)throw new IOException("Update package unavailable.");
            if(response.Content.Headers.ContentLength is long length&&length!=release.Size||
                response.Content.Headers.ContentEncoding.Any(x=>!x.Equals("identity",StringComparison.OrdinalIgnoreCase)))
                throw new InvalidDataException("Invalid update length or encoding.");
            await using(var input=await response.Content.ReadAsStreamAsync(token))
            await using(var output=new FileStream(file,FileMode.CreateNew,FileAccess.Write,FileShare.None,128*1024,FileOptions.Asynchronous))
            {owned=true;await CopyVerifiedAsync(input,output,release,token);await output.FlushAsync(token);output.Flush(true);}
            await using(var checkedFile=new FileStream(file,FileMode.Open,FileAccess.Read,FileShare.Read))
                if(!VerifyIdentity(checkedFile,release))throw new InvalidDataException("Update package identity invalid.");
            token.ThrowIfCancellationRequested();complete=true;return file;
        }
        finally{response?.Dispose();if(owned&&!complete&&File.Exists(file))File.Delete(file);}
    }
}
