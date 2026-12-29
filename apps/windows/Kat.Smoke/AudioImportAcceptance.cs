using Kat.Core;
using System.Buffers.Binary;

internal static class AudioImportAcceptance
{
    // Build ordinary and extensible PCM/IEEE test files without a microphone,
    // a real recording, or a call to a native codec.
    private static byte[] Wave(int size, int bits = 16, int channels = 1, int rate = 16000,
        int format = 1, bool extensible = false, int junk = 0)
    {
        int fmt = extensible ? 40 : 16;
        int data = 20 + fmt + (junk == 0 ? 0 : 8 + junk + (junk & 1));
        var b = new byte[data + 8 + size + (size & 1)];
        void Word(int at,int value)=>BinaryPrimitives.WriteUInt16LittleEndian(b.AsSpan(at),(ushort)value);
        void Number(int at,int value)=>BinaryPrimitives.WriteInt32LittleEndian(b.AsSpan(at),value);
        "RIFF"u8.CopyTo(b); Number(4,b.Length-8); "WAVEfmt "u8.CopyTo(b.AsSpan(8)); Number(16,fmt);
        Word(20,extensible ? 0xfffe : format); Word(22,channels); Number(24,rate);
        int align=channels*bits/8;
        Number(28,rate*align); Word(32,align); Word(34,bits);
        if (extensible) {
            Word(36,22); Word(38,bits);
            new Guid($"{format:X8}-0000-0010-8000-00aa00389b71").TryWriteBytes(b.AsSpan(44,16));
        }
        if (junk!=0) { "JUNK"u8.CopyTo(b.AsSpan(20+fmt)); Number(24+fmt,junk); }
        "data"u8.CopyTo(b.AsSpan(data)); Number(data+4,size);
        return b;
    }

    private sealed class CancelStream(byte[] bytes,CancellationTokenSource cancellation) : MemoryStream(bytes)
    {
        public override int Read(Span<byte> buffer)
        {
            int read=base.Read(buffer);
            if(Position>4096)cancellation.Cancel();
            return read;
        }
    }

    internal static async Task RunAsync()
    {
        using var cancel = new CancellationTokenSource();
        var root=Directory.CreateTempSubdirectory("kat-audio-import-");
        try {
            string path=Path.Combine(root.FullName,"test.wav");
            async Task Reject(byte[] data,string? expected=null)
            {
                await File.WriteAllBytesAsync(path,data);
                try { await AudioFileInput.ReadAsync(path,default); }
                catch(InvalidDataException e) when(expected==null||expected==e.Message) { return; }
                throw new Exception("Invalid WAV accepted.");
            }
            foreach(int count in new[]{1,4095,4096,4097,32769}) {
                var data=Wave(2*count,junk:7);
                var expected=new float[count];
                int start=data.Length-count*2;
                for(int i=0;i<count;i++){
                    short sample=i==count-1?short.MinValue:(short)(32767-i);
                    BinaryPrimitives.WriteInt16LittleEndian(data.AsSpan(start+2*i),sample);
                    expected[i]=sample/32768f;
                }
                await File.WriteAllBytesAsync(path,data);
                if(!WaveInput.Parse(data).SequenceEqual(expected) ||
                    !(await WaveInput.ReadAsync(path,default)).SequenceEqual(expected) ||
                    !(await AudioFileInput.ReadAsync(path,default)).SequenceEqual(expected))
                    throw new Exception("PCM frame lost or changed.");
            }
            var extendedPcm=Wave(4,extensible:true);extendedPcm[^1]=0x40;
            await File.WriteAllBytesAsync(path,extendedPcm);
            if(!WaveInput.Parse(extendedPcm).SequenceEqual(new float[]{0,.5f})||
               !(await AudioFileInput.ReadAsync(path,default)).SequenceEqual(new float[]{0,.5f}))
                throw new Exception("Extensible PCM16 lost precision.");
            extendedPcm[38]=17;await Reject(extendedPcm,"Invalid WAV sample alignment.");
            var invalid=Wave(12);invalid[28]^=1;await Reject(invalid);
            invalid=Wave(12);invalid[32]=0;await Reject(invalid);
            await Reject(Wave(3)); // odd data even with legal RIFF padding
            await Reject(Wave(6,channels:2,rate:44100));
            await Reject(Wave(6,channels:2,extensible:true));
            await Reject(Wave(WaveInput.MaximumSamples*2+2));
            await Reject(Wave((8000*120+1)*2,rate:8000));
            foreach(bool extended in new[]{false,true}){
                invalid=Wave(8,32,format:3,extensible:extended);
                BinaryPrimitives.WriteSingleLittleEndian(invalid.AsSpan(invalid.Length-4),float.NaN);
                await Reject(invalid,"Invalid WAV floating-point sample.");
                invalid=Wave(16,64,format:3,extensible:extended);
                BinaryPrimitives.WriteDoubleLittleEndian(invalid.AsSpan(invalid.Length-8),double.NegativeInfinity);
                await Reject(invalid,"Invalid WAV floating-point sample.");
            }
            if(WaveInput.Inspect(null,Wave(12,channels:2,rate:44100),default).Direct)
                throw new Exception("Non-16k stereo bypassed system resampling.");

            var longest=Wave(2*WaveInput.MaximumSamples,junk:65537);
            longest[^1]=0x40;
            using var stream=new MemoryStream(longest,false);
            var info=WaveInput.Inspect(stream,default,default);
            long startBytes=GC.GetAllocatedBytesForCurrentThread();
            var samples=WaveInput.ReadPcm(stream,info,default);
            long allocated=GC.GetAllocatedBytesForCurrentThread()-startBytes;
            if(samples.Length!=WaveInput.MaximumSamples||samples[^1]!=.5f||allocated>samples.Length*4L+65536)
                throw new Exception("PCM maximum-duration or allocation regression.");
            await File.WriteAllBytesAsync(path,longest);
            if(!(await AudioFileInput.ReadAsync(path,default)).SequenceEqual(samples))
                throw new Exception("Large metadata changed PCM.");
            using var aborted=new CancelStream(longest,cancel);
            try { WaveInput.ReadPcm(aborted,info,cancel.Token);throw new Exception("Mid-stream cancellation ignored."); }
            catch(OperationCanceledException) when(cancel.IsCancellationRequested){}
            if(aborted.Position>=longest.Length)throw new Exception("Cancellation waited for the whole recording.");
            Console.WriteLine($"AUDIO_IMPORT_PASS frames={samples.Length} allocated_bytes={allocated} rejected=12 exact=6 cancel=ok");
        } finally { root.Delete(true); }
    }
}
