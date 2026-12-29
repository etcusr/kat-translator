using Kat.Core;
using System.IO;
using System.Security.Cryptography;
using System.Text.Json;

namespace Kat.Desktop;

internal record HistoryOptions(bool Text=false,bool Voice=false,bool Image=false,int Count=100,int Days=30,bool Diagnostics=false,
    bool RetainAudio=false,bool RetainImage=false,int? VoiceCount=null,int? VoiceDays=null,int? ImageCount=null,int? ImageDays=null,bool RetainTranslatedImage=false,bool RetainTranslatedAudio=false)
{
    internal static HistoryOptions Fresh=>new(Text:true,Voice:true,Image:true,VoiceCount:10,VoiceDays:30,ImageCount:20,ImageDays:30);
    internal int Limit(string mode)=>mode=="Voice"?VoiceCount??Count:mode=="Image"?ImageCount??Count:Count;
    internal int Retention(string mode)=>mode=="Voice"?VoiceDays??Days:mode=="Image"?ImageDays??Days:Days;
}
internal record HistoryPayload(string Kind,long Bytes,string Sha256);
internal record HistoryEntry(Guid Id,DateTimeOffset Date,string Mode,string Source,string Target,string Original,string Translation,HistoryPayload? Payload=null,HistoryPayload? TranslatedPayload=null,HistoryPayload? SpeechPayload=null,bool SpeechOptedIn=false);

