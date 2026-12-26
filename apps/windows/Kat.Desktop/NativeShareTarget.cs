#if KAT_ISOLATED_PACKAGE_FIXTURE
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Cryptography;

namespace Kat.Desktop;

// Isolated packaged activation candidate only. No ordinary/unpackaged app
// registers a shell target or accepts a new ambient request.
internal sealed class NativeShareTarget : IDisposable
{
    [DllImport("KatShareRuntime.dll",CallingConvention=CallingConvention.Cdecl)]
    [DefaultDllImportSearchPaths(DllImportSearchPath.ApplicationDirectory|DllImportSearchPath.System32)]
    private static extern int KatShareTargetBegin(out nint operation);
    [DllImport("KatShareRuntime.dll",CallingConvention=CallingConvention.Cdecl)]
    [DefaultDllImportSearchPaths(DllImportSearchPath.ApplicationDirectory|DllImportSearchPath.System32)]
    private static extern int KatShareTargetRead(nint operation,nint text,uint capacity,out uint units);
    [DllImport("KatShareRuntime.dll",CallingConvention=CallingConvention.Cdecl)]
    [DefaultDllImportSearchPaths(DllImportSearchPath.ApplicationDirectory|DllImportSearchPath.System32)]
    private static extern int KatShareTargetFinish(nint operation,int accepted);
    private nint operation;
    private NativeShareTarget(nint handle)=>operation=handle;
    internal static NativeShareTarget? Open()
    {
        int result=KatShareTargetBegin(out nint handle);
        if(result==1)return null;
        if(result<0||handle==0)throw new IOException("Share activation unavailable.");
        return new(handle);
    }
    internal async Task<InboundRequest> ReadAsync()
    {
        var handle=operation;if(handle==0)throw new InvalidOperationException("Share closed.");
        return await Task.Run(()=>{
            // The native projection bounds UTF-16 data before copying into
            // this fixed-size local buffer. Existing strict inbound UTF-8
            // validation rejects whitespace, malformed Unicode and NUL too.
            byte[] zero=new byte[InboundText.MaximumChars*2];
            nint buffer=Marshal.AllocHGlobal(zero.Length);
            try{
                int result=KatShareTargetRead(handle,buffer,InboundText.MaximumChars,out uint units);
                if(result<0||units is 0 or >InboundText.MaximumChars)throw new InvalidDataException("Share text unavailable.");
                string text=Marshal.PtrToStringUni(buffer,checked((int)units))??throw new InvalidDataException("Invalid share text.");
                var bytes=InboundText.Encode(text);try{return new InboundRequest(InboundKind.QuickText,text);}
                finally{CryptographicOperations.ZeroMemory(bytes);}
            }
            finally{Marshal.Copy(zero,0,buffer,zero.Length);Marshal.FreeHGlobal(buffer);}
        });
    }
    internal void Complete(bool accepted)
    {
        var handle=Interlocked.Exchange(ref operation,0);if(handle!=0)_=KatShareTargetFinish(handle,accepted?1:0);
    }
    public void Dispose()=>Complete(false);
}
#endif
