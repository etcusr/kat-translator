using System.Runtime.InteropServices;
using System.Windows.Automation;

namespace Kat.Desktop;

// Explicit Alt+1 only. No global keyboard hook, clipboard read, ValuePattern,
// document-range fallback, screenshots, polling or telemetry.
internal static class FocusedSelection
{
    private const int MaximumCharacters = 100_000;
    private static readonly SemaphoreSlim reader = new(1, 1);

    [DllImport("user32.dll")]
    private static extern nint GetForegroundWindow();
    [DllImport("user32.dll")]
    private static extern uint GetWindowThreadProcessId(nint hwnd, out uint pid);

    public static async Task<string?> ReadAsync()
    {
        // Snapshot synchronously, before showing any Kat window.
        nint foreground = GetForegroundWindow();
        if (foreground == 0 || !reader.Wait(0)) return null;
        GetWindowThreadProcessId(foreground, out uint pid);
        if (pid == 0 || pid == Environment.ProcessId)
        {
            reader.Release();
            return null;
        }
        // UI Automation providers may block. Do not start another read while
        // a stalled provider owns the single reader; ignore late results.
        using var deadline = new CancellationTokenSource(TimeSpan.FromMilliseconds(900));
        var token = deadline.Token;
        var request = Task.Run(() =>
        {
            try { return Read(foreground, pid, token); }
            catch (Exception ex) when (ex is ElementNotAvailableException or COMException
                or UnauthorizedAccessException or InvalidOperationException or ArgumentException)
            { return null; }
            finally { reader.Release(); }
        });
        try { return await request.WaitAsync(token); }
        catch (OperationCanceledException) { return null; }
    }

    private static string? Read(nint foreground, uint expectedPid, CancellationToken token)
    {
        if (token.IsCancellationRequested || GetForegroundWindow() != foreground) return null;
        var focused = AutomationElement.FocusedElement;
        var root = AutomationElement.FromHandle(foreground);
        if (focused is null || root is null || focused.Current.ProcessId != expectedPid) return null;

        // Negative/unknown privacy status on the focused element is fail-closed.
        if (focused.GetCurrentPropertyValue(AutomationElement.IsPasswordProperty, true) is not bool password || password)
            return null;
        bool inForeground = false;
        AutomationElement? cursor = focused;
        for (int level = 0; cursor is not null && level < 32; level++)
        {
            if (token.IsCancellationRequested) return null;
            // Inspect only the password flag of ancestors, never their values or text.
            if (cursor.GetCurrentPropertyValue(AutomationElement.IsPasswordProperty, true) is true)
                return null;
            if (Automation.Compare(cursor, root)) { inForeground = true; break; }
            cursor = TreeWalker.RawViewWalker.GetParent(cursor);
        }
        if (token.IsCancellationRequested || !inForeground || GetForegroundWindow() != foreground) return null;

        if (!focused.TryGetCurrentPattern(TextPattern.Pattern, out object pattern) ||
            pattern is not TextPattern text || text.SupportedTextSelection == SupportedTextSelection.None)
            return null;
        if (token.IsCancellationRequested || GetForegroundWindow() != foreground) return null;
        var ranges = text.GetSelection();
        if (ranges is null || ranges.Length == 0 || ranges.Length > 32) return null;

        var selected = new List<string>(ranges.Length);
        int total = 0;
        foreach (var range in ranges)
        {
            if (token.IsCancellationRequested || GetForegroundWindow() != foreground) return null;
            // The one-character lookahead lets us reject overlong selections,
            // not silently truncate them or fetch the whole document.
            string value = range.GetText(MaximumCharacters - total + 1);
            if (value.Length > MaximumCharacters - total || value.Contains('\0')) return null;
            if (string.IsNullOrWhiteSpace(value)) continue;
            total += value.Length + (selected.Count == 0 ? 0 : 1);
            if (total > MaximumCharacters) return null;
            selected.Add(value);
        }
        if (token.IsCancellationRequested || GetForegroundWindow() != foreground) return null;
        GetWindowThreadProcessId(foreground, out uint currentPid);
        if (currentPid != expectedPid) return null;
        // A focus change inside the same foreground window also invalidates the request.
        var current = AutomationElement.FocusedElement;
        if (current is null || !Automation.Compare(current, focused)) return null;
        return selected.Count == 0 ? null : string.Join("\n", selected);
    }
}
