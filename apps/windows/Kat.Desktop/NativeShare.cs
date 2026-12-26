using System.IO;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media.Imaging;

namespace Kat.Desktop;
internal static class NativeShare
{
    [DllImport("KatShareRuntime.dll",CallingConvention=CallingConvention.Cdecl)]
    [DefaultDllImportSearchPaths(DllImportSearchPath.ApplicationDirectory|DllImportSearchPath.System32)]
    private static extern uint KatShareVersion();
    [DllImport("KatShareRuntime.dll",CallingConvention=CallingConvention.Cdecl,CharSet=CharSet.Unicode)]
    [DefaultDllImportSearchPaths(DllImportSearchPath.ApplicationDirectory|DllImportSearchPath.System32)]
    private static extern int KatShareText(nint window,[MarshalAs(UnmanagedType.LPWStr)]string text,uint units);
    [DllImport("KatShareRuntime.dll",CallingConvention=CallingConvention.Cdecl)]
    [DefaultDllImportSearchPaths(DllImportSearchPath.ApplicationDirectory|DllImportSearchPath.System32)]
    private static extern int KatShareBitmap(nint window,[In]byte[] png,uint bytes);
    [DllImport("KatShareRuntime.dll",CallingConvention=CallingConvention.Cdecl)]
    [DefaultDllImportSearchPaths(DllImportSearchPath.ApplicationDirectory|DllImportSearchPath.System32)]
    private static extern int KatShareAudioPrepare([In]byte[] wav,uint bytes,int translated,out nint prepared);
    [DllImport("KatShareRuntime.dll",CallingConvention=CallingConvention.Cdecl)]
    [DefaultDllImportSearchPaths(DllImportSearchPath.ApplicationDirectory|DllImportSearchPath.System32)]
    private static extern int KatShareAudio(nint window,nint prepared);
    [DllImport("KatShareRuntime.dll",CallingConvention=CallingConvention.Cdecl)]
    [DefaultDllImportSearchPaths(DllImportSearchPath.ApplicationDirectory|DllImportSearchPath.System32)]
    private static extern void KatShareAudioRelease(nint prepared);
    [DllImport("KatShareRuntime.dll",CallingConvention=CallingConvention.Cdecl)]
    [DefaultDllImportSearchPaths(DllImportSearchPath.ApplicationDirectory|DllImportSearchPath.System32)]
    private static extern void KatShareClear(nint window);
    private static readonly Lazy<uint> Version=new(()=>{try{return KatShareVersion();}catch(DllNotFoundException){return 0;}catch(EntryPointNotFoundException){return 0;}catch(BadImageFormatException){return 0;}});
    internal static bool Available=>Version.Value is 1 or 2 or 3;
    internal static bool BitmapAvailable=>Version.Value is 2 or 3;
    // Local WinRT storage roundtrip is not the same as actual OS chooser
    // activation. Keep the unaccepted path off in every ordinary package.
#if KAT_AUDIO_SHARE_CANDIDATE
    internal static bool AudioAvailable=>Version.Value==3;
#else
    internal static bool AudioAvailable=>false;
#endif
    internal static bool Show(Window owner,string text)=>
        Available&&!string.IsNullOrWhiteSpace(text)&&text.Length<=200000&&!text.Contains('\0')&&ShowCore(owner,hwnd=>KatShareText(hwnd,text,(uint)text.Length));
    internal static bool ShowBitmap(Window owner,BitmapSource bitmap)
    {
        if(!BitmapAvailable||!owner.Dispatcher.CheckAccess()||bitmap.PixelWidth<1||bitmap.PixelHeight<1||(long)bitmap.PixelWidth*bitmap.PixelHeight>12000000)return false;
        try
        {
            using var stream=new MemoryStream();
            var encoder=new PngBitmapEncoder();encoder.Frames.Add(BitmapFrame.Create(bitmap));encoder.Save(stream);
            if(stream.Length is <=0 or >32L*1024*1024)return false;
            var bytes=stream.ToArray();
            return ShowCore(owner,hwnd=>KatShareBitmap(hwnd,bytes,(uint)bytes.Length));
        }
        catch(ExternalException){return false;}catch(IOException){return false;}catch(ArgumentException){return false;}
    }
    internal static string AudioErrorCode{get;private set;}="";
    internal static async Task<bool> ShowAudio(Window owner,byte[] wav,bool translated,Func<bool> stillCurrent)
    {
        AudioErrorCode="";
        if(!AudioAvailable||!owner.Dispatcher.CheckAccess()||!owner.IsVisible||!stillCurrent())return false;
        nint prepared=0;
        try{
            if(translated)HistoryMedia.ValidateSpeech(wav);else HistoryAudioPlayback.Validate(wav);
            var outcome=await Task.Run(()=>{
                int result=KatShareAudioPrepare(wav,(uint)wav.Length,translated?1:0,out var handle);
                return (result,handle);
            });
            prepared=outcome.handle;
            if(outcome.result<0){AudioErrorCode="0x"+unchecked((uint)outcome.result).ToString("X8");return false;}
            if(prepared==0||!owner.IsVisible||!stillCurrent())return false;
            return ShowCore(owner,hwnd=>{
                int result=KatShareAudio(hwnd,prepared);
                if(result<0)AudioErrorCode="0x"+unchecked((uint)result).ToString("X8");
                return result;
            });
        }
        catch(ExternalException e){AudioErrorCode="0x"+unchecked((uint)e.ErrorCode).ToString("X8");return false;}catch(IOException){return false;}catch(ArgumentException){return false;}
        catch(EntryPointNotFoundException){return false;}catch(DllNotFoundException){return false;}catch(BadImageFormatException){return false;}
        finally{if(prepared!=0)KatShareAudioRelease(prepared);}
    }
    private static bool ShowCore(Window owner,Func<nint,int> open)
    {
        if(!owner.Dispatcher.CheckAccess())return false;
        nint hwnd=new WindowInteropHelper(owner).Handle;if(hwnd==0)return false;
        // The snapshot is supplied only by the explicit button. Revoke
        // pending callback even if the user dismisses without a data request.
        if(!owners.TryGetValue(owner,out var timer))
        {
            timer=new System.Windows.Threading.DispatcherTimer{Interval=TimeSpan.FromSeconds(30)};
            owners[owner]=timer;
            timer.Tick+=(_,_)=>{timer.Stop();KatShareClear(hwnd);};
            owner.Closed+=(_,_)=>{try{timer.Stop();KatShareClear(hwnd);}finally{owners.Remove(owner);}};
        }
        try{timer.Stop();bool opened=open(hwnd)>=0;if(opened)timer.Start();return opened;}
        catch(ExternalException){return false;}catch(EntryPointNotFoundException){return false;}
    }
    private static readonly Dictionary<Window,System.Windows.Threading.DispatcherTimer> owners=[];
}
