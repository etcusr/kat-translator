using Kat.Core;
using System.IO;
using System.Net.NetworkInformation;
using System.Runtime.InteropServices;
using System.Text.Json;

namespace Kat.Desktop;

/// Explicit opt-in is scoped to an exact pinned set of transfer bytes. A
/// corrupt/missing preference or unknown network cannot initiate a download.
internal static class ModelSetupConsent
{
    private static string PathName=>Path.Combine(VoxPackage.StorageRoot,"model-download-consent.json");
    internal static HashSet<string> Load()
    {
        try{
            var file=new FileInfo(PathName);
            if(!file.Exists||file.Length>32768||file.Attributes.HasFlag(FileAttributes.ReparsePoint))return new(StringComparer.Ordinal);
            var values=JsonSerializer.Deserialize<string[]>(File.ReadAllText(PathName));
            return values is {Length: <=256}&&values.All(Valid)?values.ToHashSet(StringComparer.Ordinal):new(StringComparer.Ordinal);
        }catch(IOException){}catch(UnauthorizedAccessException){}catch(JsonException){}
        return new(StringComparer.Ordinal);
    }
    private static bool Valid(string? key)=>key is {Length:64}&&key.All(c=>c is >= '0' and <= '9' or >= 'A' and <= 'F');
    internal static void Save(IEnumerable<string> keys)
    {
        var values=keys.Where(Valid).Distinct(StringComparer.Ordinal).Take(256).ToArray();
        Directory.CreateDirectory(VoxPackage.StorageRoot);
        string temporary=PathName+"."+Guid.NewGuid().ToString("N")+".part";
        try{File.WriteAllBytes(temporary,JsonSerializer.SerializeToUtf8Bytes(values));File.Move(temporary,PathName,true);}
        finally{if(File.Exists(temporary))File.Delete(temporary);}
    }
    // Official Windows Network List Manager: GetCost(NULL) is the overall
    // preferred connection. Accept only the explicit UNRESTRICTED flag alone.
    [ComImport,Guid("DCB00008-570F-4A9B-8D69-199FDBA5723B"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface INetworkCostManager
    {
        [PreserveSig] int GetCost(out uint cost,nint destination);
    }
    internal static bool IsUnrestricted()
    {
        object? manager=null;
        try{
            if(!NetworkInterface.GetIsNetworkAvailable())return false;
            manager=Activator.CreateInstance(Type.GetTypeFromCLSID(new("DCB00C01-570F-4A9B-8D69-199FDBA5723B"),throwOnError:true)!);
            return manager is INetworkCostManager costs&&costs.GetCost(out uint value,0)==0&&value==1;
        }catch(Exception e) when(e is COMException or InvalidCastException or NetworkInformationException or UnauthorizedAccessException or PlatformNotSupportedException or TypeLoadException or System.Reflection.TargetInvocationException){return false;}
        finally{if(manager!=null&&Marshal.IsComObject(manager))Marshal.ReleaseComObject(manager);}
    }
}
