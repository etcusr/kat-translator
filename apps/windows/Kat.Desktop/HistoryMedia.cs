using System.Security.Cryptography;
using Kat.Core;
using System.Buffers.Binary;
using System.IO;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace Kat.Desktop;

/// Retain input media, an already completed rendered bitmap, or actually played
/// generated speech when explicitly opted in. No additional inference.
internal static class HistoryMedia
{
    internal static byte[] Audio(float[] samples)
    {
        if(samples.Length is <1 or >RecordingSession.MaximumSamples)throw new InvalidDataException("Audio history bounds.");
        byte[] bytes=new byte[44+2*samples.Length];
        WriteSpeechHeader(bytes,16000);
        EncodeInput(samples,bytes.AsSpan(44));
        return bytes;
    }
    private static void EncodeInput(ReadOnlySpan<float> samples,Span<byte> output)
    {
        for(int i=0;i<samples.Length;i++){
            if(!float.IsFinite(samples[i]))throw new InvalidDataException("Invalid PCM.");
            BinaryPrimitives.WriteInt16LittleEndian(output[(i*2)..],(short)Math.Clamp(Math.Round(samples[i]*32768),short.MinValue,short.MaxValue));
        }
    }

    // Hash exactly what is written. Do not retain a second full recording
    // while the window still owns the original float samples.
    internal static HistoryPayload WriteAudio(Stream destination,float[] samples)
    {
        if(samples.Length is <1 or >RecordingSession.MaximumSamples)throw new InvalidDataException("Audio history bounds.");
        int size=44+2*samples.Length;
        var block=new byte[Math.Min(size,64*1024)];
        using var hash=IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
        void Write(int count){
            destination.Write(block,0,count);
            hash.AppendData(block,0,count);
        }
        WriteSpeechHeader(block,16000,size);
        Write(44);
        for(int i=0;i<samples.Length;){
            int count=Math.Min(block.Length/2,samples.Length-i);
            EncodeInput(samples.AsSpan(i,count),block);
            Write(2*count);
            i+=count;
        }
        return new("wav",size,Convert.ToHexString(hash.GetHashAndReset()));
    }
    // Keep the native synthesis rate and the same exact PCM16 quantization
    // formerly used by VoiceOutput, not a resampled or newly synthesized copy.
    internal const int MaximumSpeechBytes=44+120*48000*2;
    internal static byte[] Speech(SpeechAudio audio)
    {
        if(audio.Rate is <8000 or >48000||audio.Samples.Length<1||audio.Samples.Length>120*audio.Rate)
            throw new InvalidDataException("Speech audio bounds.");
        var bytes=new byte[44+2*audio.Samples.Length];
        WriteSpeechHeader(bytes,audio.Rate);
        for(int i=0;i<audio.Samples.Length;i++){
            float sample=audio.Samples[i];
            if(!float.IsFinite(sample)||sample is < -1 or >1)throw new InvalidDataException("Invalid speech PCM.");
            BinaryPrimitives.WriteInt16LittleEndian(bytes.AsSpan(44+i*2),(short)Math.Round(sample*32767));
        }
        return bytes;
    }
    internal static void WriteSpeechHeader(byte[] bytes,int rate)=>WriteSpeechHeader(bytes,rate,bytes.Length);
    private static void WriteSpeechHeader(byte[] bytes,int rate,int totalBytes)
    {
        "RIFF"u8.CopyTo(bytes);BinaryPrimitives.WriteInt32LittleEndian(bytes.AsSpan(4),totalBytes-8);
        "WAVEfmt "u8.CopyTo(bytes.AsSpan(8));BinaryPrimitives.WriteInt32LittleEndian(bytes.AsSpan(16),16);
        BinaryPrimitives.WriteUInt16LittleEndian(bytes.AsSpan(20),1);BinaryPrimitives.WriteUInt16LittleEndian(bytes.AsSpan(22),1);
        BinaryPrimitives.WriteInt32LittleEndian(bytes.AsSpan(24),rate);BinaryPrimitives.WriteInt32LittleEndian(bytes.AsSpan(28),rate*2);
        BinaryPrimitives.WriteUInt16LittleEndian(bytes.AsSpan(32),2);BinaryPrimitives.WriteUInt16LittleEndian(bytes.AsSpan(34),16);
        "data"u8.CopyTo(bytes.AsSpan(36));BinaryPrimitives.WriteInt32LittleEndian(bytes.AsSpan(40),totalBytes-44);
    }
    internal static int ValidateSpeech(byte[] bytes)
    {
        ReadOnlySpan<byte> b=bytes;
        if(b.Length<46||b.Length>MaximumSpeechBytes||(b.Length-44)%2!=0||
           !b[..4].SequenceEqual("RIFF"u8)||BinaryPrimitives.ReadUInt32LittleEndian(b[4..])!=(uint)(b.Length-8)||
           !b.Slice(8,8).SequenceEqual("WAVEfmt "u8)||BinaryPrimitives.ReadUInt32LittleEndian(b[16..])!=16||
           BinaryPrimitives.ReadUInt16LittleEndian(b[20..])!=1||BinaryPrimitives.ReadUInt16LittleEndian(b[22..])!=1||
           BinaryPrimitives.ReadUInt16LittleEndian(b[32..])!=2||BinaryPrimitives.ReadUInt16LittleEndian(b[34..])!=16||
           !b.Slice(36,4).SequenceEqual("data"u8)||BinaryPrimitives.ReadUInt32LittleEndian(b[40..])!=(uint)(b.Length-44))
            throw new InvalidDataException("Invalid generated speech WAV.");
        int rate=BinaryPrimitives.ReadInt32LittleEndian(b[24..]);
        if(rate is <8000 or >48000||BinaryPrimitives.ReadInt32LittleEndian(b[28..])!=rate*2||b.Length-44>120*rate*2)
            throw new InvalidDataException("Invalid generated speech rate or duration.");
        return rate;
    }
    internal static BitmapSource DecodeImage(byte[] bytes,bool thumbnail=false)
    {
        using var stream=new MemoryStream(bytes,writable:false);
        var decoder=BitmapDecoder.Create(stream,BitmapCreateOptions.DelayCreation,BitmapCacheOption.None);
        if(decoder is not PngBitmapDecoder||decoder.Frames.Count!=1)throw new InvalidDataException("Invalid retained PNG.");
        var frame=decoder.Frames[0];
        int w=frame.PixelWidth,h=frame.PixelHeight;
        if(w<=0||h<=0||(long)w*h>OcrImage.MaximumPixels)throw new InvalidDataException("Image bounds.");
        stream.Position=0;
        var image=new BitmapImage();
        image.BeginInit();
        if(thumbnail){
            // Constrain the longer axis, including very tall screenshots.
            if(w*140L>=h*240L)image.DecodePixelWidth=Math.Min(w,240);
            else image.DecodePixelHeight=Math.Min(h,140);
        }
        image.CacheOption=BitmapCacheOption.OnLoad;
        image.StreamSource=stream;
        image.EndInit();image.Freeze();
        return image;
    }

    internal static byte[] Image(OcrImage image)
    {
        image.Validate();
        var bitmap=BitmapSource.Create(image.Width,image.Height,96,96,PixelFormats.Bgra32,null,image.Bgra,image.Width*4);bitmap.Freeze();
        return Image(bitmap);
    }
    internal static byte[] Image(BitmapSource bitmap)
    {
        if(bitmap.PixelWidth<1||bitmap.PixelHeight<1||(long)bitmap.PixelWidth*bitmap.PixelHeight>OcrImage.MaximumPixels)throw new InvalidDataException("Image history bounds.");
        using var buffer=new MemoryStream();var encoder=new PngBitmapEncoder();encoder.Frames.Add(BitmapFrame.Create(bitmap));encoder.Save(buffer);
        if(buffer.Length>32L*1024*1024)throw new InvalidDataException("Image history bounds.");
        return buffer.ToArray();
    }
}
