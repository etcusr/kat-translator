using System.Runtime.InteropServices;

namespace Kat.Core;

// The workers read a length-prefixed stream of little-endian float32. Keep
// the capture buffer alive through the write instead of duplicating a clip as
// padded float[] and byte[]. Only the two padding regions contain new audio.
internal readonly struct RecognitionPcm
{
    private const int Padding=4800; // 300 ms at 16 kHz
    private static readonly byte[] Silence=new byte[Padding*sizeof(float)];
    private readonly float[] samples;
    private readonly bool lead,tail;
    internal bool Silent{get;}
    internal int Count=>samples.Length+(lead?Padding:0)+(tail?Padding:0);
    internal RecognitionPcm(float[] samples,CancellationToken cancel,bool tiny=false,bool compactEnglish=false)
    {
        if(samples.Length is <=0 or >WaveInput.MaximumSamples)throw new ArgumentException("Unsupported speech duration.");
        this.samples=samples;
        lead=tiny;
        tail=tiny&&compactEnglish&&samples.Length<=30*16000;
        bool nonzero=false;
        for(int i=0;i<samples.Length;i++){
            if((i&16383)==0)cancel.ThrowIfCancellationRequested();
            float s=samples[i];
            if(!float.IsFinite(s)||s is < -1 or > 1)throw new ArgumentException("Invalid speech samples.");
            nonzero|=s!=0;
        }
        Silent=!nonzero;
    }

    // Synchronous span writes run on the recognizer worker, never on WPF.
    // The operation's cancellation registration also closes a stalled pipe.
    internal void Write(Stream stream,CancellationToken cancel)
    {
        cancel.ThrowIfCancellationRequested();
        if(lead)stream.Write(Silence);
        var bytes=MemoryMarshal.AsBytes(samples.AsSpan());
        while(!bytes.IsEmpty){
            cancel.ThrowIfCancellationRequested();
            int size=Math.Min(64*1024,bytes.Length);
            stream.Write(bytes[..size]);
            bytes=bytes[size..];
        }
        cancel.ThrowIfCancellationRequested();
        if(tail)stream.Write(Silence);
    }
}
