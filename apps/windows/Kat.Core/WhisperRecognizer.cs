using System.Runtime.InteropServices;
using System.Text;

namespace Kat.Core;

public sealed class WhisperRecognizer : IDisposable
{
    private const string Dll = "KatWhisperRuntime";
    private readonly SemaphoreSlim operation = new(1,1);
    private nint context;
    private bool disposed;
    public bool IsLoaded=>context!=0;
    public bool RepairDateTime{get;set;}

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    [return: MarshalAs(UnmanagedType.I1)]
    private delegate bool Abort(nint user);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]
    private static extern nint kat_whisper_version();
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]
    private static extern nint kat_whisper_open([MarshalAs(UnmanagedType.LPWStr)] string path);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]
    private static extern void kat_whisper_close(nint ctx);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]
    private static extern void kat_whisper_release(nint buffer);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]
    private static extern int kat_whisper_run(nint context, [In] float[] pcm, int count,
        [MarshalAs(UnmanagedType.LPUTF8Str)] string language, int threads, Abort callback, nint user, out nint result);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]
    private static extern int kat_whisper_run_spelled(nint context, [In] float[] pcm, int count,
        [MarshalAs(UnmanagedType.LPUTF8Str)] string language, int threads, Abort callback, nint user, out nint result);

    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]
    private static extern int kat_whisper_run_auto(nint context, [In] float[] pcm, int count,
        int threads, Abort callback, nint user, out nint result, out nint detected);

    // The multilingual recognizer can serve an Index-only translation pair.
    public static bool Supports(string language) => language=="uk"||VoxPackage.Supports(language);

    public async Task<string?> RecognizeAsync(string model,float[] samples,string language,CancellationToken token)
        =>(await RecognizeCore(model,samples,language,token))?.Text;

    internal Task<DetectedSpeech?> RecognizeAutoAsync(string model,float[] samples,CancellationToken token)
        =>RecognizeCore(model,samples,null,token);

    private async Task<DetectedSpeech?> RecognizeCore(string model,float[] samples,string? language,CancellationToken token)
    {
        if ((language!=null&&!Supports(language)) || samples.Length == 0 || samples.Length > WaveInput.MaximumSamples)
            throw new ArgumentException("Unsupported speech language or WAV duration.");
        bool repairDateTime=RepairDateTime;
        await operation.WaitAsync(token).ConfigureAwait(false);
        try {
            ObjectDisposedException.ThrowIf(disposed, this);
            if (samples.AsSpan().IndexOfAnyExcept(0f)<0) { token.ThrowIfCancellationRequested(); return null; }
            await EnsureAsync(model,token).ConfigureAwait(false);
            token.ThrowIfCancellationRequested();
            return await Task.Run(() => {
                Abort abort = _ => token.IsCancellationRequested;
                DetectedSpeech? Decode(string? requested,bool spelled)
                {
                    nint result=0,detected=0;
                    try{
                        int threads=Math.Clamp(Environment.ProcessorCount/2,1,8);
                        int status=requested==null
                            ?kat_whisper_run_auto(context,samples,samples.Length,threads,abort,0,out result,out detected)
                            :spelled?kat_whisper_run_spelled(context,samples,samples.Length,requested,threads,abort,0,out result)
                            :kat_whisper_run(context,samples,samples.Length,requested,threads,abort,0,out result);
                        GC.KeepAlive(abort);token.ThrowIfCancellationRequested();
                        if(status==3)return null;
                        if(status!=0||result==0){if(spelled)return null;throw new InvalidOperationException("Local speech recognition failed.");}
                        string? code=requested??Marshal.PtrToStringUTF8(detected);
                        if(code==null||!Supports(code))throw new SpeechLanguageUncertainException();
                        int length=0;while(length<=400000&&Marshal.ReadByte(result,length)!=0)++length;
                        if(length>400000)throw new InvalidDataException("Speech output exceeds limit.");
                        byte[] bytes=new byte[length];Marshal.Copy(result,bytes,0,length);
                        string text=new UTF8Encoding(false,true).GetString(bytes).Trim();
                        return string.IsNullOrWhiteSpace(text)?null:new(text,code);
                    }finally{if(result!=0)kat_whisper_release(result);}
                }
                var transcript=Decode(language,false);
                if(repairDateTime&&transcript!=null)
                {
                    var code=transcript.Language;
                    string text=WhisperDateTimeRepair.Apply(transcript.Text,code,samples.Length,repairDateTime,
                        ()=>Decode(code,true)?.Text,token);
                    if(text!=transcript.Text)transcript=transcript with{Text=text};
                }
                token.ThrowIfCancellationRequested();
                return transcript;
            }, token).ConfigureAwait(false);
        } finally { operation.Release(); }
    }

    private async Task EnsureAsync(string model,CancellationToken token)
    {
        if(context!=0)return;
        // The native open cannot be interrupted. A cancelled load owns its
        // new handle until it has been released, never a previously warm one.
        await Task.Run(async () => {
            await WhisperPackage.VerifyAsync(model,token).ConfigureAwait(false);
            token.ThrowIfCancellationRequested();
            if(Marshal.PtrToStringUTF8(kat_whisper_version())!="1.9.6")
                throw new InvalidOperationException("Unexpected Whisper runtime.");
            var loaded=kat_whisper_open(model);
            try{
                token.ThrowIfCancellationRequested();
                if(loaded==0)throw new InvalidOperationException("Speech model could not be loaded.");
                context=loaded;
                loaded=0;
            }finally{if(loaded!=0)kat_whisper_close(loaded);}
        },token).ConfigureAwait(false);
    }
    internal async Task PreloadAsync(string model,CancellationToken token)
    {
        await operation.WaitAsync(token).ConfigureAwait(false);
        try{ObjectDisposedException.ThrowIf(disposed,this);await EnsureAsync(model,token).ConfigureAwait(false);token.ThrowIfCancellationRequested();}
        finally{operation.Release();}
    }

    public async Task UnloadAsync()
    {
        await operation.WaitAsync().ConfigureAwait(false);try{nint old=context;context=0;if(old!=0)await Task.Run(()=>kat_whisper_close(old)).ConfigureAwait(false);}
        finally{operation.Release();}
    }

    public void Dispose()
    {
        operation.Wait();
        try { if (disposed) return; disposed = true; if (context != 0) kat_whisper_close(context); context = 0; }
        finally { operation.Release(); }
    }
}
