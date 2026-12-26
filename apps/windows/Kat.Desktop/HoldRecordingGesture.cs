using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;

namespace Kat.Desktop;

/// Explicit press/release only in hold mode. Ordinary accessible Button
/// activation remains a start/stop toggle. No native input device is owned here.
internal sealed class HoldRecordingGesture
{
    private enum Input { None, Pointer, Keyboard }
    private Input input;
    private Key key;
    private readonly Window owner;
    private readonly Button button;
    private readonly Func<bool> enabled, recording;
    private readonly Action begin, stop, cancel;
    internal bool IsHolding=>input!=Input.None;
    internal HoldRecordingGesture(Window owner,Button button,Func<bool> enabled,Func<bool> recording,Action begin,Action stop,Action cancel)
    {
        this.owner=owner;this.button=button;this.enabled=enabled;this.recording=recording;this.begin=begin;this.stop=stop;this.cancel=cancel;
        button.PreviewMouseLeftButtonDown+=Down;button.PreviewMouseLeftButtonUp+=Up;
        button.LostMouseCapture+=(_,_)=>{if(input==Input.Pointer)Abort();};
        button.PreviewKeyDown+=KeyDown;button.PreviewKeyUp+=KeyUp;
        button.LostKeyboardFocus+=(_,_)=>{if(input==Input.Keyboard)Abort();};
        button.IsEnabledChanged+=(_,_)=>{if(IsHolding&&!button.IsEnabled)Abort();};
        owner.Deactivated+=(_,_)=>Abort();
        owner.Closed+=(_,_)=>Complete();
    }
    private bool CanStart=>enabled()&&button.IsEnabled&&button.IsVisible&&owner.IsActive&&!recording()&&!IsHolding;
    private void Down(object sender,MouseButtonEventArgs e)
    {
        if(!enabled())return;
        e.Handled=true;
        if(!CanStart)return;
        button.Focus();
        if(!button.CaptureMouse())return;
        input=Input.Pointer;
        Begin();
    }
    private void Up(object sender,MouseButtonEventArgs e)
    {
        if(!enabled()&&input!=Input.Pointer)return;
        e.Handled=true;
        if(input==Input.Pointer)Release();
    }
    private void KeyDown(object sender,KeyEventArgs e)
    {
        if(!enabled()||e.Key is not (Key.Space or Key.Enter))return;
        e.Handled=true;
        if(Keyboard.Modifiers!=ModifierKeys.None||e.IsRepeat||!button.IsKeyboardFocused||!CanStart)return;
        key=e.Key;input=Input.Keyboard;Begin();
    }
    private void KeyUp(object sender,KeyEventArgs e)
    {
        if((!enabled()&&input!=Input.Keyboard)||e.Key is not (Key.Space or Key.Enter))return;
        e.Handled=true;
        if(input==Input.Keyboard&&key==e.Key)Release();
    }
    private void Begin()
    {
        // The existing UI handler synchronously owns the session before its
        // first await. If readiness fails, abandon the gesture without capture.
        try{begin();}finally{if(!recording())Complete();}
    }
    private void Release()
    {
        if(!IsHolding)return;
        Complete();
        if(recording())stop();
    }
    internal void Abort()
    {
        if(!IsHolding)return;
        Complete();
        if(recording())cancel();
    }
    internal void Complete()
    {
        // Reset before releasing own mouse capture; LostMouseCapture must
        // not turn a deliberate release into cancellation.
        bool ownPointer=input==Input.Pointer;input=Input.None;key=Key.None;
        if(ownPointer&&Mouse.Captured==button)button.ReleaseMouseCapture();
    }
}
