using System.Diagnostics;
using System.Text.Json;
using Kat.Core;

internal static class AsrMemoryAcceptance
{
    internal static async Task Run(string choice,string path)
    {
        float[] samples=await WaveInput.ReadAsync(path,CancellationToken.None);
        using var whisper=new WhisperRecognizer();using var tiny=new TinyRecognizer();using var nemo=new NemoRecognizer();
        var before=IndexCapability.Memory();using var proc=Process.GetCurrentProcess();long initial=proc.WorkingSet64;
        var clock=Stopwatch.StartNew();string? result;
        if(choice=="Whisper")result=await whisper.RecognizeAsync(WhisperPackage.InstalledPath,samples,"en",CancellationToken.None);
        else if(choice=="TinyASR")result=await tiny.RecognizeAsync(TinyPackages.ForLanguage("en",true)!,samples,"en",CancellationToken.None);
        else{var pack=NemoPackages.Find(choice)!;result=await nemo.RecognizeAsync(pack,samples,pack.Family=="gigaam"?"ru":"en",CancellationToken.None);}
        if(string.IsNullOrWhiteSpace(result))throw new Exception("Missing reference.");
        proc.Refresh();var child=tiny.WorkerMemory()??nemo.WorkerMemory();var after=IndexCapability.Memory();
        Console.WriteLine(JsonSerializer.Serialize(new{choice,ms=clock.Elapsed.TotalMilliseconds,mainInitial=initial,mainWorking=proc.WorkingSet64,mainPeak=proc.PeakWorkingSet64,mainPrivate=proc.PrivateMemorySize64,
            childWorking=child?.Working,childPeak=child?.Peak,childPrivate=child?.Private,beforePhysical=before.Available,beforeCommit=before.AvailableCommit,afterPhysical=after.Available,afterCommit=after.AvailableCommit}));
        await whisper.UnloadAsync();await tiny.UnloadAsync();await nemo.UnloadAsync();
        Console.WriteLine("ASR_MEMORY_PASS");
    }
}
