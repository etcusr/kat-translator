using System.Buffers.Binary;

namespace Kat.Core;

/// <summary>Exact PCM16 mono 16 kHz WAV, up to 120 seconds.</summary>
public static class WaveInput
{
    private const int MaximumSeconds = 120;
    public const int MaximumSamples = MaximumSeconds * 16_000;
    private const int MaximumBytes = MaximumSamples * 2 + 65536;

    public static Task<float[]> ReadAsync(string path, CancellationToken token) => Task.Run(() =>
    {
        using var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read, 65536);
        if (file.Length < 44 || file.Length > MaximumBytes) throw new InvalidDataException("WAV length is outside supported range.");
        return ReadPcm(file, Inspect(file, default, token), token);
    }, token);

    public static float[] Parse(ReadOnlySpan<byte> bytes)
    {
        if (bytes.Length < 44 || bytes.Length > MaximumBytes) throw new InvalidDataException("Invalid WAV container.");
        var info = Inspect(null, bytes, default);
        if (!info.Direct) throw new InvalidDataException("Use mono 16-bit PCM WAV at 16 kHz.");
        var samples = new float[info.Size / 2];
        ConvertPcm(bytes.Slice(info.Offset, info.Size), samples);
        return samples;
    }

    internal readonly record struct Layout(int Offset, int Size, bool Direct, int FloatBytes);

    // Probe the same chunks for both entry points. Invalid PCM must never
    // be retried as another codec. Skip metadata without buffering its payload.
    internal static Layout Inspect(Stream? file, ReadOnlySpan<byte> bytes, CancellationToken token)
    {
        token.ThrowIfCancellationRequested();
        int length = file == null ? bytes.Length : checked((int)file.Length);
        Span<byte> header = stackalloc byte[40];
        if (length < 44) throw new InvalidDataException("Invalid WAV container.");
        ReadAt(file, bytes, 0, header[..12]);
        if (!header[..4].SequenceEqual("RIFF"u8) || !header.Slice(8,4).SequenceEqual("WAVE"u8) ||
            BinaryPrimitives.ReadUInt32LittleEndian(header[4..]) != length - 8)
            throw new InvalidDataException("Invalid WAV container.");

        int offset = -1, size = 0, channels = 0, rate = 0, bits = 0, align = 0, format = 0;
        bool direct = false;
        for (int p = 12; p < length;)
        {
            token.ThrowIfCancellationRequested();
            if (length - p < 8) throw new InvalidDataException("Truncated WAV chunk.");
            ReadAt(file, bytes, p, header[..8]);
            uint count = BinaryPrimitives.ReadUInt32LittleEndian(header[4..]);
            if (count > length - p - 8) throw new InvalidDataException("Truncated WAV chunk.");
            int n = (int)count;
            if (header[..4].SequenceEqual("fmt "u8))
            {
                if (channels != 0 || n < 16) throw new InvalidDataException("Invalid WAV format.");
                ReadAt(file, bytes, p + 8, header[..Math.Min(n, header.Length)]);
                format = BinaryPrimitives.ReadUInt16LittleEndian(header);
                channels = BinaryPrimitives.ReadUInt16LittleEndian(header[2..]);
                uint hz = BinaryPrimitives.ReadUInt32LittleEndian(header[4..]);
                uint byteRate = BinaryPrimitives.ReadUInt32LittleEndian(header[8..]);
                align = BinaryPrimitives.ReadUInt16LittleEndian(header[12..]);
                bits = BinaryPrimitives.ReadUInt16LittleEndian(header[14..]);
                if (channels is < 1 or > 8 || hz is < 8000 or > 192000) throw new InvalidDataException("Unsupported WAV audio format.");
                rate = (int)hz;
                int validBits = bits;
                if (format == 0xfffe)
                {
                    int extra = n >= 18 ? BinaryPrimitives.ReadUInt16LittleEndian(header[16..]) : 0;
                    if (extra < 22 || extra > n - 18)
                        throw new InvalidDataException("Truncated extensible WAV format.");
                    validBits = BinaryPrimitives.ReadUInt16LittleEndian(header[18..]);
                    var subtype = new Guid(header[24..40]);
                    if (subtype == new Guid("00000001-0000-0010-8000-00aa00389b71")) format = 1;
                    if (subtype == new Guid("00000003-0000-0010-8000-00aa00389b71")) format = 3;
                }
                direct = format == 1 && channels == 1 && rate == 16000 && bits == 16 && validBits == 16;
                if ((format is 1 or 3) && (bits == 0 || validBits > bits || align != channels * ((bits + 7) / 8) ||
                    byteRate != rate * (long)align || format == 3 && bits is not (32 or 64)))
                    throw new InvalidDataException("Invalid WAV sample alignment.");
            }
            else if (header[..4].SequenceEqual("data"u8))
            {
                if (offset >= 0 || n == 0) throw new InvalidDataException("Invalid WAV data.");
                offset = p + 8;
                size = n;
            }
            p += 8 + n + (n & 1);
            if (p > length) throw new InvalidDataException("Missing WAV padding.");
        }
        if (channels == 0 || offset < 0) throw new InvalidDataException("Missing WAV audio format/data.");
        if ((format is 1 or 3) && (size % align != 0 || size / align > MaximumSeconds * rate))
            throw new InvalidDataException("Incomplete WAV frame or audio exceeds 2 minutes.");
        return new Layout(offset, size, direct, format == 3 ? bits / 8 : 0);
    }

    private static void ReadAt(Stream? file, ReadOnlySpan<byte> bytes, int position, Span<byte> destination)
    {
        if (file == null) bytes.Slice(position, destination.Length).CopyTo(destination);
        else
        {
            if (file.Position != position) file.Position = position;
            file.ReadExactly(destination);
        }
    }

    internal static float[] ReadPcm(Stream file, Layout info, CancellationToken token)
    {
        token.ThrowIfCancellationRequested();
        if (!info.Direct) throw new InvalidDataException("Use mono 16-bit PCM WAV at 16 kHz.");
        file.Position = info.Offset;
        var samples = new float[info.Size / 2];
        Span<byte> buffer = stackalloc byte[8192];
        for (int i = 0; i < samples.Length;)
        {
            token.ThrowIfCancellationRequested();
            int count = Math.Min(buffer.Length / 2, samples.Length - i);
            file.ReadExactly(buffer[..(2 * count)]);
            ConvertPcm(buffer[..(2 * count)], samples.AsSpan(i, count));
            i += count;
        }
        token.ThrowIfCancellationRequested();
        return samples;
    }

    private static void ConvertPcm(ReadOnlySpan<byte> bytes, Span<float> samples)
    {
        for (int i = 0; i < samples.Length; ++i)
            samples[i] = BinaryPrimitives.ReadInt16LittleEndian(bytes.Slice(2 * i, 2)) / 32768f;
    }
}
