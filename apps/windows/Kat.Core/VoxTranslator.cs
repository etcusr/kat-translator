using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;

namespace Kat.Core;

public sealed class VoxTranslator : IDisposable
{
    private const string Dll = "KatVoxRuntime";
    private readonly object gate = new();
    private readonly SemaphoreSlim operation = new(1, 1);
    private nint context;
    private bool disposed;
    public bool IsLoaded{get{lock(gate)return context!=0;}}

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    [return: MarshalAs(UnmanagedType.I1)]
    private delegate bool Prefix(nint utf8, nint user);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]
    private static extern nint kat_vox_load([MarshalAs(UnmanagedType.LPUTF8Str)] string path, int gpu);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]
    private static extern void kat_vox_free(nint context);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]
    private static extern void kat_vox_cancel(nint context);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]
    private static extern nint kat_vox_version();
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]
    private static extern void kat_vox_release_buffer(nint buffer);
    [DllImport(Dll, CallingConvention = CallingConvention.Cdecl, ExactSpelling = true)]
    private static extern int kat_vox_translate_stream(nint context,
        [MarshalAs(UnmanagedType.LPUTF8Str)] string text,
        [MarshalAs(UnmanagedType.LPUTF8Str)] string from,
        [MarshalAs(UnmanagedType.LPUTF8Str)] string to,
        out nint buffer, out double first, Prefix callback, nint user);

    public async Task LoadAsync(string model, CancellationToken token)
    {
        await operation.WaitAsync(token);
        try {
            ObjectDisposedException.ThrowIf(disposed, this);
            if (context != 0) return;
            await VoxPackage.VerifyAsync(model, token);
            await Task.Run(() => {
                if (Marshal.PtrToStringUTF8(kat_vox_version()) != "0.1.3")
                    throw new InvalidOperationException("Unexpected Vox runtime version.");
                nint ctx = kat_vox_load(model, 0);
                if (ctx == 0) throw new InvalidOperationException("Local model could not be loaded.");
                // Native loading cannot be interrupted. If cancellation
                // arrived while it ran, release the new context before
                // publishing it; never retain an unintended warm allocation.
                if(token.IsCancellationRequested){kat_vox_free(ctx);token.ThrowIfCancellationRequested();}
                lock (gate) { context = ctx; }
            }, token);
        }
        finally { operation.Release(); }
    }

    public async Task UnloadAsync()
    {
        await operation.WaitAsync();
        try{nint old;lock(gate){old=context;context=0;}if(old!=0)await Task.Run(()=>kat_vox_free(old));}
        finally{operation.Release();}
    }

    public void Cancel() { lock (gate) { if (context != 0) kat_vox_cancel(context); } }

    public async Task<string> TranslateAsync(string input, string from, string to, Action<string> draft, CancellationToken token)
    {
        if (!VoxPackage.Supports(from) || !VoxPackage.Supports(to))
            throw new ArgumentException("Language unsupported by installed model.");
        if (input.Contains('\0') || string.IsNullOrWhiteSpace(input) || input.Length > 100_000)
            throw new ArgumentException("Enter nonempty text (up to 100,000 characters).");
        await operation.WaitAsync(token);
        try {
            ObjectDisposedException.ThrowIf(disposed, this);
            if (context == 0) throw new InvalidOperationException("Import the local model first.");
            if (from == to) return input;
            using var cancel = token.Register(Cancel);
            return await Task.Run(() => Translate(input, from, to, draft, token), token);
        }
        finally { operation.Release(); }
    }

    private string Translate(string input, string from, string to, Action<string> draft, CancellationToken token)
    {
        var complete = new StringBuilder();
        // Preserve exact structural whitespace between paragraphs. Native status
        // 5 means either input or output cap; retry smaller natural units, never truncate.
        foreach (var piece in Regex.Split(input, @"(\r?\n[\t ]*\r?\n(?:[\t ]*\r?\n)*)"))
        {
            token.ThrowIfCancellationRequested();
            if (string.IsNullOrWhiteSpace(piece)) { complete.Append(piece); continue; }
            TranslatePiece(piece, from, to, complete, draft, token);
        }
        token.ThrowIfCancellationRequested();
        return complete.ToString();
    }

    private void TranslatePiece(string text, string from, string to, StringBuilder complete, Action<string> draft, CancellationToken token)
    {
        token.ThrowIfCancellationRequested();
        string committed = complete.ToString();
        long lastUpdate = 0;
        Prefix callback = (p, _) => {
            if (token.IsCancellationRequested) return false;
            try {
                long now = Environment.TickCount64;
                if (now - lastUpdate >= 80) {
                    var prefix = ReadUtf8(p);
                    if (prefix != null) draft(committed + prefix);
                    lastUpdate = now;
                }
                return true;
            } catch { return false; }
        };
        nint buffer = 0;
        try {
            int status = kat_vox_translate_stream(context, text, from, to, out buffer, out _, callback, 0);
            GC.KeepAlive(callback);
            token.ThrowIfCancellationRequested();
            if (status == 5) {
                var parts = Split(text);
                if (parts == null) throw new InvalidOperationException("Text exceeds the model limit; nothing was saved.");
                draft(committed);
                TranslatePiece(parts.Value.left, from, to, complete, draft, token);
                complete.Append(parts.Value.separator);
                TranslatePiece(parts.Value.right, from, to, complete, draft, token);
                return;
            }
            if (status == 7) throw new OperationCanceledException(token);
            string? answer = buffer == 0 ? null : ReadUtf8(buffer);
            if (status != 0 || string.IsNullOrWhiteSpace(answer))
                throw new InvalidOperationException($"Local translation failed ({status}). No partial text saved.");
            complete.Append(answer);
            draft(complete.ToString());
        } finally { if (buffer != 0) kat_vox_release_buffer(buffer); }
    }

    public static (string left, string separator, string right)? Split(string text)
    {
        // Split only at sentence/word boundaries; never cut surrogate pairs,
        // numbers, words or arbitrary UTF-16 indices just to force a result.
        var candidates = Regex.Matches(text, @"[.!?;]\s+|[。！？；](?:\s+|(?=\S))|\s+")
            .Cast<Match>().Where(m => m.Index > 0 && m.Index + m.Length < text.Length)
            .OrderBy(m => Math.Abs(m.Index - text.Length / 2))
            .ToArray();
        if (candidates.Length == 0) return null;
        var marker = candidates[0];
        int cut = marker.Index;
        if (!char.IsWhiteSpace(text[cut])) cut++;
        string left = text[..cut].TrimEnd(), right = text[cut..].TrimStart();
        if (left.Length == 0 || right.Length == 0) return null;
        string separator = text[cut..].Length != right.Length ? text[cut..(text.Length-right.Length)] : "";
        return (left, separator, right);
    }

    private static string? ReadUtf8(nint pointer)
    {
        if (pointer == 0) return null;
        const int limit = 1 << 20;
        int length = 0;
        while (length < limit && Marshal.ReadByte(pointer, length) != 0) length++;
        if (length == limit) throw new InvalidDataException("Native result exceeded UTF-8 limit.");
        var bytes = new byte[length];
        Marshal.Copy(pointer, bytes, 0, length);
        return new UTF8Encoding(false, true).GetString(bytes);
    }

    public void Dispose()
    {
        // Do not free a native context during a running operation.
        Cancel();
        operation.Wait();
        try { lock (gate) { disposed = true; if (context != 0) { kat_vox_free(context); context = 0; } } }
        finally { operation.Release(); }
    }
}
