using System.Buffers.Binary;
using System.Runtime.InteropServices;

namespace Kat.Core;

/// <summary>Local explicit file import. Media Foundation receives bytes only, never URL/filename.</summary>
public static class AudioFileInput
{
    private const int MaxInput = 64 * 1024 * 1024;
    private const string Dll = "KatWhisperRuntime";
    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    [return: MarshalAs(UnmanagedType.I1)]
    private delegate bool Abort(nint user);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]
    private static extern int kat_media_decode([In] byte[] bytes, int length, int format,
        Abort abort, nint user, out nint pcm, out int count);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]
    private static extern void kat_media_release(nint pcm);

    public static async Task<float[]> ReadAsync(string path, CancellationToken token)
    {
        token.ThrowIfCancellationRequested();
        // Reject URIs, UNC, mapped network drives, devices and reparse components
        // before opening; user can copy an explicitly chosen file to local storage.
        if (path.Length < 3 || !char.IsAsciiLetter(path[0]) || path[1] != ':' ||
            path[2] is not ('\\' or '/') || !Path.IsPathFullyQualified(path))
            throw new InvalidDataException("Choose a local audio file, not a URI or network share.");
        path = Path.GetFullPath(path);
        string root = Path.GetPathRoot(path)!;
        if (new DriveInfo(root).DriveType is not (DriveType.Fixed or DriveType.Removable or DriveType.CDRom))
            throw new InvalidDataException("Choose local storage.");
        for (string? item = path; item != null && item != root; item = Path.GetDirectoryName(item))
            if ((File.GetAttributes(item) & FileAttributes.ReparsePoint) != 0)
                throw new InvalidDataException("Reparse or cloud file paths are not supported. Choose a local copy.");
        int format = Path.GetExtension(path).ToLowerInvariant() switch {
            ".wav" => 1, ".mp3" => 2, ".m4a" => 3,
            _ => throw new InvalidDataException("Supported audio: WAV, MP3 and M4A.")
        };
        await using var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read, 65536, true);
        if (file.Length < 12 || file.Length > MaxInput) throw new InvalidDataException("Maximum audio file size is 64 MiB.");
        byte[] bytes = new byte[checked((int)file.Length)];
        await file.ReadExactlyAsync(bytes, token);
        if (format == 1) {
            ValidateWaveContainer(bytes);
            // Keep the accepted PCM16/16k route byte-exact. Only other valid WAV
            // formats use the operating-system resampling path.
            try { return WaveInput.Parse(bytes); }
            catch (InvalidDataException) {}
        } else if (format == 2) {
            if (!bytes.AsSpan(0,3).SequenceEqual("ID3"u8) &&
                !(bytes[0] == 0xff && (bytes[1] & 0xe0) == 0xe0))
                throw new InvalidDataException("Invalid MP3 signature.");
        } else ValidateM4a(bytes);
        token.ThrowIfCancellationRequested();
        return await Task.Run(() => Decode(bytes, format, token), token);
    }

    // Bundled public voice samples only: decode bounded verified in-memory
    // M4A, never a path, remote URL or personal recording.
    public static Task<float[]> DecodeBundledM4aAsync(byte[] bytes,CancellationToken token)
    {
        token.ThrowIfCancellationRequested();
        if(bytes.Length is <12 or >1048576)throw new InvalidDataException("Voice sample bounds.");
        ValidateM4a(bytes);
        return Task.Run(()=>Decode(bytes,3,token),token);
    }

    private static float[] Decode(byte[] bytes, int format, CancellationToken token)
    {
        Abort abort = _ => token.IsCancellationRequested;
        nint output = 0;
        try {
            int status = kat_media_decode(bytes, bytes.Length, format, abort, 0, out output, out int count);
            GC.KeepAlive(abort);
            token.ThrowIfCancellationRequested();
            if (status != 0 || output == 0 || count <= 0 || count > WaveInput.MaximumSamples)
                throw new InvalidDataException("Unsupported or damaged audio, or decoded duration exceeds 2 minutes.");
            float[] result = new float[count];
            Marshal.Copy(output, result, 0, count);
            if (result.Any(v => !float.IsFinite(v) || v < -1 || v > 1))
                throw new InvalidDataException("Invalid decoded audio.");
            return result;
        } finally { if (output != 0) kat_media_release(output); }
    }

    private static void ValidateWaveContainer(ReadOnlySpan<byte> bytes)
    {
        if (bytes.Length < 44 || !bytes[..4].SequenceEqual("RIFF"u8) ||
            !bytes.Slice(8,4).SequenceEqual("WAVE"u8) ||
            BinaryPrimitives.ReadUInt32LittleEndian(bytes.Slice(4,4)) != bytes.Length-8)
            throw new InvalidDataException("Invalid WAV container.");
        int formatCount=0, dataCount=0;
        for (int p=12;p<bytes.Length;) {
            if (bytes.Length-p<8) throw new InvalidDataException("Truncated WAV chunk.");
            uint n=BinaryPrimitives.ReadUInt32LittleEndian(bytes.Slice(p+4,4));
            if (n>bytes.Length-p-8) throw new InvalidDataException("Truncated WAV chunk.");
            var id=bytes.Slice(p,4); var payload=bytes.Slice(p+8,(int)n);
            if (id.SequenceEqual("fmt "u8)) {
                if (++formatCount != 1 || n<16) throw new InvalidDataException("Invalid WAV format.");
                uint channels=BinaryPrimitives.ReadUInt16LittleEndian(payload.Slice(2));
                uint rate=BinaryPrimitives.ReadUInt32LittleEndian(payload.Slice(4));
                if (channels is <1 or >8 || rate is <8000 or >192000) throw new InvalidDataException("Unsupported WAV audio format.");
            } else if (id.SequenceEqual("data"u8)) {
                if (++dataCount != 1 || n==0) throw new InvalidDataException("Invalid WAV data.");
            }
            p=checked(p+8+(int)n+((int)n&1));
            if (p>bytes.Length) throw new InvalidDataException("Missing WAV padding.");
        }
        if (formatCount!=1 || dataCount!=1) throw new InvalidDataException("Missing WAV format/data.");
    }

    // M4A must be a self-contained ISO base media file. Check each declared
    // track's standard data references before giving bytes to Media Foundation.
    // External-reference MOV/MP4, fragments and malformed boxes are rejected.
    private static void ValidateM4a(ReadOnlySpan<byte> bytes)
    {
        int ftyp=0, moov=0, mdat=0, tracks=0;
        for (int p=0;p<bytes.Length;) {
            var box=Box(bytes,ref p,out uint tag);
            if (tag==Tag("ftyp"u8)) { if (++ftyp!=1 || box.Length<8) throw new InvalidDataException("Invalid M4A file type."); }
            else if (tag==Tag("mdat"u8)) { if (++mdat!=1 || box.Length==0) throw new InvalidDataException("Unsupported M4A data layout."); }
            else if (tag==Tag("moof"u8)) throw new InvalidDataException("Fragmented M4A not supported.");
            else if (tag==Tag("moov"u8)) {
                if (++moov!=1) throw new InvalidDataException("Invalid M4A movie box.");
                for (int q=0;q<box.Length;) {
                    var track=Box(box,ref q,out uint type);
                    if (type!=Tag("trak"u8)) continue;
                    ++tracks;
                    var mdia=FindUnique(track,Tag("mdia"u8)); var minf=FindUnique(mdia,Tag("minf"u8));
                    var dinf=FindUnique(minf,Tag("dinf"u8)); var dref=FindUnique(dinf,Tag("dref"u8));
                    if (dref.Length<8 || BinaryPrimitives.ReadUInt32BigEndian(dref[..4])!=0)
                        throw new InvalidDataException("Invalid M4A data references.");
                    uint entries=BinaryPrimitives.ReadUInt32BigEndian(dref.Slice(4,4));
                    if (entries is <1 or >16) throw new InvalidDataException("Invalid M4A data-reference count.");
                    int k=8;
                    for (int i=0;i<entries;++i) {
                        var entry=Box(dref,ref k,out uint kind);
                        if (kind!=Tag("url "u8) || entry.Length!=4 ||
                            BinaryPrimitives.ReadUInt32BigEndian(entry)!=1)
                            throw new InvalidDataException("External M4A data references are not supported.");
                    }
                    if (k!=dref.Length) throw new InvalidDataException("Invalid M4A data-reference size.");
                }
            }
        }
        if (ftyp!=1 || moov!=1 || mdat!=1 || tracks!=1)
            throw new InvalidDataException("Use a self-contained single-track M4A file.");
    }
    private static uint Tag(ReadOnlySpan<byte> b) => BinaryPrimitives.ReadUInt32BigEndian(b);
    private static ReadOnlySpan<byte> FindUnique(ReadOnlySpan<byte> source, uint type)
    {
        ReadOnlySpan<byte> found=default;
        for (int p=0;p<source.Length;) {
            var box=Box(source,ref p,out uint tag);
            if (tag!=type) continue;
            if (!found.IsEmpty || box.IsEmpty) throw new InvalidDataException("Invalid M4A box.");
            found=box;
        }
        if (found.IsEmpty) throw new InvalidDataException("Missing M4A data reference.");
        return found;
    }
    private static ReadOnlySpan<byte> Box(ReadOnlySpan<byte> source, scoped ref int p, out uint tag)
    {
        if (source.Length-p<8) throw new InvalidDataException("Truncated M4A box.");
        uint n=Tag(source.Slice(p,4)); tag=Tag(source.Slice(p+4,4));
        int header=8; ulong size=n;
        if (n==1) {
            if (source.Length-p<16) throw new InvalidDataException("Truncated M4A extended box.");
            header=16; size=BinaryPrimitives.ReadUInt64BigEndian(source.Slice(p+8,8));
        }
        if (size<(uint)header || size>(uint)(source.Length-p)) throw new InvalidDataException("Invalid M4A box size.");
        var payload=source.Slice(p+header,checked((int)size-header)); p+=checked((int)size);
        return payload;
    }
}
