using Kat.Core;
using System.IO;
using System.Text.Json;

namespace Kat.Desktop;

/// Application-owned preferences only. No raw text/audio or account material.
internal sealed record RuntimePreferences(bool AutoSpeak=false,double SpeechSpeed=1,int IdleUnloadMinutes=0,int RecordingLimitSeconds=600,string Recognition="Auto",bool HoldToRecord=false,bool? VoiceAutoSpeak=null,bool? TextAutoSpeak=null,bool AutomaticModelLoad=true,bool MemorySaving=false,bool IndexPartials=true,bool TwoWay=false,int RecordingSilenceSeconds=4,bool WhisperDateRepair=false,bool ImageShowsOverlay=false)
{
    private static string PathName=>Path.Combine(VoxPackage.StorageRoot,"runtime-preferences.json");
    internal static RuntimePreferences Defaults=>new(IdleUnloadMinutes:5,VoiceAutoSpeak:true,TextAutoSpeak:false,TwoWay:true);
    internal bool SpeakAutomatically(bool voice)=>voice?(VoiceAutoSpeak??AutoSpeak):(TextAutoSpeak??AutoSpeak);
    internal static RuntimePreferences Load()
    {
        try{
            if(!File.Exists(PathName)||new FileInfo(PathName).Length>4096)return Defaults;
            var value=JsonSerializer.Deserialize<RuntimePreferences>(File.ReadAllText(PathName));
            return value?.Validated()??Defaults;
        }catch(IOException){}catch(UnauthorizedAccessException){}catch(JsonException){}
        return Defaults;
    }
    private RuntimePreferences Validated()=>this with{
        SpeechSpeed=SpeechSpeed is 1 or 1.25 or 1.5 or 2?SpeechSpeed:1,
        IdleUnloadMinutes=IdleUnloadMinutes is >=0 and <=60?IdleUnloadMinutes:5,
        RecordingLimitSeconds=RecordingLimitSeconds==30||RecordingLimitSeconds>=60&&RecordingLimitSeconds<=1800&&RecordingLimitSeconds%60==0?RecordingLimitSeconds:600,
        RecordingSilenceSeconds=Math.Clamp(RecordingSilenceSeconds,1,30),
        Recognition=Recognition is "Auto" or "TinyASR" or "Whisper"||NemoPackages.Find(Recognition)!=null?Recognition:"Auto"
    };
    internal static bool ShouldUnload(int minutes,TimeSpan elapsed,bool loaded,bool busy)=>minutes is >=1 and <=60&&loaded&&!busy&&elapsed>=TimeSpan.FromMinutes(minutes);
    internal void Save()
    {
        Directory.CreateDirectory(VoxPackage.StorageRoot);string partial=PathName+"."+Guid.NewGuid().ToString("N")+".part";
        try{File.WriteAllText(partial,JsonSerializer.Serialize(Validated()));File.Move(partial,PathName,true);}
        finally{if(File.Exists(partial))File.Delete(partial);}
    }
}

// Explicitly applied setup plan only. No download or automatic selection on
// startup; changing the main language pair doesn't overwrite this plan.
internal sealed record SetupSelection(string Primary,string[] Targets,bool Index,bool Speech,bool Images,bool Voices)
{
    private static string PathName=>System.IO.Path.Combine(Kat.Core.VoxPackage.StorageRoot,"language-setup.json");
    internal static SetupSelection? Load()
    {
        try{
            var file=new System.IO.FileInfo(PathName);
            if(!file.Exists||file.Length>8192||file.Attributes.HasFlag(System.IO.FileAttributes.ReparsePoint))return null;
            var value=System.Text.Json.JsonSerializer.Deserialize<SetupSelection>(System.IO.File.ReadAllText(PathName));
            return value!=null&&value.Targets is {Length:>0 and <=15}&&Kat.Core.IndexLanguages.Supports(value.Primary)&&
                value.Targets.All(x=>Kat.Core.IndexLanguages.Supports(x)&&x!=value.Primary)&&value.Targets.Distinct().Count()==value.Targets.Length?value:null;
        }catch(System.IO.IOException){return null;}catch(UnauthorizedAccessException){return null;}catch(System.Text.Json.JsonException){return null;}
    }
    internal void Save()
    {
        System.IO.Directory.CreateDirectory(Kat.Core.VoxPackage.StorageRoot);
        string temporary=PathName+"."+Guid.NewGuid().ToString("N")+".part";
        try{System.IO.File.WriteAllBytes(temporary,System.Text.Json.JsonSerializer.SerializeToUtf8Bytes(this));System.IO.File.Move(temporary,PathName,true);}
        finally{if(System.IO.File.Exists(temporary))System.IO.File.Delete(temporary);}
    }
}
