using System.Runtime.InteropServices;
using System.Text.Json;

namespace Kat.Core;

public static class IndexCapability
{
    private const double MinTokensPerSecond=6;
    private const ulong MinMemory=12348030976;
    private const ulong PortableHeadroom=6979321856;
    internal const ulong OptimizedTotalMemory=16106127360;
    private const ulong OptimizedHeadroom=11811160064;
    public record MemorySample(ulong Total,ulong Available,ulong AvailableCommit);
    public static ulong TotalUsableMemory=>Memory().Total;
    public static ulong RequiredHeadroom=>Headroom(IndexTranslator.BackendName);
    private static ulong Headroom(string backend)=>backend==IndexTranslator.OptimizedBackend?OptimizedHeadroom:PortableHeadroom;
    private static string ReceiptPath(string backend)
    {
        // Preserve the existing optimized receipt format/path. Portable has
        // its own receipt on optimized-capable machines; legacy portable
        // remains readable and can never qualify another backend.
        return Path.Combine(VoxPackage.StorageRoot,backend==IndexTranslator.PortableBackend&&IndexTranslator.OptimizedAvailable?
            "index-capability-portable.json":"index-capability.json");
    }
    [StructLayout(LayoutKind.Sequential)]private struct MemoryStatus
    {
        public uint Size,Load;public ulong Total,Available,TotalPage,AvailablePage,TotalVirtual,AvailableVirtual,Extended;
    }
    [DllImport("kernel32.dll",SetLastError=true)]
    [return:MarshalAs(UnmanagedType.Bool)]private static extern bool GlobalMemoryStatusEx(ref MemoryStatus status);
    public static MemorySample Memory()
    {
        var status=new MemoryStatus{Size=(uint)Marshal.SizeOf<MemoryStatus>()};
        return GlobalMemoryStatusEx(ref status)?new(status.Total,status.Available,status.AvailablePage):new(0,0,0);
    }
    private sealed record Receipt(string Model,string Architecture,string Backend,int Processors,ulong TotalMemory,long LastWrite,double TokensPerSecond);
    private static Receipt? Read(string backend)
    {
        try{var file=new FileInfo(ReceiptPath(backend));if(!file.Exists||file.Length>4096)return null;return JsonSerializer.Deserialize<Receipt>(File.ReadAllText(ReceiptPath(backend)));}
        catch(Exception e) when(e is IOException or UnauthorizedAccessException or JsonException){return null;}
    }
    internal static bool FitsMemory(string backend,MemorySample memory)
    {
        ulong total=backend==IndexTranslator.OptimizedBackend?OptimizedTotalMemory:MinMemory;
        ulong need=Headroom(backend);
        return memory.Total>=total&&memory.Available>=need&&memory.AvailableCommit>=need;
    }
    public static bool CanLoad=>Qualified().Any(b=>FitsMemory(b,Memory()));
    private static IEnumerable<string> Supported()
    {
        if(IndexTranslator.OptimizedAvailable)yield return IndexTranslator.OptimizedBackend;
        if(IndexTranslator.RuntimeAvailable)yield return IndexTranslator.PortableBackend;
    }
    private static double? ReceiptSpeed(string backend)
    {
        var file=new FileInfo(IndexPackage.InstalledPath);if(!file.Exists||file.Length!=IndexPackage.Bytes)return null;
        var memory=Memory();var receipt=Read(backend);
        if(receipt==null||receipt.Model!=IndexPackage.Sha256||receipt.Architecture!=RuntimeInformation.ProcessArchitecture.ToString()||
           receipt.Backend!=backend||receipt.Processors!=Environment.ProcessorCount||receipt.TotalMemory!=memory.Total||receipt.LastWrite!=file.LastWriteTimeUtc.Ticks||
           !double.IsFinite(receipt.TokensPerSecond))return null;
        return receipt.TokensPerSecond;
    }
    private static string[] Qualified()=>Supported().Where(b=>ReceiptSpeed(b)>=MinTokensPerSecond).ToArray();
    public static (bool ready,string reason) Status()
    {
        try{
            if(!IndexTranslator.RuntimeAvailable)return(false,"Index runtime not included.");
            var file=new FileInfo(IndexPackage.InstalledPath);
            if(!file.Exists||file.Length!=IndexPackage.Bytes)return(false,"Download or import the verified Index9B model first.");
            if(Memory().Total<MinMemory)return(false,"At least 11.5 GiB usable RAM is required.");
            var valid=Qualified();
            if(valid.Length==0)
            {
                string measured=string.Join("; ",Supported().Select(b=>ReceiptSpeed(b) is double speed?$"{b}: {speed:F1} tok/s":$"{b}: unbenchmarked"));
                return(false,"Run the local model benchmark in Settings (minimum 6 tok/s). "+measured);
            }
            return(true,"Verified benchmark · "+string.Join("; ",valid.Select(b=>$"{b}: {ReceiptSpeed(b):F1} tok/s"))+".");
        }catch(Exception e) when(e is IOException or UnauthorizedAccessException){return(false,"Model storage unavailable.");}
    }
    // Same exact route implementation is tested with injected memory and
    // initializer; no environment override or test mode in the product.
    internal static async Task<string> RouteAsync(IReadOnlyCollection<string> qualified,Func<MemorySample> memory,
        Func<string,CancellationToken,Task> load,CancellationToken token)
    {
        foreach(string backend in new[]{IndexTranslator.OptimizedBackend,IndexTranslator.PortableBackend})
        {
            token.ThrowIfCancellationRequested();
            if(!qualified.Contains(backend)||!FitsMemory(backend,memory()))continue;
            try{await load(backend,token);token.ThrowIfCancellationRequested();return backend;}
            catch(IndexInitializationException){token.ThrowIfCancellationRequested();}
            catch(DllNotFoundException){token.ThrowIfCancellationRequested();}
            catch(BadImageFormatException){token.ThrowIfCancellationRequested();}
        }
        throw new IndexInitializationException("Index requires more available RAM/commit or a working independently benchmarked backend. More accurate translation remains selected; free memory, retry, or change the selection explicitly.");
    }
    public static async Task<string> LoadForTranslationAsync(IndexTranslator index,CancellationToken token)
    {
        var status=Status();
        if(!status.ready)throw new IndexInitializationException("Index requires a verified compatible model and benchmark. "+status.reason+" More accurate translation remains selected.");
        var qualified=Qualified();
        if(index.ActiveBackend is string active&&qualified.Contains(active))return active;
        await index.UnloadAsync();
        return await RouteAsync(qualified,Memory,(b,t)=>index.LoadAsync(IndexPackage.InstalledPath,t,b),token);
    }
    public static async Task<double> ProbeAsync(IndexTranslator index,CancellationToken token,string? requested=null)
    {
        string backend=requested??IndexTranslator.BackendName;
        if(!Supported().Contains(backend)||!FitsMemory(backend,Memory()))throw new IOException("Not enough available RAM/commit for this Index backend.");
        await index.LoadAsync(IndexPackage.InstalledPath,token,backend);
        double speed=await index.BenchmarkAsync(token);token.ThrowIfCancellationRequested();
        var file=new FileInfo(IndexPackage.InstalledPath);var memory=Memory();
        var receipt=new Receipt(IndexPackage.Sha256,RuntimeInformation.ProcessArchitecture.ToString(),backend,Environment.ProcessorCount,memory.Total,file.LastWriteTimeUtc.Ticks,speed);
        Directory.CreateDirectory(VoxPackage.StorageRoot);string path=ReceiptPath(backend);string partial=path+"."+Guid.NewGuid().ToString("N")+".part";
        try{File.WriteAllText(partial,JsonSerializer.Serialize(receipt));File.Move(partial,path,true);}
        finally{if(File.Exists(partial))File.Delete(partial);}
        return speed;
    }
}
