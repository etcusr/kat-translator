using Kat.Core;
using System.Text.RegularExpressions;

internal static class IndexAcceptance
{
    private static void TranslationBoundaries()
    {
        static (string left,string separator,string right) Split(string input)
        {
            var split=VoxTranslator.Split(input)??throw new Exception("Missing translation boundary");
            if(split.left+split.separator+split.right!=input||string.IsNullOrWhiteSpace(split.left)||string.IsNullOrWhiteSpace(split.right))
                throw new Exception("Lossy translation boundary");
            return split;
        }
        foreach(string space in new[]{" ","\u00a0","\u2009","\u202f"})
        {
            var split=Split($"Pay 12{space}345 USD");
            if(split.left.EndsWith("12")||VoxTranslator.Split($"12{space}345{space}678,90")!=null)
                throw new Exception("Split a grouped number");
        }
        Split(string.Join(" ",Enumerable.Range(1900,200)));
        Split(string.Join(" ",Enumerable.Repeat("1 2 3 4 5",200)));
        Split("123\t456");
        if(Split("She said “Wait.” Then we walked back home.").left!="She said “Wait.”"||
           Split("First line\r\nSecond line follows.").separator!="\r\n"||
           Split("पहला वाक्य।दूसरा वाक्य।").left!="पहला वाक्य।"||
           Split("「一つ目です。」次の文章です。").left!="「一つ目です。」"||
           VoxTranslator.Split("😁12.50😀")!=null)
            throw new Exception("Natural sentence boundary mismatch");
        var cjk=Split("第一句。第二句。");
        if(cjk.separator!=""||VoxTranslator.OutputSeparator(cjk.separator,"ru")!=" "||
           VoxTranslator.OutputSeparator(cjk.separator,"en")!=" "||VoxTranslator.OutputSeparator(cjk.separator,"zh")!=""||
           VoxTranslator.OutputSeparator(cjk.separator,"ja")!=""||VoxTranslator.OutputSeparator("\r\n","zh")!="\r\n"||
           VoxTranslator.OutputSeparator(Split("第一句。  第二句。").separator,"en")!="  ")
            throw new Exception("Translated sentence join mismatch");
        foreach(string gap in new[]{"\r\n\r\n","\r\r","\n\t\n\n","\n\u00a0\n","\u2029","\u2028\u2028"})
            if(!VoxTranslator.Paragraphs("one"+gap+"two").SequenceEqual(new[]{"one",gap,"two"}))
                throw new Exception("Lost structural paragraph separator");
        if(!VoxTranslator.Paragraphs("one\r\ntwo").SequenceEqual(new[]{"one\r\ntwo"}))
            throw new Exception("A single CRLF must not split a paragraph");
        if(!IndexTranslator.Fits(814,780)||IndexTranslator.Fits(815,781)||IndexTranslator.Fits(42,43))
            throw new Exception("Index token budget mismatch");
        Console.WriteLine("PASS: shared Vox/Index paragraph, number, multilingual split, target spacing and token budget checks.");
    }
    internal static async Task RouteTest()
    {
        TranslationBoundaries();
        const ulong GiB=1073741824;
        string fast=IndexTranslator.OptimizedBackend,portable=IndexTranslator.PortableBackend;
        string[] both={fast,portable};
        var calls=new List<string>();
        var memory=new IndexCapability.MemorySample(16*GiB,8*GiB,14*GiB);
        Task Load(string backend,CancellationToken cancel){cancel.ThrowIfCancellationRequested();calls.Add(backend);return Task.CompletedTask;}
        async Task<string> Route(string[] selection)=>await IndexCapability.RouteAsync(selection,()=>memory,Load,CancellationToken.None);
        if(await Route(both)!=portable||!calls.SequenceEqual(new[]{portable}))throw new Exception("Low physical RAM failed portable route");
        calls.Clear();memory=new(16*GiB,12*GiB,8*GiB);
        if(await Route(both)!=portable||!calls.SequenceEqual(new[]{portable}))throw new Exception("Low commit failed portable route");
        calls.Clear();memory=new(16*GiB,6*GiB,12*GiB);
        try{await Route(both);throw new Exception("Unexpected load despite low RAM");}catch(IndexInitializationException){}
        if(calls.Count!=0)throw new Exception("No safe backend should have been initialized");
        calls.Clear();memory=new(16*GiB,12*GiB,14*GiB);
        Task FastFailure(string backend,CancellationToken cancel){calls.Add(backend);if(backend==fast)throw new IndexInitializationException("Synthetic init failure");return Task.CompletedTask;}
        if(await IndexCapability.RouteAsync(both,()=>memory,FastFailure,CancellationToken.None)!=portable||!calls.SequenceEqual(both))throw new Exception("Fast init failure did not use independently ready portable");
        calls.Clear();
        try{await IndexCapability.RouteAsync(new[]{fast},()=>memory,FastFailure,CancellationToken.None);throw new Exception("Unqualified portable accepted");}catch(IndexInitializationException){}
        if(!calls.SequenceEqual(new[]{fast}))throw new Exception("Unexpected unqualified portable initialization");
        calls.Clear();
        using var cts=new CancellationTokenSource();
        Task Cancel(string b,CancellationToken c){calls.Add(b);cts.Cancel();c.ThrowIfCancellationRequested();return Task.CompletedTask;}
        try{await IndexCapability.RouteAsync(both,()=>memory,Cancel,cts.Token);throw new Exception("Cancellation not propagated");}catch(OperationCanceledException){}
        if(!calls.SequenceEqual(new[]{fast}))throw new Exception("Cancelled route tried next backend");
        calls.Clear();
        try{await IndexCapability.RouteAsync(both,()=>memory,(b,t)=>{calls.Add(b);throw new InvalidDataException("Synthetic integrity failure");},CancellationToken.None);throw new Exception("Integrity failure ignored");}
        catch(InvalidDataException){}
        if(!calls.SequenceEqual(new[]{fast}))throw new Exception("Integrity failure attempted next backend");
        calls.Clear();if(await Route(both)!=fast||!calls.SequenceEqual(new[]{fast}))throw new Exception("Next request recovery");
        Console.WriteLine("PASS: actual shared route with injected low RAM/commit, fast init failure, unqualified portable rejection, integrity no retry, cancellation, recovery. No real memory pressure.");
    }
    internal static async Task PortableProbe()
    {
        using var engine=new IndexTranslator();
        using var process=System.Diagnostics.Process.GetCurrentProcess();
        double speed=await IndexCapability.ProbeAsync(engine,CancellationToken.None,IndexTranslator.PortableBackend);
        if(engine.ActiveBackend!=IndexTranslator.PortableBackend)throw new Exception("Probe loaded wrong backend");
        string first=await engine.TranslateAsync("The library opens at nine.","en","ru",_=>{},CancellationToken.None);
        void Metrics(string name){process.Refresh();var m=IndexCapability.Memory();Console.WriteLine($"{name} residentMiB={process.WorkingSet64/1048576d:F1} peakResidentMiB={process.PeakWorkingSet64/1048576d:F1} privateCommittedMiB={process.PrivateMemorySize64/1048576d:F1} availablePhysicalMiB={m.Available/1048576d:F1} availableCommitMiB={m.AvailableCommit/1048576d:F1}");}
        Console.WriteLine($"PORTABLE independent benchmark {speed:F2} tok/s");Metrics("PORTABLE");
        await engine.UnloadAsync();Metrics("UNLOADED");
        string selected=await IndexCapability.LoadForTranslationAsync(engine,CancellationToken.None);
        string second=await engine.TranslateAsync("The library opens at nine.","en","ru",_=>{},CancellationToken.None);
        if(selected!=engine.ActiveBackend||selected!=IndexTranslator.OptimizedBackend||!first.Contains("девять",StringComparison.OrdinalIgnoreCase)||!second.Contains("девять",StringComparison.OrdinalIgnoreCase))
            throw new Exception("Real independent native backend/receipt route wrong");
        Console.WriteLine($"QUALIFIED selected {selected}; {IndexCapability.Status().reason}");Metrics("OPTIMIZED");
        await engine.UnloadAsync();Metrics("UNLOADED");
        Console.WriteLine("PASS: actual independent portable benchmark and same-process optimized backend load/reuse/unload; receipt gates retained.");
    }
    internal static async Task Mini(string model)
    {
        using var engine=new IndexTranslator();
        await engine.LoadAsync(model,CancellationToken.None);
        string result=await engine.TranslateAsync("The library opens at nine.","en","ru",_=>{},CancellationToken.None);
        if(!result.Contains("библиотек",StringComparison.OrdinalIgnoreCase)||!result.Contains("девять",StringComparison.OrdinalIgnoreCase))
            throw new Exception("Index mini reference failed");
        if(IndexTranslator.BackendName!="portable CPU")throw new Exception("Unexpected x64 baseline variant");
        await engine.UnloadAsync();
        Console.WriteLine("PASS: verified exact Index9B GGUF and native portable CPU reference/unload. No physical x64 performance claim.");
    }
    internal static async Task Bench(string model)
    {
        using var engine=new IndexTranslator();
        using var process=System.Diagnostics.Process.GetCurrentProcess();
        Console.WriteLine($"INDEX_BACKEND {IndexTranslator.BackendName}; CPU logical={Environment.ProcessorCount}; decode threads={Math.Clamp(Environment.ProcessorCount-1,1,8)}; dot guard={IndexTranslator.SupportsArmDot}");
        var timer=System.Diagnostics.Stopwatch.StartNew();
        await engine.LoadAsync(model,CancellationToken.None);
        Console.WriteLine($"INDEX_FRESH_LOAD_VERIFY_SECONDS {timer.Elapsed.TotalSeconds:F2}");
        for(int i=0;i<3;i++)
        {
            double speed=await engine.BenchmarkAsync(CancellationToken.None);process.Refresh();
            Console.WriteLine($"INDEX_REPEAT {i} {speed:F2} tok/s; workingSetMiB={process.WorkingSet64/1048576d:F1}; peakWorkingSetMiB={process.PeakWorkingSet64/1048576d:F1}; privateCommittedMiB={process.PrivateMemorySize64/1048576d:F1}; availablePhysicalMiB={IndexCapability.Memory().Available/1048576d:F1}; availableCommitMiB={IndexCapability.Memory().AvailableCommit/1048576d:F1}");
        }
        await engine.UnloadAsync();process.Refresh();
        Console.WriteLine($"INDEX_UNLOAD_WORKINGSET_MIB {process.WorkingSet64/1048576d:F1}");
    }
    internal static async Task Run(string model,string directory)
    {
        if(IndexTranslator.DotEligible(false,ulong.MaxValue)||IndexTranslator.DotEligible(true,12UL*1024*1024*1024)||!IndexTranslator.DotEligible(true,16UL*1024*1024*1024))throw new Exception("Unsafe optimized Index RAM/ISA gate");
        if(IndexLanguages.All.Count!=150||IndexTranslator.Prefix("ru")!="<|im_start|>user\n请将以下文本翻译为俄语，直接输出翻译结果，不要进行任何解释。\n\n")
            throw new Exception("Shared Index catalog/prompt mismatch");
        using var engine=new IndexTranslator();
        await engine.LoadAsync(model,CancellationToken.None);
        double speed=await engine.BenchmarkAsync(CancellationToken.None);
        Console.WriteLine("INDEX_BACKEND "+IndexTranslator.BackendName);
        Console.WriteLine($"INDEX_CPU_BENCHMARK {speed:F2} tok/s (guest only; excludes model load).");
        foreach(var (name,from,to,indices) in new[]{("zh-wikinews","zh","ru",new[]{3,5}),("es-nasa","es","en",new[]{3})})
        {
            string[] parts=Regex.Split(File.ReadAllText(Path.Combine(directory,name+".txt")).Trim(),@"\r?\n[\t ]*\r?\n");
            foreach(int i in indices)
            {
                string draft="";int updates=0;var timer=System.Diagnostics.Stopwatch.StartNew();
                string result=await engine.TranslateAsync(parts[i],from,to,x=>{draft=x;updates++;},CancellationToken.None);
                if(string.IsNullOrWhiteSpace(result)||updates==0||!result.StartsWith(draft.Trim(),StringComparison.Ordinal))throw new Exception("Index draft/complete mismatch");
                File.WriteAllText(Path.Combine(directory,name+"-"+i+"-index-windows.txt"),result);
                Console.WriteLine($"INDEX_ARTICLE {name} {i} {timer.Elapsed.TotalSeconds:F2}s updates={updates}");
            }
        }
        var previous=await engine.TranslateAsync("Good morning.","en","ru",_=>{},CancellationToken.None);
        using var cancel=new CancellationTokenSource();
        try
        {
            await engine.TranslateAsync(string.Join("\n\n",Enumerable.Repeat("Please speak slowly today.",25)),"en","ru",_=>cancel.Cancel(),cancel.Token);
            throw new Exception("Index cancellation failed.");
        }
        catch(OperationCanceledException){}
        string recovered=await engine.TranslateAsync("Good morning.","en","ru",_=>{},CancellationToken.None);
        if(previous!=recovered)throw new Exception("Index reuse changed reference.");
        Console.WriteLine("PASS: verified Index exact model, article draft/final and cancel/reuse (semantic review separate).");
    }
}
