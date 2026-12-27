using Kat.Core;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text.Json;
using System.Windows;

namespace Kat.Desktop;

// A distinct Win32 channel, never a fallback for failed MSIX trust.
internal static class DirectUpdateIdentity
{
    [DllImport("kernel32.dll")] private static extern int GetCurrentPackageFullName(ref uint length,nint name);
    internal static InstalledUpdateIdentity? Current()
    {
#if !KAT_DIRECT_PREVIEW
        return null;
#else
        try
        {
            uint length=0;
            if(GetCurrentPackageFullName(ref length,0)!=15700)return null; // APPMODEL_ERROR_NO_PACKAGE
            string? Meta(string key)=>typeof(MainWindow).Assembly.GetCustomAttributes<AssemblyMetadataAttribute>().SingleOrDefault(x=>x.Key==key)?.Value;
            string? pin=Meta("KatDirectUpdateFeedKey");
            if(string.IsNullOrWhiteSpace(pin)||Meta("KatDistributionChannel")!="windows-win32-preview")return null;
            byte[] key=Convert.FromBase64String(pin);if(!DirectUpdateChannel.IsValidPublicKey(key))return null;
            string? arch=RuntimeInformation.ProcessArchitecture switch{Architecture.Arm64=>"arm64",Architecture.X64=>"x64",_=>null};
            var version=typeof(MainWindow).Assembly.GetName().Version;
            if(arch==null||version==null||version.Revision<=0)return null;
            string folder=VoxPackage.DirectUpdateFixture?"Kat Direct Isolated Test "+arch:"Kat Translator Direct Preview "+arch;
            string expected=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"Programs",folder);
            if(!Path.GetFullPath(AppContext.BaseDirectory).TrimEnd(Path.DirectorySeparatorChar).Equals(expected,StringComparison.OrdinalIgnoreCase))return null;
            return new(version,arch,VoxPackage.DirectUpdateFixture?DirectUpdateChannel.FixturePublisher:DirectUpdateChannel.Publisher,key);
        }
        catch(FormatException){return null;}catch(InvalidOperationException){return null;}catch(ArgumentException){return null;}catch(CryptographicException){return null;}
#endif
    }
}
internal sealed record DirectUpdateCadence(bool Automatic=true,long LastCheck=0,string? LastOffered=null,long OfferedAt=0,string? HighestVerified=null)
{
    private WindowsUpdateCadence Base=>new(Automatic,LastCheck,LastOffered,OfferedAt);
    internal bool MayCheck(bool manual,long now)=>Base.MayCheck(manual,now);
    internal bool MayOffer(Version candidate,Version installed,long now)=>Base.MayOffer(candidate,installed,now);
    internal bool MayAccept(Version candidate)=>!Version.TryParse(HighestVerified,out var highest)||candidate>=highest;
    internal DirectUpdateCadence RememberCheck(long now)=>this with {LastCheck=Math.Max(now,LastCheck)};
    internal DirectUpdateCadence RememberOffer(Version candidate,long now)=>this with {LastOffered=candidate.ToString(),OfferedAt=Math.Max(now,OfferedAt)};
}
internal sealed class DirectUpdates
{
    internal InstalledUpdateIdentity? Identity{get;}=DirectUpdateIdentity.Current();
    internal bool Available=>Identity!=null;
    private static string PathName=>Path.Combine(VoxPackage.StorageRoot,"windows-preview-update-preferences.json");
    private static string Cache=>Path.Combine(VoxPackage.StorageRoot,"windows-preview-update-cache");
    private CancellationTokenSource? active;internal bool Busy=>active!=null;
    internal DirectUpdateCadence Preferences{get;private set;}=Load();
    internal DirectUpdateRelease? Candidate{get;private set;}
    private static long Now=>DateTimeOffset.UtcNow.ToUnixTimeSeconds();
    private static DirectUpdateCadence Load()
    {
        try{var file=new System.IO.FileInfo(PathName);if(!file.Exists||file.Length>4096||file.Attributes.HasFlag(FileAttributes.ReparsePoint))return new();
            var value=JsonSerializer.Deserialize<DirectUpdateCadence>(File.ReadAllText(file.FullName));
            return value is not null&&value.LastCheck>=0&&value.OfferedAt>=0?value:new();}
        catch(IOException){}catch(UnauthorizedAccessException){}catch(JsonException){}
        return new();
    }
    private void Save(DirectUpdateCadence value)
    {
        Directory.CreateDirectory(VoxPackage.StorageRoot);
        string temporary=PathName+"."+Guid.NewGuid().ToString("N")+".part";
        try{File.WriteAllText(temporary,JsonSerializer.Serialize(value));File.Move(temporary,PathName,true);Preferences=value;}
        finally{if(File.Exists(temporary))File.Delete(temporary);}
    }
    private bool WithPreferences(Func<DirectUpdateCadence,bool> action)
    {
        using var preferenceLock=new Mutex(false,VoxPackage.DirectUpdateFixture?@"Local\KatTranslator.DirectIsolatedTest.UpdatePreferences.v1":@"Local\KatTranslator.DirectPreview.UpdatePreferences.v1");
        bool held=false;
        try
        {
            try{held=preferenceLock.WaitOne(TimeSpan.FromSeconds(2));}
            catch(AbandonedMutexException){held=true;}
            if(!held)throw new IOException("Update preference lock busy.");
            Preferences=Load();return action(Preferences);
        }
        finally{if(held)preferenceLock.ReleaseMutex();}
    }
    internal void SetAutomatic(bool value)=>WithPreferences(current=>{Save(current with{Automatic=value});return true;});
    private bool ClaimCheck(bool manual)=>WithPreferences(current=>
    {if(!current.MayCheck(manual,Now))return false;Save(current.RememberCheck(Now));return true;});

