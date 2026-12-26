using Kat.Core;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text.Json;
using System.Windows;

namespace Kat.Desktop;

internal sealed record InstalledUpdateIdentity(Version Version,string Architecture,string Publisher,byte[] FeedKey);
internal static class WindowsUpdateIdentity
{
    [StructLayout(LayoutKind.Sequential)] private struct PackageId
    {public uint Reserved,Architecture;public ulong Version;public nint Name,Publisher,ResourceId,PublisherId;}
    [DllImport("kernel32.dll")]private static extern int GetCurrentPackageId(ref uint length,nint buffer);
    internal static InstalledUpdateIdentity? Current()
    {
        try
        {
            string? Meta(string key)=>typeof(MainWindow).Assembly.GetCustomAttributes<AssemblyMetadataAttribute>().SingleOrDefault(x=>x.Key==key)?.Value;
            string? pin=Meta("KatWindowsUpdateFeedKey"),publisher=Meta("KatWindowsUpdatePublisher");
            if(string.IsNullOrWhiteSpace(pin)||string.IsNullOrWhiteSpace(publisher))return null;
            if(VoxPackage.IsolatedPackageFixture?publisher!=WindowsUpdateChannel.FixturePublisher:publisher is "CN=Kat Packaging Test" or WindowsUpdateChannel.FixturePublisher)return null;
            byte[] key=Convert.FromBase64String(pin);
            if(!WindowsUpdateChannel.IsValidPublicKey(key))return null;
            uint length=0;if(GetCurrentPackageId(ref length,0)!=122||length>8192||length<Marshal.SizeOf<PackageId>())return null;
            nint buffer=Marshal.AllocHGlobal((int)length);
            try
            {
                if(GetCurrentPackageId(ref length,buffer)!=0)return null;
                var id=Marshal.PtrToStructure<PackageId>(buffer);
                string? arch=id.Architecture switch{12=>"arm64",9=>"x64",_=>null};
                string? process=RuntimeInformation.ProcessArchitecture switch{Architecture.Arm64=>"arm64",Architecture.X64=>"x64",_=>null};
                if(arch==null||arch!=process||Marshal.PtrToStringUni(id.Name)!=WindowsUpdateChannel.PackageName||
                    Marshal.PtrToStringUni(id.Publisher)!=publisher||!string.IsNullOrEmpty(Marshal.PtrToStringUni(id.ResourceId)))return null;
                var v=new Version((int)(id.Version>>48),(int)((id.Version>>32)&65535),(int)((id.Version>>16)&65535),(int)(id.Version&65535));
                return v.Revision>0?new(v,arch,publisher,key):null;
            }
            finally{Marshal.FreeHGlobal(buffer);}
        }
        catch(FormatException){return null;}catch(InvalidOperationException){return null;}catch(ArgumentException){return null;}catch(CryptographicException){return null;}
    }
}

internal static class WindowsPackageTrust
{
    // Microsoft documents WINTRUST_ACTION_GENERIC_VERIFY_V2 for MSIX.
    // No UI suppression of security warnings outside this verification call;
    // a nonzero result blocks the normal App Installer handoff.
    [StructLayout(LayoutKind.Sequential,CharSet=CharSet.Unicode)]private struct FileInfo
    {public uint Size;[MarshalAs(UnmanagedType.LPWStr)]public string Path;public nint File,KnownSubject;}
    [StructLayout(LayoutKind.Sequential,CharSet=CharSet.Unicode)]private struct TrustData
    {public uint Size;public nint Policy,Client;public uint Ui,Revocation,Choice;public nint File;public uint StateAction;public nint StateData,Url;public uint Flags,UiContext;public nint SignatureSettings;}
    [DllImport("wintrust.dll",ExactSpelling=true,CharSet=CharSet.Unicode)]
    private static extern int WinVerifyTrust(nint window,ref Guid action,ref TrustData data);
    internal static bool Verify(string fullPath,Microsoft.Win32.SafeHandles.SafeFileHandle handle)
    {
        var info=new FileInfo{Size=(uint)Marshal.SizeOf<FileInfo>(),Path=fullPath,File=handle.DangerousGetHandle()};
        nint pointer=Marshal.AllocHGlobal(Marshal.SizeOf<FileInfo>());
        var action=new Guid("00AAC56B-CD44-11d0-8CC2-00C04FC295EE");
        Marshal.StructureToPtr(info,pointer,false);
        var data=new TrustData{Size=(uint)Marshal.SizeOf<TrustData>(),Ui=2,Revocation=1,Choice=1,File=pointer,StateAction=1,Flags=0x80};
        try{return WinVerifyTrust(new nint(-1),ref action,ref data)==0;}
        finally
        {
            data.StateAction=2;_ = WinVerifyTrust(new nint(-1),ref action,ref data);
            Marshal.DestroyStructure<FileInfo>(pointer);Marshal.FreeHGlobal(pointer);
            GC.KeepAlive(handle);
        }
    }
}

