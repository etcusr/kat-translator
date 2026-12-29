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

// A saved setup is independent of the current translation and its package checks.
internal sealed record SetupSelection(string Primary,string[] Targets,bool Index,bool Speech,bool Images,bool Voices)
{
    // Only seed an unsaved profile. A temporary translation source (including
    // Auto) is never an indication of the user's own language.
    internal static string InitialPrimary(string uiLocale,string regionalLocale)
    {
        foreach(string locale in new[]{uiLocale,regionalLocale}){
            // Keep a supported script before trying the bare language code.
            string tag=locale;
            while(tag.Length>0){
                string code=tag switch{"nb"=>"no","fil"=>"tl",_=>tag};
                if(IndexLanguages.Supports(code))return code;
                int split=tag.LastIndexOf('-');
                if(split<0)break;
                tag=tag[..split];
            }
        }
        return "en";
    }
}

internal sealed class SetupSelectionStore(string directory)
{
    private readonly string path=Path.Combine(directory,"language-setup.json");
    internal SetupSelection? Load()
    {
        try{
            var file=new FileInfo(path);
            if(!file.Exists||file.Length>8192||file.Attributes.HasFlag(FileAttributes.ReparsePoint))return null;
            var value=JsonSerializer.Deserialize<SetupSelection>(File.ReadAllText(path));
            return value!=null&&value.Targets is {Length:>0 and <=15}&&IndexLanguages.Supports(value.Primary)&&
                value.Targets.All(x=>IndexLanguages.Supports(x)&&x!=value.Primary)&&value.Targets.Distinct().Count()==value.Targets.Length?value:null;
        }catch(IOException){return null;}catch(UnauthorizedAccessException){return null;}catch(JsonException){return null;}
    }
    internal void Save(SetupSelection value)
    {
        Directory.CreateDirectory(directory);
        string temporary=path+"."+Guid.NewGuid().ToString("N")+".part";
        try{File.WriteAllBytes(temporary,JsonSerializer.SerializeToUtf8Bytes(value));File.Move(temporary,path,true);}
        finally{if(File.Exists(temporary))File.Delete(temporary);}
    }
}
