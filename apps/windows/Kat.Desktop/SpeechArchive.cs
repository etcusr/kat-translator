using System.IO;

namespace Kat.Desktop;

/// Bounded in-memory accumulation of the exact PCM passed to the existing
/// playback sink. A failed/interrupted/mismatched-rate session is never saved.
internal sealed class SpeechArchive:IDisposable
{
    private readonly MemoryStream audio=new();
    private int rate;
    internal bool Failed{get;private set;}
    internal void Append(byte[] wave)
    {
        if(Failed)return;
        try{
            int currentRate=HistoryMedia.ValidateSpeech(wave);
            if(rate==0){rate=currentRate;audio.Write(new byte[44]);}
            if(rate!=currentRate||audio.Length-44>120L*rate*2-(wave.Length-44)){
                Failed=true;audio.SetLength(0);return;
            }
            audio.Write(wave,44,wave.Length-44);
        }catch(InvalidDataException){Failed=true;audio.SetLength(0);}
    }
    internal byte[] Finish()
    {
        if(Failed||rate==0||audio.Length<=44)throw new InvalidDataException("No complete generated audio.");
        byte[] bytes=audio.ToArray();HistoryMedia.WriteSpeechHeader(bytes,rate);HistoryMedia.ValidateSpeech(bytes);return bytes;
    }
    public void Dispose()=>audio.Dispose();
}
