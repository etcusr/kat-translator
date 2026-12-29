using System.Runtime.InteropServices;
using System.Text;

namespace Kat.Core;

public sealed class IndexInitializationException(string message):IOException(message);

public sealed class IndexTranslator:IDisposable
{
    private const string Dll="KatIndexRuntime";
    private const string OptimizedDll="KatIndexRuntimeDot";
    [DllImport("kernel32.dll")]
    [return:MarshalAs(UnmanagedType.Bool)]private static extern bool IsProcessorFeaturePresent(uint feature);
    internal static bool SupportsArmDot=>RuntimeInformation.ProcessArchitecture==Architecture.Arm64&&
        IsProcessorFeaturePresent(30)&&IsProcessorFeaturePresent(31)&&IsProcessorFeaturePresent(34)&&
        IsProcessorFeaturePresent(43)&&IsProcessorFeaturePresent(67);
    internal static bool DotEligible(bool features,ulong total)=>features&&total>=IndexCapability.OptimizedTotalMemory;
    public const string PortableBackend="portable CPU",OptimizedBackend="ARM64 dotprod+FP16";
    public static bool OptimizedAvailable=>DotEligible(SupportsArmDot,IndexCapability.TotalUsableMemory)&&File.Exists(Path.Combine(AppContext.BaseDirectory,OptimizedDll+".dll"));
    public static string BackendName=>OptimizedAvailable?OptimizedBackend:PortableBackend;
    private bool optimized;
    public string? ActiveBackend=>context==0?null:optimized?OptimizedBackend:PortableBackend;
    static IndexTranslator()
    {
        NativeLibrary.SetDllImportResolver(typeof(IndexTranslator).Assembly,(name,assembly,path)=>{
            if(name!=Dll&&name!=OptimizedDll)return 0;
            // Windows APIs must confirm all required ISA features before loading
            // an optimized library. Otherwise use the exact portable DLL.
            if(name==OptimizedDll&&!OptimizedAvailable)throw new DllNotFoundException("Optimized Index is not supported on this device.");
            return NativeLibrary.Load(Path.Combine(AppContext.BaseDirectory,name+".dll"));
        });
    }
    private const string Suffix="<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n";
    private static readonly UTF8Encoding StrictUtf8=new(false,true);
    private readonly SemaphoreSlim operation=new(1,1);
    private nint context;
    private bool disposed;
    private int threads;
    public bool IsLoaded=>context!=0;
    public static bool RuntimeAvailable=>File.Exists(Path.Combine(AppContext.BaseDirectory,Dll+".dll"));
    public static string Prefix(string target)=>"<|im_start|>user\n请将以下文本翻译为"+IndexLanguages.PromptName(target)+"，直接输出翻译结果，不要进行任何解释。\n\n";
    private static class Portable
    {
        [DllImport(Dll,CallingConvention=CallingConvention.Cdecl,ExactSpelling=true)]
        internal static extern nint ot_mt_load_config([MarshalAs(UnmanagedType.LPUTF8Str)]string path,int threads,int gpu,int flash);
        [DllImport(Dll,CallingConvention=CallingConvention.Cdecl,ExactSpelling=true)]internal static extern void ot_mt_free(nint context);
        [DllImport(Dll,CallingConvention=CallingConvention.Cdecl,ExactSpelling=true)]internal static extern nint ot_mt_flag_create();
        [DllImport(Dll,CallingConvention=CallingConvention.Cdecl,ExactSpelling=true)]internal static extern void ot_mt_flag_free(nint flag);
        [DllImport(Dll,CallingConvention=CallingConvention.Cdecl,ExactSpelling=true)]internal static extern void ot_mt_flag_cancel(nint flag);
        [DllImport(Dll,CallingConvention=CallingConvention.Cdecl,ExactSpelling=true)]internal static extern int ot_mt_count(nint ctx,
            [MarshalAs(UnmanagedType.LPUTF8Str)]string prefix,[MarshalAs(UnmanagedType.LPUTF8Str)]string text,[MarshalAs(UnmanagedType.LPUTF8Str)]string suffix);
        [DllImport(Dll,CallingConvention=CallingConvention.Cdecl,ExactSpelling=true)]internal static extern int ot_mt_partial(nint ctx,[Out]byte[] output,nuint capacity);
        [DllImport(Dll,CallingConvention=CallingConvention.Cdecl,ExactSpelling=true)]internal static extern int ot_mt_run(nint ctx,
            [MarshalAs(UnmanagedType.LPUTF8Str)]string prefix,[MarshalAs(UnmanagedType.LPUTF8Str)]string text,[MarshalAs(UnmanagedType.LPUTF8Str)]string suffix,
            nint flag,[Out] byte[] output,nuint capacity,out double first);
    }
    private static class Fast
    {
        [DllImport(OptimizedDll,CallingConvention=CallingConvention.Cdecl,ExactSpelling=true)]
        internal static extern nint ot_mt_load_config([MarshalAs(UnmanagedType.LPUTF8Str)]string path,int threads,int gpu,int flash);
        [DllImport(OptimizedDll,CallingConvention=CallingConvention.Cdecl,ExactSpelling=true)]internal static extern void ot_mt_free(nint context);
        [DllImport(OptimizedDll,CallingConvention=CallingConvention.Cdecl,ExactSpelling=true)]internal static extern nint ot_mt_flag_create();
        [DllImport(OptimizedDll,CallingConvention=CallingConvention.Cdecl,ExactSpelling=true)]internal static extern void ot_mt_flag_free(nint flag);
        [DllImport(OptimizedDll,CallingConvention=CallingConvention.Cdecl,ExactSpelling=true)]internal static extern void ot_mt_flag_cancel(nint flag);
        [DllImport(OptimizedDll,CallingConvention=CallingConvention.Cdecl,ExactSpelling=true)]internal static extern int ot_mt_count(nint ctx,
            [MarshalAs(UnmanagedType.LPUTF8Str)]string prefix,[MarshalAs(UnmanagedType.LPUTF8Str)]string text,[MarshalAs(UnmanagedType.LPUTF8Str)]string suffix);
        [DllImport(OptimizedDll,CallingConvention=CallingConvention.Cdecl,ExactSpelling=true)]internal static extern int ot_mt_partial(nint ctx,[Out]byte[] output,nuint capacity);
        [DllImport(OptimizedDll,CallingConvention=CallingConvention.Cdecl,ExactSpelling=true)]internal static extern int ot_mt_run(nint ctx,
            [MarshalAs(UnmanagedType.LPUTF8Str)]string prefix,[MarshalAs(UnmanagedType.LPUTF8Str)]string text,[MarshalAs(UnmanagedType.LPUTF8Str)]string suffix,
            nint flag,[Out] byte[] output,nuint capacity,out double first);
    }
    private nint ot_mt_load_config(string path,int threads,int gpu,int flash)=>optimized?Fast.ot_mt_load_config(path,threads,gpu,flash):Portable.ot_mt_load_config(path,threads,gpu,flash);
    private void ot_mt_free(nint value){if(optimized)Fast.ot_mt_free(value);else Portable.ot_mt_free(value);}
    private nint ot_mt_flag_create()=>optimized?Fast.ot_mt_flag_create():Portable.ot_mt_flag_create();
    private void ot_mt_flag_free(nint flag){if(optimized)Fast.ot_mt_flag_free(flag);else Portable.ot_mt_flag_free(flag);}
    private void ot_mt_flag_cancel(nint flag){if(optimized)Fast.ot_mt_flag_cancel(flag);else Portable.ot_mt_flag_cancel(flag);}
    private int ot_mt_count(nint ctx,string prefix,string text,string suffix)=>optimized?Fast.ot_mt_count(ctx,prefix,text,suffix):Portable.ot_mt_count(ctx,prefix,text,suffix);
    private int ot_mt_partial(nint ctx,byte[] buffer,nuint capacity)=>optimized?Fast.ot_mt_partial(ctx,buffer,capacity):Portable.ot_mt_partial(ctx,buffer,capacity);
    private int ot_mt_run(nint ctx,string prefix,string text,string suffix,nint flag,byte[] buffer,nuint capacity,out double first)=>
        optimized?Fast.ot_mt_run(ctx,prefix,text,suffix,flag,buffer,capacity,out first):Portable.ot_mt_run(ctx,prefix,text,suffix,flag,buffer,capacity,out first);
    public async Task LoadAsync(string path,CancellationToken token,string? requestedBackend=null)
    {
        await operation.WaitAsync(token);
        try
        {
            ObjectDisposedException.ThrowIf(disposed,this);
            string selected=requestedBackend??BackendName;
            if(selected!=PortableBackend&&selected!=OptimizedBackend)throw new ArgumentException("Unknown Index backend.");
            if(context!=0)
            {
                if(ActiveBackend!=selected)throw new InvalidOperationException("Unload Index before changing CPU backend.");
                return;
            }
            if(selected==OptimizedBackend&&!OptimizedAvailable)throw new InvalidOperationException("Optimized Index unavailable.");
            optimized=selected==OptimizedBackend;
            if(!RuntimeAvailable)throw new InvalidOperationException("Index runtime unavailable.");
            await IndexPackage.VerifyAsync(path,token);
            threads=Math.Clamp(Environment.ProcessorCount-1,1,8);
            context=await Task.Run(()=>ot_mt_load_config(path,threads,0,0),token);
            if(context==0)throw new IndexInitializationException("Index local model could not be loaded.");
            if(token.IsCancellationRequested)
            {
                nint old=context;context=0;await Task.Run(()=>ot_mt_free(old));
                token.ThrowIfCancellationRequested();
            }
        }finally{operation.Release();}
    }
    public async Task UnloadAsync()
    {
        await operation.WaitAsync();
        try{if(context!=0){nint old=context;context=0;await Task.Run(()=>ot_mt_free(old));}}
        finally{operation.Release();}
    }
    internal static bool Fits(int prompt,int source)=>prompt is >=1 and <=1536&&source>=0&&source<=prompt&&prompt+(source*3L+1)/2+64<=2048;
    public async Task<string> TranslateAsync(string input,string from,string to,Action<string> draft,CancellationToken token)
    {
        if(!IndexLanguages.Supports(from)||!IndexLanguages.Supports(to)||input.Contains('\0')||string.IsNullOrWhiteSpace(input)||input.Length>100_000)
            throw new ArgumentException("Unsupported Index language or text.");
        _=StrictUtf8.GetByteCount(input);
        await operation.WaitAsync(token);
        try
        {
            ObjectDisposedException.ThrowIf(disposed,this);if(context==0)throw new InvalidOperationException("Index not loaded.");
            if(from==to)return input;
            // Keep native tokenization and recursive splitting off the WPF dispatcher.
            return await Task.Run(()=>Translate(input,to,draft,token),token);
        }finally{operation.Release();}
    }
    // Pieces run sequentially. Native output is NUL-terminated on success,
    // partial output always has an explicit length. Keep both buffers local
    // to the request so a long document allocates them only once.
    private sealed class DecodeBuffers
    {
        internal readonly byte[] Output=new byte[65536],Partial=new byte[65536];
    }
    private async Task<string> Translate(string input,string to,Action<string> draft,CancellationToken token)
    {
        var done=new StringBuilder();string prefix=Prefix(to);
        DecodeBuffers? buffers=null;
        // TranslationRuntime::prompt tokenizes these three fields separately.
        // Count the fixed wrapper once and the source only once per preflight.
        int wrapper=0;
        var pieces=VoxTranslator.Paragraphs(input);
        var repeats=RepeatedParagraphs.Plan(pieces);
        foreach(string piece in pieces){
            token.ThrowIfCancellationRequested();
            if(repeats?.Append(piece,done)==true)continue;
            int start=done.Length;
            await Piece(piece);
            repeats?.Remember(piece,done,start);
        }
        token.ThrowIfCancellationRequested();
        string result=done.ToString();
        // Short completions can finish between two polls. Also restore the
        // last separator, which was deliberately kept out of the model.
        draft(result);
        token.ThrowIfCancellationRequested();
        return result;

        async Task Piece(string text)
        {
            token.ThrowIfCancellationRequested();
            // A retry can isolate literal data from a longer paragraph.
            if(VoxTranslator.Verbatim(text)){done.Append(text);return;}
            if(wrapper==0)
            {
                wrapper=ot_mt_count(context,prefix,"",Suffix);
                if(wrapper<=0)throw new InvalidOperationException("Index tokenization failed.");
            }
            int source=ot_mt_count(context,"",text,"");
            if(source<0)throw new InvalidOperationException("Index tokenization failed.");
            if(Fits(wrapper+source,source))
            {
                string before=done.ToString();
                var value=await Generate(text,prefix,partial=>draft(before+partial),token,buffers??=new DecodeBuffers());
                if(value.code==0){done.Append(value.text);return;}
                if(value.code!=1)throw new InvalidOperationException("Index decoding failed.");
            }
            // Never reconstruct missing data, truncate output, or retry on a different engine.
            var parts=VoxTranslator.Split(text)??throw new InvalidDataException("This Index segment exceeds model limits. Split into smaller phrases.");
            await Piece(parts.left);
            done.Append(VoxTranslator.OutputSeparator(parts.separator,to));
            await Piece(parts.right);
        }
    }
    private async Task<(int code,string text,int tokens,double elapsed)> Generate(string text,string prefix,Action<string> draft,CancellationToken token,DecodeBuffers buffers,bool benchmark=false)
    {
        nint flag=ot_mt_flag_create();if(flag==0)throw new InvalidOperationException("Index could not allocate cancellation flag.");
        try
        {
            using var cancel=token.Register(()=>ot_mt_flag_cancel(flag));
            byte[] output=buffers.Output,partial=buffers.Partial;
            string? SafePartial()
            {
                int count=ot_mt_partial(context,partial,(nuint)partial.Length);
                if(count<=0||count>=partial.Length)return null;
                for(int trim=0;trim<4&&count-trim>0;trim++)
                    try{return StrictUtf8.GetString(partial,0,count-trim);}catch(DecoderFallbackException){}
                return null;
            }
            string? previous=SafePartial();bool fresh=previous==null;
            var timer=System.Diagnostics.Stopwatch.StartNew();
            var task=Task.Run(()=>ot_mt_run(context,prefix,text,Suffix,flag,output,(nuint)output.Length,out _),CancellationToken.None);
            // Do not publish a previous native partial before this call resets
            // the context; if the same exact prefix repeats, skip it until new data.
            string? last=null;await Task.WhenAny(task,Task.Delay(100,CancellationToken.None));
            while(!task.IsCompleted)
            {
                if(!token.IsCancellationRequested)
                {
                    string? next=SafePartial();
                    if(next==null||next!=previous)fresh=true;
                    if(fresh&&next!=null&&next!=last){last=next;try{draft(next);}catch{/* Presentation must never abort native flag lifetime. */}}
                }
                await Task.WhenAny(task,Task.Delay(100,CancellationToken.None));
            }
            int code=await task;token.ThrowIfCancellationRequested();
            if(code==2)throw new OperationCanceledException(token);
            if(code!=0)return(code,"",0,timer.Elapsed.TotalSeconds);
            int length=Array.IndexOf(output,(byte)0);if(length<=0)throw new InvalidDataException("Index returned no complete text.");
            string translated=StrictUtf8.GetString(output,0,length).Trim();
            if(string.IsNullOrEmpty(translated))throw new InvalidDataException("Index returned empty translation.");
            int tokens=benchmark?ot_mt_count(context,"",translated,""):0;
            return(0,translated,tokens,timer.Elapsed.TotalSeconds);
        }finally{ot_mt_flag_free(flag);}
    }
    public async Task<double> BenchmarkAsync(CancellationToken token)
    {
        await operation.WaitAsync(token);
        try
        {
            if(context==0)throw new InvalidOperationException("Index not loaded.");
            const string probe="The library opens at nine every morning. Visitors may read books in a quiet room. A guided tour starts at eleven. Please bring the reservation number AB-407 and do not change the date. Tickets cost 12.50 euros.";
            var buffers=new DecodeBuffers();
            var first=await Generate("Good morning.",Prefix("ru"),_=>{},token,buffers);
            if(first.code!=0)throw new InvalidOperationException("Index warmup failed.");
            var result=await Generate(probe,Prefix("ru"),_=>{},token,buffers,benchmark:true);
            if(result.code!=0||result.tokens<=0||result.elapsed<=0||!result.text.Any(c=>c is >= '\u0400' and <= '\u04ff'))
                throw new InvalidOperationException("Index benchmark failed.");
            return result.tokens/result.elapsed;
        }finally{operation.Release();}
    }
    public void Dispose()
    {
        operation.Wait();try{if(!disposed){disposed=true;if(context!=0){ot_mt_free(context);context=0;}}}
        finally{operation.Release();}
    }
}