/// Only completed translations. Optional owned media is stored under a random
/// entry ID, with no imported path, no original filename, and bounded size.
/// Metadata commits atomically before obsolete payloads are removed.
internal sealed class HistoryFileStore
{
    private readonly object gate=new();
    private readonly string root;
    private readonly string mutexName;
    private sealed class Lease:IDisposable
    {
        private readonly Mutex mutex;
        internal Lease(string name){mutex=new Mutex(false,name);try{if(!mutex.WaitOne(TimeSpan.FromSeconds(15)))throw new IOException("History store busy.");}catch(AbandonedMutexException){}catch{mutex.Dispose();throw;}}
        public void Dispose(){mutex.ReleaseMutex();mutex.Dispose();}
    }
    private Lease LockStore()=>new(mutexName);
    private const long PayloadBudget=256L*1024*1024;
    private const long ImageMax=32L*1024*1024;
    private const long AudioMax=RecordingSession.MaximumSamples*2L+44;
    private const long SpeechMax=HistoryMedia.MaximumSpeechBytes;
    private string OptionsPath=>Path.Combine(root,"history-options.json");
    private string EntriesPath=>Path.Combine(root,"history.json");
    private string MediaRoot=>Path.Combine(root,"history-media");
    internal HistoryOptions Options{get;private set;}
    internal HistoryFileStore(string directory){root=Path.GetFullPath(directory);mutexName=@"Local\KatHistory-"+Convert.ToHexString(SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(root.ToUpperInvariant())));Options=ReadOptions();
        if(!File.Exists(OptionsPath)&&Options==HistoryOptions.Fresh){using var lease=LockStore();if(!File.Exists(OptionsPath))try{Write(OptionsPath,Options);}catch(IOException){}catch(UnauthorizedAccessException){}}
    }
    private HistoryOptions ReadOptions()
    {
        try {
            if(File.Exists(OptionsPath)&&new FileInfo(OptionsPath).Length<=4096)
                return Validate(JsonSerializer.Deserialize<HistoryOptions>(File.ReadAllText(OptionsPath))??new());
        }catch(IOException){}catch(UnauthorizedAccessException){}catch(JsonException){}
        // An existing profile without a valid options record is not a new
        // opt-in to a different retention policy. Persist fresh defaults only
        // for an installation that has no other app-owned profile files yet.
        if(!Directory.Exists(root))return HistoryOptions.Fresh;
        try{
            if(!Directory.EnumerateFileSystemEntries(root).Any())return HistoryOptions.Fresh;
        }catch(IOException){}catch(UnauthorizedAccessException){}
        return new();
    }
    private static HistoryOptions Validate(HistoryOptions o)=>o with{Count=Math.Clamp(o.Count,0,100),Days=Math.Clamp(o.Days,0,365),
        VoiceCount=o.VoiceCount is int vc?Math.Clamp(vc,0,100):null,VoiceDays=o.VoiceDays is int vd?Math.Clamp(vd,0,365):null,
        ImageCount=o.ImageCount is int ic?Math.Clamp(ic,0,100):null,ImageDays=o.ImageDays is int id?Math.Clamp(id,0,365):null};
    private static bool ValidPayload(HistoryPayload? payload,string kind,long maximum)=>payload==null||
        payload.Kind==kind&&payload.Bytes>0&&payload.Bytes<=maximum&&payload.Sha256?.Length==64&&payload.Sha256.All(Uri.IsHexDigit);
    private static bool ValidMedia(HistoryEntry e)=>(e.Mode=="Text"?e.Payload==null:ValidPayload(e.Payload,e.Mode=="Voice"?"wav":"png",e.Mode=="Voice"?AudioMax:ImageMax))&&
        (e.TranslatedPayload==null||e.Mode=="Image"&&ValidPayload(e.TranslatedPayload,"translated.png",ImageMax))&&
        (e.SpeechPayload==null||e.SpeechOptedIn&&(e.Mode is "Text" or "Voice")&&ValidPayload(e.SpeechPayload,"speech.wav",SpeechMax));
    private static long UsedMedia(IEnumerable<HistoryEntry> entries)=>entries.Sum(e=>(e.Payload?.Bytes??0)+(e.TranslatedPayload?.Bytes??0)+(e.SpeechPayload?.Bytes??0));
    private List<HistoryEntry> Read()
    {
        if(!File.Exists(EntriesPath))return [];
        using var input=File.OpenRead(EntriesPath);
        if(input.Length>32*1024*1024)throw new InvalidDataException("Local history exceeds configured bound.");
        // The store writes UTF-8. Stream it without a second, UTF-16 copy of
        // the entire archive. Keep BOM-based decoding for older imports.
        int first=input.ReadByte();
        input.Position=0;
        using var legacy=first is 0 or 0xff or 0xfe?new StreamReader(input):null;
        var entries=(legacy==null?JsonSerializer.Deserialize<List<HistoryEntry>>(input):
            JsonSerializer.Deserialize<List<HistoryEntry>>(legacy.ReadToEnd()))??throw new InvalidDataException("Invalid local history.");
        if(entries.Any(e=>e==null||e.Id==Guid.Empty||!ValidMedia(e)||e.Mode is not ("Text" or "Voice" or "Image")||e.Original==null||e.Translation==null)||entries.Select(e=>e.Id).Distinct().Count()!=entries.Count)
            throw new InvalidDataException("Invalid local history.");
        return entries;
    }
    private void Write<T>(string p,T value)
    {
        Directory.CreateDirectory(root);
        Atomic(p,file=>{
            JsonSerializer.Serialize(file,value);
            if(file.Length>32*1024*1024)throw new InvalidDataException("Local history exceeds configured bound.");
            return true;
        });
    }
    internal static void Atomic(string path,byte[] data)
        =>Atomic(path,file=>{file.Write(data);return true;});
    internal static T Atomic<T>(string path,Func<FileStream,T> write,CancellationToken cancel=default)
    {
        string temporary=path+"."+Guid.NewGuid().ToString("N")+".part";
        bool owned=false;
        try{
            T value;
            cancel.ThrowIfCancellationRequested();
            using(var file=new FileStream(temporary,FileMode.CreateNew,FileAccess.Write,FileShare.None)){
                owned=true;
                value=write(file);file.Flush(true);
            }
            cancel.ThrowIfCancellationRequested();
            File.Move(temporary,path,true);
            owned=false;
            return value;
        }
        finally{if(owned)File.Delete(temporary);}
    }
    private List<HistoryEntry> Prune(List<HistoryEntry> entries)
    {
        var now=DateTimeOffset.UtcNow;
        IEnumerable<HistoryEntry> Retain(IEnumerable<HistoryEntry> source,int count,int days)
        {
            var sorted=source.Where(e=>days==0||e.Date>=now.AddDays(-days)).OrderByDescending(e=>e.Date);
            return count==0?sorted:sorted.Take(count);
        }
        if(Options.VoiceCount==null&&Options.ImageCount==null&&Options.VoiceDays==null&&Options.ImageDays==null)
            return Retain(entries,Options.Count,Options.Days).ToList();
        return entries.GroupBy(e=>e.Mode).SelectMany(group=>Retain(group,Options.Limit(group.Key),Options.Retention(group.Key))).OrderByDescending(e=>e.Date).ToList();
    }
    private void CheckMediaDirectory(bool create)
    {
        if(create)Directory.CreateDirectory(MediaRoot);
        if(Directory.Exists(MediaRoot)&&new DirectoryInfo(MediaRoot).Attributes.HasFlag(FileAttributes.ReparsePoint))throw new InvalidDataException("Linked history media directory.");
    }
    private string PayloadPath(HistoryEntry e,bool translated=false)=>Path.Combine(MediaRoot,e.Id.ToString("N")+"."+(translated?e.TranslatedPayload:e.Payload)!.Kind);
    private string SpeechPath(HistoryEntry e)=>Path.Combine(MediaRoot,e.Id.ToString("N")+".speech.wav");
    private void Cleanup(IReadOnlyCollection<HistoryEntry> kept)
    {
        CheckMediaDirectory(false);if(!Directory.Exists(MediaRoot))return;
        var keys=kept.Where(e=>e.Payload!=null).Select(e=>PayloadPath(e)).Concat(kept.Where(e=>e.TranslatedPayload!=null).Select(e=>PayloadPath(e,true))).Concat(kept.Where(e=>e.SpeechPayload!=null).Select(SpeechPath)).ToHashSet(StringComparer.OrdinalIgnoreCase);
        foreach(var file in new DirectoryInfo(MediaRoot).EnumerateFiles())
        {
            // Only our exact UUID media/temporary names, never recursively
            // traverse directories or remove unrelated files.
            string stem=Path.GetFileNameWithoutExtension(file.Name);
            bool media=(file.Extension is ".wav" or ".png")&&Guid.TryParseExact(stem,"N",out _);
            string[] part=file.Name.Split('.');
            bool translated=part.Length==3&&part[1]=="translated"&&part[2]=="png"&&Guid.TryParseExact(part[0],"N",out _);
            bool temporary=part.Length==4&&part[3]=="part"&&(part[1] is "wav" or "png")&&Guid.TryParseExact(part[0],"N",out _)&&Guid.TryParseExact(part[2],"N",out _);
            bool translatedTemporary=part.Length==5&&part[1]=="translated"&&part[2]=="png"&&part[4]=="part"&&Guid.TryParseExact(part[0],"N",out _)&&Guid.TryParseExact(part[3],"N",out _);
            bool speech=part.Length==3&&part[1]=="speech"&&part[2]=="wav"&&Guid.TryParseExact(part[0],"N",out _);
            bool speechTemporary=part.Length==5&&part[1]=="speech"&&part[2]=="wav"&&part[4]=="part"&&Guid.TryParseExact(part[0],"N",out _)&&Guid.TryParseExact(part[3],"N",out _);
            if((media||temporary||translated||translatedTemporary||speech||speechTemporary)&&!file.Attributes.HasFlag(FileAttributes.ReparsePoint)&&!keys.Contains(file.FullName))file.Delete();
        }
    }
    internal IReadOnlyList<HistoryEntry> Entries()
    {
        lock(gate){using var lease=LockStore();Options=ReadOptions();var all=Read();var current=Prune(all);if(current.Count!=all.Count)Write(EntriesPath,current);Cleanup(current);return current;}
    }
    internal void SaveOptions(HistoryOptions o)
    {
        lock(gate){using var lease=LockStore();var valid=Validate(o);Write(OptionsPath,valid);Options=valid;}
    }
    internal bool Record(string mode,string source,string target,string original,string result,Func<byte[]>? media=null)
        =>Record(mode,source,target,original,result,media,out _);
    // The full transaction stays on one worker thread, including ownership
    // of the cross-process mutex. The UI awaits it before starting playback.
    internal Task<(bool saved,Guid? id)> RecordVoiceAsync(string source,string target,string original,string result,float[] samples)
        =>RecordCompletedAsync("Voice",source,target,original,result,null,samples);
    internal Task<(bool saved,Guid? id)> RecordTextAsync(string source,string target,string original,string result)
        =>RecordCompletedAsync("Text",source,target,original,result,null,null);
    internal Task<(bool saved,Guid? id)> RecordImageAsync(string source,string target,string original,string result,OcrImage image)
        =>RecordCompletedAsync("Image",source,target,original,result,()=>HistoryMedia.Image(image),null);
    private Task<(bool saved,Guid? id)> RecordCompletedAsync(string mode,string source,string target,string original,string result,Func<byte[]>? media,float[]? samples)
        =>Task.Run<(bool saved,Guid? id)>(()=>{
            try{
                bool saved=Record(mode,source,target,original,result,media,out var id,samples);
                return (saved,id);
            }catch(Exception e) when(e is IOException or UnauthorizedAccessException or InvalidDataException or JsonException or CryptographicException or System.Runtime.InteropServices.COMException){
                return (false,null);
            }
        });

    // Return an eligible ID only when the matching translated media was opted
    // in at completion. A later preference change does not capture an earlier result.
    internal bool Record(string mode,string source,string target,string original,string result,Func<byte[]>? media,out Guid? translatedMediaId,float[]? inputAudio=null)
    {
        translatedMediaId=null;
        lock(gate){
            using var lease=LockStore();Options=ReadOptions();
            bool enabled=mode switch{"Text"=>Options.Text,"Voice"=>Options.Voice,"Image"=>Options.Image,_=>false};
            if(!enabled)return true;
            if(original.Length>100_000||result.Length>200_000||string.IsNullOrWhiteSpace(original)||string.IsNullOrWhiteSpace(result))return false;
            HistoryEntry? entry=null;bool committed=false;
            try{
                var entries=Prune(Read());entry=new(Guid.NewGuid(),DateTimeOffset.UtcNow,mode,source,target,original,result,SpeechOptedIn:(mode is "Text" or "Voice")&&Options.RetainTranslatedAudio);
                bool mediaFailure=false;
                bool keep=mode=="Voice"?Options.RetainAudio:mode=="Image"&&Options.RetainImage;
                if(keep)
                {
                    try{
                        if(mode=="Voice"&&inputAudio!=null){
                            long size=44+2L*inputAudio.Length;
                            if(size<=44||size>AudioMax||UsedMedia(entries)>PayloadBudget-size)throw new InvalidDataException("History media exceeds configured bound.");
                            CheckMediaDirectory(true);
                            var path=Path.Combine(MediaRoot,entry.Id.ToString("N")+".wav");
                            entry=entry with{Payload=Atomic(path,file=>HistoryMedia.WriteAudio(file,inputAudio))};
                        }else{
                            byte[] bytes=media?.Invoke()??throw new InvalidDataException("Missing history payload.");
                            string kind=mode=="Voice"?"wav":"png";
                            long cap=kind=="wav"?AudioMax:ImageMax;
                            if(bytes.Length==0||bytes.LongLength>cap||UsedMedia(entries)>PayloadBudget-bytes.LongLength)throw new InvalidDataException("History media exceeds configured bound.");
                            CheckMediaDirectory(true);
                            var withMedia=entry with{Payload=new(kind,bytes.LongLength,Convert.ToHexString(SHA256.HashData(bytes)))};
                            Atomic(PayloadPath(withMedia),bytes);entry=withMedia;
                        }
                    }catch(Exception e) when(e is IOException or InvalidDataException or UnauthorizedAccessException or ArgumentException or InvalidOperationException or NotSupportedException or CryptographicException or System.Runtime.InteropServices.COMException){mediaFailure=true;}
                }
                entries.Add(entry);var current=Prune(entries);Write(EntriesPath,current);committed=true;
                if((mode=="Image"&&Options.RetainTranslatedImage||entry.SpeechOptedIn)&&current.Any(e=>e.Id==entry.Id))translatedMediaId=entry.Id;
                Cleanup(current);
                return !mediaFailure;
            }catch(Exception e) when(e is IOException or UnauthorizedAccessException or JsonException or InvalidDataException){return false;}
            finally{if(!committed&&entry?.Payload!=null)try{File.Delete(PayloadPath(entry));}catch(IOException){}catch(UnauthorizedAccessException){}}
        }
    }
    internal bool AttachTranslatedImage(Guid id,Func<byte[]> media)
    {
        lock(gate){using var lease=LockStore();Options=ReadOptions();
            // The archive never causes OCR, inference, capture or network access.
            if(!Options.Image||!Options.RetainTranslatedImage)return true;
            HistoryEntry? updated=null;bool committed=false;string? staged=null;
            try{
                var entries=Prune(Read());int index=entries.FindIndex(e=>e.Id==id&&e.Mode=="Image");
                if(index<0||entries[index].TranslatedPayload!=null)return true;
                var bytes=media();
                if(bytes.Length==0||bytes.LongLength>ImageMax||UsedMedia(entries)>PayloadBudget-bytes.LongLength)throw new InvalidDataException("History media exceeds configured bound.");
                CheckMediaDirectory(true);
                updated=entries[index] with{TranslatedPayload=new("translated.png",bytes.LongLength,Convert.ToHexString(SHA256.HashData(bytes)))};
                string path=PayloadPath(updated,true);
                // Never overwrite an unknown existing path. Cleanup must follow
                // the metadata commit so a failed write cannot lose old media.
                if(File.Exists(path))throw new InvalidDataException("History media path already exists.");
                Atomic(path,bytes);staged=path;entries[index]=updated;Write(EntriesPath,entries);committed=true;Cleanup(entries);
                return true;
            }catch(Exception e) when(e is IOException or InvalidDataException or UnauthorizedAccessException or ArgumentException or InvalidOperationException or NotSupportedException or JsonException or CryptographicException or System.Runtime.InteropServices.COMException){return false;}
            finally{if(!committed&&staged!=null)try{File.Delete(staged);}catch(IOException){}catch(UnauthorizedAccessException){}}
        }
    }
    private bool SpeechAllowed(HistoryEntry e,string text,string language)=>Options.RetainTranslatedAudio&&e.SpeechOptedIn&&
        (e.Mode=="Text"?Options.Text:e.Mode=="Voice"&&Options.Voice)&&e.SpeechPayload==null&&
        e.Translation==text&&e.Target==language;
    internal bool SpeechEligible(Guid id,string text,string language)
    {
        lock(gate){using var lease=LockStore();Options=ReadOptions();
            return Prune(Read()).Any(e=>e.Id==id&&SpeechAllowed(e,text,language));}
    }
    // Called only after the actual local result speech has completed, never
    // starts synthesis. Recheck identity, retention and opt-ins under lock.
    internal bool AttachSpeech(Guid id,string text,string language,Func<byte[]> media,CancellationToken cancel)
    {
        lock(gate){using var lease=LockStore();Options=ReadOptions();
            string? staged=null;bool committed=false;
            try{
                cancel.ThrowIfCancellationRequested();
                var entries=Prune(Read());int index=entries.FindIndex(e=>e.Id==id&&SpeechAllowed(e,text,language));
                if(index<0)return true;
                var bytes=media();HistoryMedia.ValidateSpeech(bytes);
                if(UsedMedia(entries)>PayloadBudget-bytes.LongLength)throw new InvalidDataException("History media exceeds configured bound.");
                CheckMediaDirectory(true);
                var updated=entries[index] with{SpeechPayload=new("speech.wav",bytes.LongLength,Convert.ToHexString(SHA256.HashData(bytes)))};
                string path=SpeechPath(updated);
                if(File.Exists(path))throw new InvalidDataException("History media path already exists.");
                cancel.ThrowIfCancellationRequested();Atomic(path,bytes);staged=path;cancel.ThrowIfCancellationRequested();
                entries[index]=updated;Write(EntriesPath,entries);committed=true;Cleanup(entries);return true;
            }catch(Exception e) when(e is IOException or InvalidDataException or UnauthorizedAccessException or ArgumentException or InvalidOperationException or NotSupportedException or JsonException){return false;}
            finally{if(!committed&&staged!=null)try{File.Delete(staged);}catch(IOException){}catch(UnauthorizedAccessException){}}
        }
    }
    internal byte[] ReadSpeechPayload(Guid id)
    {
        lock(gate){using var lease=LockStore();var entry=Read().SingleOrDefault(e=>e.Id==id)??throw new InvalidDataException("History media missing.");
            var payload=entry.SpeechPayload??throw new InvalidDataException("History media missing.");
            var bytes=ReadVerified(SpeechPath(entry),payload);HistoryMedia.ValidateSpeech(bytes);return bytes;}
    }
    internal byte[] ReadPayload(Guid id,bool translated=false)
    {
        lock(gate){using var lease=LockStore();var entry=Read().SingleOrDefault(e=>e.Id==id)??throw new InvalidDataException("History media missing.");
            var payload=(translated?entry.TranslatedPayload:entry.Payload)??throw new InvalidDataException("History media missing.");
            return ReadVerified(PayloadPath(entry,translated),payload);
        }
    }
    private byte[] ReadVerified(string path,HistoryPayload payload)
    {
        CheckMediaDirectory(false);var f=new FileInfo(path);
        if(!f.Exists||f.Length!=payload.Bytes||f.Attributes.HasFlag(FileAttributes.ReparsePoint))throw new InvalidDataException("History media missing or changed.");
        using var stream=new FileStream(path,FileMode.Open,FileAccess.Read,FileShare.Read);byte[] bytes=new byte[checked((int)payload.Bytes)];stream.ReadExactly(bytes);
        if(stream.ReadByte()!=-1||!Convert.ToHexString(SHA256.HashData(bytes)).Equals(payload.Sha256,StringComparison.OrdinalIgnoreCase))throw new InvalidDataException("History media integrity mismatch.");
        return bytes;
    }
    internal void Delete(Guid id){lock(gate){using var lease=LockStore();Options=ReadOptions();var entries=Read();entries.RemoveAll(e=>e.Id==id);var current=Prune(entries);Write(EntriesPath,current);Cleanup(current);}}
    internal void Clear(){lock(gate){using var lease=LockStore();if(File.Exists(EntriesPath))File.Delete(EntriesPath);Cleanup(Array.Empty<HistoryEntry>());}}
}
internal static class LocalHistory
{
    internal static readonly HistoryFileStore Store=new(VoxPackage.StorageRoot);
    internal static HistoryOptions Options=>Store.Options;
    internal static IReadOnlyList<HistoryEntry> Entries()=>Store.Entries();
    internal static void SaveOptions(HistoryOptions o)=>Store.SaveOptions(o);
    internal static bool Record(string mode,string source,string target,string original,string result,Func<byte[]>? media=null){try{return Store.Record(mode,source,target,original,result,media);}catch(IOException){return false;}catch(UnauthorizedAccessException){return false;}}
    internal static bool SpeechEligible(Guid id,string text,string language)
    {try{return Store.SpeechEligible(id,text,language);}catch(Exception e) when(e is IOException or UnauthorizedAccessException or JsonException or InvalidDataException){return false;}}
    internal static bool AttachSpeech(Guid id,string text,string language,Func<byte[]> media,CancellationToken cancel)
    {try{return Store.AttachSpeech(id,text,language,media,cancel);}catch(IOException){return false;}catch(UnauthorizedAccessException){return false;}}
    internal static byte[] ReadSpeechPayload(Guid id)=>Store.ReadSpeechPayload(id);
    internal static bool RecordImage(string source,string target,string original,string result,Func<byte[]> media,out Guid? id)
    {id=null;try{return Store.Record("Image",source,target,original,result,media,out id);}catch(IOException){return false;}catch(UnauthorizedAccessException){return false;}}
    internal static bool AttachTranslatedImage(Guid id,Func<byte[]> media)
    {try{return Store.AttachTranslatedImage(id,media);}catch(IOException){return false;}catch(UnauthorizedAccessException){return false;}}
    internal static byte[] ReadPayload(Guid id,bool translated=false)=>Store.ReadPayload(id,translated);
    internal static void Delete(Guid id)=>Store.Delete(id);
    internal static void Clear()=>Store.Clear();
}
