using System.Net;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

namespace Kat.Core;

// Release-only Direct channel. The envelope signs exact payload bytes, not a
// reserialized JSON object. No server-controlled executable command or host.
public sealed record WindowsUpdateRelease(Version Version,string Architecture,int MinimumWindowsBuild,long Size,string Sha256,string Publisher,IReadOnlyDictionary<string,string> Notes)
{
    public string ReleaseVersion=>$"{Version.Major}.{Version.Minor}.{Version.Build}";
    public Uri Asset=>WindowsUpdateChannel.Asset(Version,Architecture);
    public string Note(string locale)=>Notes.TryGetValue(locale,out var note)?note:Notes["en"];
}
public static class WindowsUpdateChannel
{
    public const int MaximumFeedBytes=32*1024;
    public const long MaximumPackageBytes=2L*1024*1024*1024;
    public const string FixturePublisher="CN=Kat Isolated Package Test 20261225";
#if KAT_ISOLATED_PACKAGE_FIXTURE
    public const string PackageName="KatTranslator.IsolatedTest";
#else
    public const string PackageName="KatTranslator";
#endif
    private const string FeedRoot="https://etcusr.github.io/kat-translator/updates/";
    private const string Releases="https://github.com/etcusr/kat-translator/releases/download/";
    public static bool Supported(string architecture)=>architecture is "arm64" or "x64";
    public static Uri Feed(string architecture)=>Supported(architecture)?new(FeedRoot+"windows-direct-"+architecture+".json"):throw new InvalidDataException("Unsupported update architecture.");
    public static Uri Asset(Version version,string architecture)
    {
        if(!Supported(architecture)||!ValidVersion(version))throw new InvalidDataException("Unsupported update version.");
        string name=$"{version.Major}.{version.Minor}.{version.Build}";
        return new($"{Releases}windows-v{name}-{version.Revision}/kat-translator-{name}-{version.Revision}-{architecture}.msix");
    }
    private static bool ValidVersion(Version v)=>v.Major is >=0 and <=65535&&v.Minor is >=0 and <=65535&&v.Build is >=0 and <=65535&&v.Revision is >0 and <=65535;
    private static Dictionary<string,JsonElement> Exact(JsonElement node,params string[] names)
    {
        if(node.ValueKind!=JsonValueKind.Object)throw new InvalidDataException("Expected update object.");
        var fields=new Dictionary<string,JsonElement>(StringComparer.Ordinal);
        foreach(var property in node.EnumerateObject())
            if(!names.Contains(property.Name,StringComparer.Ordinal)||!fields.TryAdd(property.Name,property.Value))throw new InvalidDataException("Unexpected update field.");
        if(fields.Count!=names.Length)throw new InvalidDataException("Missing update field.");
        return fields;
    }
    private static string Text(Dictionary<string,JsonElement> obj,string key)=>obj[key].ValueKind==JsonValueKind.String?obj[key].GetString()!:throw new InvalidDataException("Update text expected.");
    private static long Number(Dictionary<string,JsonElement> obj,string key)=>obj[key].ValueKind==JsonValueKind.Number&&obj[key].TryGetInt64(out long value)?value:throw new InvalidDataException("Update integer expected.");
    public static bool IsValidPublicKey(byte[] spki)
    {
        try{using var key=ECDsa.Create();key.ImportSubjectPublicKeyInfo(spki,out int used);return used==spki.Length&&key.KeySize==256&&key.ExportParameters(false).Curve.Oid.Value=="1.2.840.10045.3.1.7";}
        catch(CryptographicException){return false;}
        catch(ArgumentException){return false;}
    }
    public static WindowsUpdateRelease Verify(ReadOnlyMemory<byte> envelope,byte[] pinnedPublicKey,string architecture,string publisher)
    {
        if(envelope.Length is <=0 or >MaximumFeedBytes||!Supported(architecture)||string.IsNullOrWhiteSpace(publisher)||publisher.Length>512||!IsValidPublicKey(pinnedPublicKey))
            throw new InvalidDataException("Update trust is unavailable.");
        try
        {
            using var outer=JsonDocument.Parse(envelope,new JsonDocumentOptions{MaxDepth=5});
            var fields=Exact(outer.RootElement,"payload","signature");
            byte[] bytes=Convert.FromBase64String(Text(fields,"payload")),signature=Convert.FromBase64String(Text(fields,"signature"));
            if(bytes.Length is <=0 or >16*1024||signature.Length!=64)throw new InvalidDataException("Invalid update envelope.");
            using var key=ECDsa.Create();key.ImportSubjectPublicKeyInfo(pinnedPublicKey,out _);
            if(!key.VerifyData(bytes,signature,HashAlgorithmName.SHA256,DSASignatureFormat.IeeeP1363FixedFieldConcatenation))
                throw new InvalidDataException("Update signature invalid.");
            using var document=JsonDocument.Parse(bytes,new JsonDocumentOptions{MaxDepth=5});
            var obj=Exact(document.RootElement,"schema","channel","platform","package","publisher","architecture","version","build","minWindowsBuild","size","sha256","url","notes");
            if(Number(obj,"schema")!=1||Text(obj,"channel")!="stable"||Text(obj,"platform")!="windows-direct"||
                Text(obj,"package")!=PackageName||Text(obj,"publisher")!=publisher||Text(obj,"architecture")!=architecture)
                throw new InvalidDataException("Update identity mismatch.");
            string name=Text(obj,"version");long build=Number(obj,"build"),min=Number(obj,"minWindowsBuild"),size=Number(obj,"size");
            if(!Regex.IsMatch(name,@"\A(0|[1-9][0-9]{0,4})\.(0|[1-9][0-9]{0,4})\.(0|[1-9][0-9]{0,4})\z")||build is <=0 or >65535||
                !Version.TryParse(name+"."+build.ToString(System.Globalization.CultureInfo.InvariantCulture),out var version)||!ValidVersion(version)||
                min is <19041 or >int.MaxValue||size is <=0 or >MaximumPackageBytes)
                throw new InvalidDataException("Invalid update version or bounds.");
            string hash=Text(obj,"sha256");
            if(!Regex.IsMatch(hash,@"\A[0-9a-f]{64}\z")||Text(obj,"url")!=Asset(version,architecture).AbsoluteUri)throw new InvalidDataException("Update artifact mismatch.");
            var notes=new Dictionary<string,string>(StringComparer.Ordinal);
            if(obj["notes"].ValueKind!=JsonValueKind.Object)throw new InvalidDataException("Invalid update notes.");
            foreach(var p in obj["notes"].EnumerateObject())
            {
                if(p.Name is not ("en" or "ru" or "es" or "tr")||p.Value.ValueKind!=JsonValueKind.String||!notes.TryAdd(p.Name,p.Value.GetString()!))
                    throw new InvalidDataException("Invalid update note locale.");
                var note=notes[p.Name];
                if(string.IsNullOrWhiteSpace(note)||Encoding.UTF8.GetByteCount(note)>2048||note.Any(c=>(char.IsControl(c)&&c!='\n')||c is >= '\u202a' and <= '\u202e' or >= '\u2066' and <= '\u2069' or '<' or '>')||
                    Regex.IsMatch(note,@"(?i)https?://|www\."))throw new InvalidDataException("Invalid update note.");
            }
            if(!notes.ContainsKey("en"))throw new InvalidDataException("Missing update note.");
            return new(version,architecture,(int)min,size,hash,publisher,new System.Collections.ObjectModel.ReadOnlyDictionary<string,string>(notes));
        }
        catch(JsonException ex){throw new InvalidDataException("Update descriptor invalid.",ex);}
        catch(FormatException ex){throw new InvalidDataException("Update encoding invalid.",ex);}
        catch(CryptographicException ex){throw new InvalidDataException("Update trust invalid.",ex);}
    }
    public static bool Eligible(WindowsUpdateRelease release,Version installed,string architecture,int windowsBuild)=>
        Supported(architecture)&&release.Architecture==architecture&&ValidVersion(installed)&&release.Version>installed&&
        release.MinimumWindowsBuild<=windowsBuild;
    // Only the fixed official feed. No credentials, cookies, redirect, or
    // package download/install without a separate explicit user action.
    public static async Task<WindowsUpdateRelease> CheckAsync(byte[] pinnedPublicKey,string architecture,string publisher,CancellationToken cancel)
    {
        if(!IsValidPublicKey(pinnedPublicKey))throw new InvalidDataException("Update trust unavailable.");
        using var handler=new HttpClientHandler{AllowAutoRedirect=false,UseCookies=false,UseDefaultCredentials=false,AutomaticDecompression=DecompressionMethods.None};
        using var client=new HttpClient(handler){Timeout=Timeout.InfiniteTimeSpan};
        return await CheckWithClientAsync(client,pinnedPublicKey,architecture,publisher,cancel);
    }
    public static async Task<WindowsUpdateRelease> CheckWithClientAsync(HttpClient client,byte[] pinnedPublicKey,string architecture,string publisher,CancellationToken cancel)
    {
        using var timeout=CancellationTokenSource.CreateLinkedTokenSource(cancel);timeout.CancelAfter(TimeSpan.FromSeconds(20));
        using var request=new HttpRequestMessage(HttpMethod.Get,Feed(architecture));
        request.Headers.CacheControl=new(){NoCache=true};
        request.Headers.AcceptEncoding.ParseAdd("identity");
        using var response=await client.SendAsync(request,HttpCompletionOption.ResponseHeadersRead,timeout.Token);
        if(response.StatusCode!=HttpStatusCode.OK)throw new IOException("Update feed unavailable.");
        var length=response.Content.Headers.ContentLength;
        if(length is >MaximumFeedBytes||response.Content.Headers.ContentEncoding.Any(x=>!x.Equals("identity",StringComparison.OrdinalIgnoreCase)))
            throw new InvalidDataException("Unexpected update response.");
        await using var stream=await response.Content.ReadAsStreamAsync(timeout.Token);
        using var buffer=new MemoryStream();var bytes=new byte[4096];
        while(true){int n=await stream.ReadAsync(bytes,timeout.Token);if(n==0)break;if(buffer.Length+n>MaximumFeedBytes)throw new InvalidDataException("Update feed too large.");buffer.Write(bytes,0,n);}
        if(length.HasValue&&length.Value!=buffer.Length)throw new InvalidDataException("Incomplete update feed.");
        return Verify(buffer.ToArray(),pinnedPublicKey,architecture,publisher);
    }
}
// Wall-clock persisted cooldown. A backward clock never shortens a cooldown.
public sealed record WindowsUpdateCadence(bool Automatic=true,long LastCheck=0,string? LastOffered=null,long OfferedAt=0)
{
    private const long Day=86400,Week=7*Day;
    private Version? OfferedVersion=>Version.TryParse(LastOffered,out var v)?v:null;
    public bool MayCheck(bool manual,long now)=>manual||(Automatic&&now>=LastCheck&&now-LastCheck>=Day);
    public WindowsUpdateCadence RememberCheck(long now)=>this with{LastCheck=Math.Max(now,LastCheck)};
    public bool MayOffer(Version candidate,Version installed,long now)=>candidate>installed&&
        (OfferedVersion is not Version prior||candidate>prior||(candidate==prior&&now>=OfferedAt&&now-OfferedAt>=Week));
    public WindowsUpdateCadence RememberOffer(Version candidate,long now)=>OfferedVersion is Version prior&&candidate<prior?this:this with{LastOffered=candidate.ToString(),OfferedAt=Math.Max(now,OfferedAt)};
}