    internal void Cancel()=>active?.Cancel();
    internal async Task<DirectUpdateRelease?> CheckAsync(bool manual,CancellationToken cancel)
    {
        if(Identity is not {} id||active!=null||!ClaimCheck(manual))return null;
        using var token=CancellationTokenSource.CreateLinkedTokenSource(cancel);active=token;
        try
        {
            // Atomic cross-process claim records attempts as well as successes.
            Candidate=null;
#if KAT_DIRECT_UPDATE_FIXTURE
            using var fixtureClient=DirectFixtureTransport.Feed(id.Architecture);
            var release=await DirectUpdateChannel.CheckWithClientAsync(fixtureClient,id.FeedKey,id.Architecture,id.Publisher,token.Token);
#else
            var release=await DirectUpdateChannel.CheckAsync(id.FeedKey,id.Architecture,id.Publisher,token.Token);
#endif
            if(DirectUpdateChannel.Eligible(release,id.Version,id.Architecture,Environment.OSVersion.Version.Build))
            {
                if(Version.TryParse(Preferences.LastOffered,out var seen)&&release.Version<seen)return null;
                if(!WithPreferences(current=>{if(!current.MayAccept(release.Version))return false;Save(current with{HighestVerified=release.Version.ToString()});return true;}))return null;
                Candidate=release;
            }
            return Candidate;
        }
        finally{active=null;}
    }
    internal bool TryRememberOffer(DirectUpdateRelease release)=>Identity is {} id&&WithPreferences(current=>
    {
        if(!current.Automatic||!current.MayOffer(release.Version,id.Version,Now))return false;
        Save(current.RememberOffer(release.Version,Now));return true;
    });
    // Only the currently verified candidate, a genuine newer package for this
    // installed identity, and an explicit application UI action may reach this.
    // Standard Inno Setup UI owns confirmation/installation. Never use a shell
    // command, elevation, forced shutdown, or arbitrary path from metadata.
    internal async Task StageAndOpenAsync(DirectUpdateRelease release,CancellationToken cancel)
    {
        if(Identity is not {} id||active!=null||!ReferenceEquals(Candidate,release)||
            !DirectUpdateChannel.Eligible(release,id.Version,id.Architecture,Environment.OSVersion.Version.Build))throw new InvalidOperationException("No verified candidate.");
        using var token=CancellationTokenSource.CreateLinkedTokenSource(cancel);active=token;
        string? staged=null;bool handedOff=false;
        try
        {
#if KAT_DIRECT_UPDATE_FIXTURE
            using var fixtureClient=DirectFixtureTransport.Package(release);
            staged=await DirectUpdatePackage.StageWithClientAsync(fixtureClient,release,Cache,token.Token);
#else
            staged=await DirectUpdatePackage.StageAsync(release,Cache,token.Token);
#endif
            // Mark provenance before taking the read-only sharing lock (ADS writes share the file lock).
            File.WriteAllText(staged+":Zone.Identifier","[ZoneTransfer]\r\nZoneId=3\r\nHostUrl="+release.Asset.AbsoluteUri+"\r\n");
            await using var opened=new FileStream(staged,FileMode.Open,FileAccess.Read,FileShare.Read);
            if(opened.Length!=release.Size||!Convert.ToHexString(await SHA256.HashDataAsync(opened,token.Token)).Equals(release.Sha256,StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("Staged update integrity failed.");
            // The signed hash binds this exact installer. Check its fixed version
            // resources as a packaging-error guard, not a substitute for the signature.
            var info=System.Diagnostics.FileVersionInfo.GetVersionInfo(staged);
            if(!DirectUpdateChannel.InstallerResourcesMatch(info.ProductName,info.FileVersion,id.Architecture,release.Version))
                throw new InvalidDataException("Direct installer identity mismatch.");
            token.Token.ThrowIfCancellationRequested();
            // Preserve Internet-zone provenance. Never unblock an installer or
            // suppress Windows' own security UI. No arguments or silent flags.
            using var launched=System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(staged){UseShellExecute=true});
            if(launched==null)throw new InvalidOperationException("The update installer did not start.");
            handedOff=true;
        }
        finally
        {
            active=null;
            if(staged!=null&&!handedOff)try{File.Delete(staged);}catch(IOException){}catch(UnauthorizedAccessException){}
        }
    }
}