internal static class WindowsUpdateHandoff
{
    // MSIX virtualizes desktop LocalAppData writes. The logical name Kat
    // opens can be absent outside its package; passing it to App Installer
    // yields "Cannot open app package". Resolve the *already verified*
    // open handle, not a path from metadata, to the actual local DOS file.
    [DllImport("kernel32.dll",CharSet=CharSet.Unicode,ExactSpelling=true,SetLastError=true)]
    private static extern uint GetFinalPathNameByHandleW(Microsoft.Win32.SafeHandles.SafeFileHandle file,System.Text.StringBuilder path,uint chars,uint flags);
    internal static string PhysicalPath(string logical,Microsoft.Win32.SafeHandles.SafeFileHandle file)
    {
        var path=new System.Text.StringBuilder(32768);
        uint count=GetFinalPathNameByHandleW(file,path,(uint)path.Capacity,0);
        if(count==0||count>=path.Capacity)throw new IOException("Verified update path unavailable.");
        string physical=path.ToString();
        if(!physical.StartsWith(@"\\?\",StringComparison.Ordinal)||physical.Length<7||!char.IsAsciiLetter(physical[4])||physical[5]!=':'||physical[6]!='\\')
            throw new InvalidDataException("Update must be a local DOS file.");
        physical=Path.GetFullPath(physical[4..]);
        if(!Path.GetFileName(physical).Equals(Path.GetFileName(logical),StringComparison.OrdinalIgnoreCase)||
            !physical.EndsWith(".msix",StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("Verified update path mismatch.");
        return physical;
    }
}

internal sealed class WindowsUpdates
{
    internal InstalledUpdateIdentity? Identity{get;}=WindowsUpdateIdentity.Current();
    internal bool Available=>Identity!=null;
    private static string PathName=>Path.Combine(VoxPackage.StorageRoot,"windows-update-preferences.json");
    private static string Cache=>Path.Combine(VoxPackage.StorageRoot,"windows-update-cache");
    private CancellationTokenSource? active;internal bool Busy=>active!=null;
    internal WindowsUpdateCadence Preferences{get;private set;}=Load();
    internal WindowsUpdateRelease? Candidate{get;private set;}
    private static long Now=>DateTimeOffset.UtcNow.ToUnixTimeSeconds();
    private static WindowsUpdateCadence Load()
    {
        try{var file=new System.IO.FileInfo(PathName);if(!file.Exists||file.Length>4096||file.Attributes.HasFlag(FileAttributes.ReparsePoint))return new();
            var value=JsonSerializer.Deserialize<WindowsUpdateCadence>(File.ReadAllText(file.FullName));
            return value is not null&&value.LastCheck>=0&&value.OfferedAt>=0?value:new();}
        catch(IOException){}catch(UnauthorizedAccessException){}catch(JsonException){}
        return new();
    }
    private void Save(WindowsUpdateCadence value)
    {
        Directory.CreateDirectory(VoxPackage.StorageRoot);
        string temporary=PathName+"."+Guid.NewGuid().ToString("N")+".part";
        try{File.WriteAllText(temporary,JsonSerializer.Serialize(value));File.Move(temporary,PathName,true);Preferences=value;}
        finally{if(File.Exists(temporary))File.Delete(temporary);}
    }
    private bool WithPreferences(Func<WindowsUpdateCadence,bool> action)
    {
        using var preferenceLock=new Mutex(false,VoxPackage.IsolatedPackageFixture?@"Local\KatTranslator.IsolatedTest.WindowsUpdatePreferences.v1":@"Local\KatTranslator.WindowsUpdatePreferences.v1");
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
    internal async Task<WindowsUpdateRelease?> CheckAsync(bool manual,CancellationToken cancel)
    {
        if(Identity is not {} id||active!=null||!ClaimCheck(manual))return null;
        using var token=CancellationTokenSource.CreateLinkedTokenSource(cancel);active=token;
        try
        {
            // Atomic cross-process claim records attempts as well as successes.
            Candidate=null;
#if KAT_ISOLATED_PACKAGE_FIXTURE
            using var fixtureClient=FixtureUpdateTransport.Feed(id.Architecture);
            var release=await WindowsUpdateChannel.CheckWithClientAsync(fixtureClient,id.FeedKey,id.Architecture,id.Publisher,token.Token);
#else
            var release=await WindowsUpdateChannel.CheckAsync(id.FeedKey,id.Architecture,id.Publisher,token.Token);
#endif
            if(WindowsUpdateChannel.Eligible(release,id.Version,id.Architecture,Environment.OSVersion.Version.Build))
            {
                if(Version.TryParse(Preferences.LastOffered,out var seen)&&release.Version<seen)return null;
                Candidate=release;
            }
            return Candidate;
        }
        finally{active=null;}
    }
    internal bool TryRememberOffer(WindowsUpdateRelease release)=>Identity is {} id&&WithPreferences(current=>
    {
        if(!current.Automatic||!current.MayOffer(release.Version,id.Version,Now))return false;
        Save(current.RememberOffer(release.Version,Now));return true;
    });
    // Only the currently verified candidate, a genuine newer package for this
    // installed identity, and an explicit application UI action may reach this.
    // System App Installer owns confirmation/installation. Never use a shell
    // command, elevation, forced shutdown, or arbitrary path from metadata.
    internal async Task StageAndOpenAsync(WindowsUpdateRelease release,CancellationToken cancel)
    {
        if(Identity is not {} id||active!=null||!ReferenceEquals(Candidate,release)||
            !WindowsUpdateChannel.Eligible(release,id.Version,id.Architecture,Environment.OSVersion.Version.Build))throw new InvalidOperationException("No verified candidate.");
        using var token=CancellationTokenSource.CreateLinkedTokenSource(cancel);active=token;
        string? staged=null;bool handedOff=false;
        try
        {
#if KAT_ISOLATED_PACKAGE_FIXTURE
            using var fixtureClient=FixtureUpdateTransport.Package(release);
            staged=await WindowsUpdatePackage.StageWithClientAsync(fixtureClient,release,Cache,token.Token);
#else
            staged=await WindowsUpdatePackage.StageAsync(release,Cache,token.Token);
#endif
            await using var opened=new FileStream(staged,FileMode.Open,FileAccess.Read,FileShare.Read);
            if(opened.Length!=release.Size||!Convert.ToHexString(await SHA256.HashDataAsync(opened,token.Token)).Equals(release.Sha256,StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("Staged update integrity failed.");
            opened.Position=0;if(!WindowsUpdatePackage.VerifyIdentity(opened,release))throw new InvalidDataException("Staged package identity failed.");
            if(!await Task.Run(()=>WindowsPackageTrust.Verify(staged,opened.SafeFileHandle),token.Token))throw new InvalidDataException("Windows package signature failed.");
            token.Token.ThrowIfCancellationRequested();
            // The .msix extension and path are app-generated. The registered
            // Windows App Installer re-verifies trust and asks the user.
            string physical=WindowsUpdateHandoff.PhysicalPath(staged,opened.SafeFileHandle);
            using var launched=System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(physical){UseShellExecute=true});
            handedOff=true;
        }
        finally
        {
            active=null;
            if(staged!=null&&!handedOff)try{File.Delete(staged);}catch(IOException){}catch(UnauthorizedAccessException){}
        }
    }
}
