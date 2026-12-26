#if KAT_ISOLATED_PACKAGE_FIXTURE
using Kat.Core;
using System.IO;
using System.Net;
using System.Net.Http;

namespace Kat.Desktop;

// Compiled solely into a dedicated test package (separate name/publisher,
// storage, alias and mutex). No environment switch, network endpoint, or
// user input selects this transport in a normal build.
internal sealed class FixtureUpdateTransport(Uri expected,string path,long maximum):HttpMessageHandler
{
    internal static string Root => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "Kat isolated package test feed 20261225");
    internal static HttpClient Feed(string architecture)
    {
        if(!WindowsUpdateChannel.Supported(architecture))throw new InvalidDataException("Invalid fixture architecture.");
        return new(new FixtureUpdateTransport(WindowsUpdateChannel.Feed(architecture),
            Path.Combine(Root,architecture,"feed.json"),WindowsUpdateChannel.MaximumFeedBytes));
    }
    internal static HttpClient Package(WindowsUpdateRelease release)
    {
        if(release.Publisher!=WindowsUpdateChannel.FixturePublisher)throw new InvalidDataException("Fixture publisher mismatch.");
        return new(new FixtureUpdateTransport(release.Asset,Path.Combine(Root,release.Architecture,"candidate.msix"),
            WindowsUpdateChannel.MaximumPackageBytes));
    }
    protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request,CancellationToken token)
    {
        token.ThrowIfCancellationRequested();
        if(request.Method!=HttpMethod.Get||request.RequestUri!=expected)throw new InvalidDataException("Unexpected fixture request.");
        for(var dir=new DirectoryInfo(Path.GetDirectoryName(path)!);dir!=null;dir=dir.Parent)
            if(dir.Exists&&dir.Attributes.HasFlag(FileAttributes.ReparsePoint))throw new InvalidDataException("Linked fixture directory.");
        var file=new FileInfo(path);
        if(!file.Exists||file.Length<=0||file.Length>maximum||file.Attributes.HasFlag(FileAttributes.ReparsePoint))
            throw new InvalidDataException("Fixture data unavailable.");
        var input=new FileStream(file.FullName,FileMode.Open,FileAccess.Read,FileShare.Read,128*1024,FileOptions.Asynchronous|FileOptions.SequentialScan);
        if(input.Length<=0||input.Length>maximum){input.Dispose();throw new InvalidDataException("Fixture bounds.");}
        var response=new HttpResponseMessage(HttpStatusCode.OK){Content=new StreamContent(input)};
        response.Content.Headers.ContentLength=input.Length;return Task.FromResult(response);
    }
}
#endif
