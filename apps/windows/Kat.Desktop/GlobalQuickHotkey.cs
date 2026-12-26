using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;

namespace Kat.Desktop;

internal sealed class GlobalQuickHotkey : IDisposable
{
    private const int MessageHotkey = 0x0312;
    private readonly int id;
    private const uint ModAlt = 0x0001, ModNoRepeat = 0x4000;
    private readonly HwndSource source;
    private readonly Action pressed;
    private readonly bool registered;

    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool RegisterHotKey(nint hwnd, int id, uint modifiers, uint key);
    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool UnregisterHotKey(nint hwnd, int id);

    public GlobalQuickHotkey(Window window, Action pressed, int id = 0x4B01, uint key = 0x31,uint modifiers=ModAlt)
    {
        source = HwndSource.FromHwnd(new WindowInteropHelper(window).Handle)
            ?? throw new InvalidOperationException("Window handle was not initialized.");
        this.pressed = pressed;
        this.id = id;
        source.AddHook(Receive);
        registered = RegisterHotKey(source.Handle, id, modifiers | ModNoRepeat, key);
    }

    public bool Registered => registered;
    internal int Id=>id;

    private nint Receive(nint hwnd, int message, nint wparam, nint lparam, ref bool handled)
    {
        if (registered && message == MessageHotkey && wparam == id)
        {
            handled = true;
            pressed();
        }
        return 0;
    }

    public void Dispose()
    {
        if (registered) UnregisterHotKey(source.Handle, id);
        source.RemoveHook(Receive);
    }
}
