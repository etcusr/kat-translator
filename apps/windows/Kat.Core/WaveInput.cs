using System.Buffers.Binary;

namespace Kat.Core;

/// <summary>First slice: only explicitly selected local PCM16 mono 16 kHz WAV, <=120 seconds.
/// Reject unsupported/overlong/truncated files rather than guessing or silently trimming.</summary>
public static class WaveInput
{
    public const int MaximumSamples = 120 * 16_000;
    private const int MaximumBytes = MaximumSamples * 2 + 65536;
    public static async Task<float[]> ReadAsync(string path, CancellationToken token)
    {
        await using var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read, 65536, true);
        if (file.Length < 44 || file.Length > MaximumBytes) throw new InvalidDataException("WAV length is outside supported range.");
        byte[] bytes = new byte[checked((int)file.Length)];
        await file.ReadExactlyAsync(bytes, token);
        return Parse(bytes);
    }

    public static float[] Parse(ReadOnlySpan<byte> bytes)
    {
        if (bytes.Length < 44 || bytes.Length > MaximumBytes ||
            !bytes[..4].SequenceEqual("RIFF"u8) || !bytes.Slice(8,4).SequenceEqual("WAVE"u8) ||
            BinaryPrimitives.ReadUInt32LittleEndian(bytes.Slice(4,4)) != bytes.Length - 8)
            throw new InvalidDataException("Invalid WAV container.");
        bool haveFormat = false;
        int dataOffset = -1, dataSize = 0;
        int offset = 12;
        while (offset != bytes.Length)
        {
            if (bytes.Length - offset < 8) throw new InvalidDataException("Truncated WAV chunk.");
            uint length = BinaryPrimitives.ReadUInt32LittleEndian(bytes.Slice(offset + 4,4));
            if (length > bytes.Length - offset - 8) throw new InvalidDataException("Truncated WAV chunk.");
            ReadOnlySpan<byte> tag = bytes.Slice(offset,4);
            var contents = bytes.Slice(offset+8,(int)length);
            if (tag.SequenceEqual("fmt "u8))
            {
                if (haveFormat || contents.Length < 16 ||
                    BinaryPrimitives.ReadUInt16LittleEndian(contents) != 1 ||
                    BinaryPrimitives.ReadUInt16LittleEndian(contents.Slice(2)) != 1 ||
                    BinaryPrimitives.ReadUInt32LittleEndian(contents.Slice(4)) != 16000 ||
                    BinaryPrimitives.ReadUInt32LittleEndian(contents.Slice(8)) != 32000 ||
                    BinaryPrimitives.ReadUInt16LittleEndian(contents.Slice(12)) != 2 ||
                    BinaryPrimitives.ReadUInt16LittleEndian(contents.Slice(14)) != 16)
                    throw new InvalidDataException("Use mono 16-bit PCM WAV at 16 kHz.");
                haveFormat = true;
            }
            else if (tag.SequenceEqual("data"u8))
            {
                if (dataOffset != -1 || length == 0 || (length & 1) != 0 || length > MaximumSamples * 2)
                    throw new InvalidDataException("Unsupported WAV audio length.");
                dataOffset = offset+8;
                dataSize = (int)length;
            }
            offset = checked(offset + 8 + (int)length + ((int)length & 1));
            if (offset > bytes.Length) throw new InvalidDataException("Missing WAV padding.");
        }
        if (!haveFormat || dataOffset < 0) throw new InvalidDataException("Missing WAV audio format/data.");
        var result = new float[dataSize/2];
        for (int i=0; i<result.Length; ++i)
            result[i] = BinaryPrimitives.ReadInt16LittleEndian(bytes.Slice(dataOffset+2*i,2)) / 32768f;
        return result;
    }
}
