using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;

namespace Kat.Core;

public sealed class VoxTranslator : IDisposable
{
    private const string Dll = "KatVoxRuntime";
    private static readonly UTF8Encoding StrictUtf8 = new(false, true);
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
        _ = StrictUtf8.GetByteCount(input);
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
        bool pending=false;
        var pieces=Paragraphs(input);
        var repeats=RepeatedParagraphs.Plan(pieces);
        foreach (var piece in pieces)
        {
            token.ThrowIfCancellationRequested();
            pending=Verbatim(piece);
            if (pending) { complete.Append(piece); continue; }
            if(repeats?.Append(piece,complete)==true){pending=true;continue;}
            int start=complete.Length;
            TranslatePiece(piece, from, to, complete, draft, token);
            repeats?.Remember(piece,complete,start);
        }
        token.ThrowIfCancellationRequested();
        string result = complete.ToString();
        if (pending) draft(result);
        token.ThrowIfCancellationRequested();
        return result;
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
                Retry(parts.Value.left);
                complete.Append(OutputSeparator(parts.Value.separator, to));
                Retry(parts.Value.right);
                return;

                // A failed long paragraph can split into prose and an isolated
                // address or number. Keep the same data policy at every depth.
                void Retry(string part)
                {
                    token.ThrowIfCancellationRequested();
                    if(Verbatim(part)){complete.Append(part);draft(complete.ToString());}
                    else TranslatePiece(part,from,to,complete,draft,token);
                }
            }
            if (status == 7) throw new OperationCanceledException(token);
            string? answer = buffer == 0 ? null : ReadUtf8(buffer);
            if (status != 0 || string.IsNullOrWhiteSpace(answer))
                throw new InvalidOperationException($"Local translation failed ({status}). No partial text saved.");
            complete.Append(answer.Trim());
            draft(complete.ToString());
        } finally { if (buffer != 0) kat_vox_release_buffer(buffer); }
    }

    // Only complete pieces made entirely of data. Leave inline expressions
    // in context, including CJK text immediately following a link.
    private static readonly Regex Address=new(
        @"\A[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}\z",RegexOptions.NonBacktracking);
    private static bool Literal(ReadOnlySpan<char> piece)
    {
        bool letters=false;
        foreach(var rune in piece.EnumerateRunes())
            if(Rune.IsLetter(rune)){letters=true;break;}
        if(!letters)return true;
        if(piece.Contains('@')&&Address.IsMatch(piece))return true;
        if(!piece.StartsWith("https://",StringComparison.OrdinalIgnoreCase)&&
           !piece.StartsWith("http://",StringComparison.OrdinalIgnoreCase))return false;
        foreach(char c in piece)if(c is <=' ' or >='\x7f')return false;
        return Uri.IsWellFormedUriString(piece.ToString(),UriKind.Absolute);
    }

    internal static bool Verbatim(string piece)
    {
        // A single line break deliberately keeps neighbouring prose together.
        // Lists containing only links, e-mail addresses and numeric data do
        // not need inference, even if separated by tabs or a single newline.
        for(int i=0;i<piece.Length;)
        {
            while(i<piece.Length&&char.IsWhiteSpace(piece[i]))i++;
            int begin=i;
            while(i<piece.Length&&!char.IsWhiteSpace(piece[i]))i++;
            if(i>begin&&!Literal(piece.AsSpan(begin,i-begin)))return false;
        }
        return true;
    }

    // Both engines keep paragraph whitespace out of the model. A lone CRLF
    // counts as one line break, even if the regex has to backtrack.
    private const string LineBreak = @"(?:\r\n|\r(?!\n)|[\n\u0085\u2028\u2029])";
    private static readonly Regex ParagraphBreak = new(
        LineBreak + @"(?:[\t\p{Zs}]*" + LineBreak + @")+|\u2029");

    internal static string[] Paragraphs(string input)
    {
        var parts = new List<string>();
        int start = 0, pending = 0;
        foreach (var gap in ParagraphBreak.EnumerateMatches(input))
        {
            AddText(start, gap.Index);
            start = gap.Index + gap.Length;
        }
        AddText(start, input.Length);
        if (pending < input.Length) parts.Add(input[pending..]);
        return parts.ToArray();

        // Keep indentation and trailing whitespace with the separator. A
        // model may trim them. Single line breaks inside a paragraph stay
        // in context rather than forcing an inference for each short line.
        void AddText(int begin, int end)
        {
            while (begin < end && char.IsWhiteSpace(input[begin])) begin++;
            while (end > begin && char.IsWhiteSpace(input[end - 1])) end--;
            if (begin == end) return;
            if (pending < begin) parts.Add(input[pending..begin]);
            parts.Add(input[begin..end]);
            pending = end;
        }
    }

    // CJK source sentences may have no intervening whitespace. Keep the
    // source cut lossless, but don't run translated English/Russian together.
    internal static string OutputSeparator(string separator, string target) =>
        separator.Length == 0 && target is not ("zh" or "yue" or "ja") ? " " : separator;

    private const string Closing = @"[""'\p{Pe}\p{Pf}]*";
    private static readonly Regex Boundary = new(
        @"[.!?;…؟؛]" + Closing + @"\s+|[。！？；｡।॥။][。！？；｡।॥။!?…]*" + Closing + @"\s*|[，、]" + Closing + @"\s*|\s+");

    private static bool BeforeName(string text, int dot, int next)
    {
        if (!char.IsUpper(text[next])) return false;
        int begin = dot;
        while (begin > 0 && char.IsLetter(text[begin - 1])) begin--;
        var word = text.AsSpan(begin, dot - begin);
        // Initials and dotted acronyms (А. С. Петров, U.S. Embassy),
        // plus short titles that introduce a name.
        return word.Length == 1 && char.IsUpper(word[0]) ||
            word is "Dr" or "Mr" or "Mrs" or "Ms" or "Prof";
    }

    private static bool GroupsThousands(string text, int cut, int end)
    {
        // A single spacing character between a 1–3 digit group and exactly
        // three digits. Leave lists of years, counters and tabular rows splittable.
        if (end != cut + 1 || text[cut] is not (' ' or '\u00a0' or '\u2009' or '\u202f') ||
            end + 3 > text.Length || !char.IsDigit(text[cut - 1])) return false;
        int start = cut - 1;
        while (start > 0 && cut - start < 4 && char.IsDigit(text[start - 1])) start--;
        return cut - start <= 3 && char.IsDigit(text[end]) && char.IsDigit(text[end + 1]) &&
            char.IsDigit(text[end + 2]) && (end + 3 == text.Length || !char.IsDigit(text[end + 3]));
    }

    private static bool CurrencyCode(ReadOnlySpan<char> token) =>
        token is "USD" or "EUR" or "GBP" or "RUB" or "CNY" or "JPY" or "CHF" or "CAD" or
            "AUD" or "INR" or "KRW" or "TRY" or "AED" or "KZT" or "BYN" or "UAH";

    private static bool AmountBoundary(string text,int cut,int end,ref bool hasCurrency)
    {
        // Only ordinary inline spacing. A tab or line break may be a column
        // boundary and is still a valid cut. Keep the lookaround bounded.
        if(end!=cut+1||text[cut] is not (' ' or '\u00a0' or '\u2009' or '\u202f'))return false;
        char prior=text[cut-1],next=text[end];
        if(char.IsDigit(next)){
            if(prior is '+' or '-' or '−' or '＋' or '－' or '±' or '№')return true;
            if(hasCurrency)return false;
            hasCurrency=char.GetUnicodeCategory(prior)==System.Globalization.UnicodeCategory.CurrencySymbol||
                cut>=3&&CurrencyCode(text.AsSpan(cut-3,3))&&(cut==3||!char.IsLetterOrDigit(text[cut-4]));
            return hasCurrency;
        }
        if(!char.IsDigit(prior))return false;
        if(next is '%' or '‰' or '％' or '°' or '℃' or '℉')return true;
        int stop=end;
        while(stop<text.Length&&stop-end<8&&(char.IsLetterOrDigit(text[stop])||text[stop] is '/' or '·' or '²' or '³'))stop++;
        var unit=text.AsSpan(end,stop-end);
        if(CurrencyCode(unit)||char.GetUnicodeCategory(next)==System.Globalization.UnicodeCategory.CurrencySymbol)
        {
            if(hasCurrency)return false;
            hasCurrency=true;
            return true;
        }
        return unit is "руб" or "кг" or "г" or "мг" or "км" or "м" or "см" or
            "мм" or "л" or "мл" or "м²" or "м³" or "км/ч" or "кВт" or "кВт·ч" or "МБ" or "ГБ" or
            "kg" or "g" or "mg" or "km" or "m" or "cm" or "mm" or "L" or "ml" or "m²" or "m³" or
            "km/h" or "mph" or "kW" or "kWh" or "MB" or "GB" or "MiB" or "GiB";
    }

    public static (string left, string separator, string right)? Split(string text)
    {
        // Prefer a nearby sentence or line boundary over a word break. A
        // bounded preference keeps a distant full stop from skewing recursion.
        // Scan once without retaining and sorting every possible cut.
        int best = int.MaxValue, left = 0, right = 0;
        // Keep one currency per amount, whether prefixed or suffixed.
        // Otherwise "USD 1 USD 2" and "1 € 2 €" become indivisible lists.
        bool hasCurrency=false;
        foreach (var match in Boundary.EnumerateMatches(text))
        {
            int end = match.Index + match.Length;
            if (match.Index == 0 || end == text.Length) continue;
            var marker = text.AsSpan(match.Index, match.Length);
            int punctuation = marker.TrimEnd().Length;
            int cut = match.Index + punctuation;
            bool line = marker.ContainsAny("\r\n\u0085\u2028\u2029");
            if (punctuation == 0 && (GroupsThousands(text,cut,end)||AmountBoundary(text,cut,end,ref hasCurrency))) continue;
            hasCurrency=false;
            if (!line && punctuation == 1 && marker[0] == '.' && BeforeName(text, match.Index, end)) continue;
            bool clause = marker[0] is '，' or '、';
            if (clause && punctuation == 1 && cut == end &&
                char.IsDigit(text[match.Index - 1]) && char.IsDigit(text[end])) continue;
            // A full-width comma is a last resort for continuous CJK text.
            int penalty = line ? 0 : clause ? text.Length : punctuation != 0 ? 0 : text.Length / 4;
            int score = Math.Abs(cut - text.Length / 2) + penalty;
            if (score >= best) continue;
            best = score;
            left = cut;
            right = end;
        }
        return left == 0 ? null : (text[..left], text[left..right], text[right..]);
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
        return StrictUtf8.GetString(bytes);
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
