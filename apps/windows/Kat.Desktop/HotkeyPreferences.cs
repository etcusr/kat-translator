using Kat.Core;
using System.IO;
using System.Text.Json;
using System.Windows.Input;

namespace Kat.Desktop;

internal enum DesktopShortcutAction { SelectedText, ScreenRegion, Submit, ImageOpen, ImagePaste, Cancel }

internal sealed record HotkeyChoice(uint Modifiers,uint Key)
{
    internal static HotkeyChoice QuickDefault=>new(1,0x31);
    internal static HotkeyChoice RegionDefault=>new(1,0x32);
    internal static HotkeyChoice SubmitDefault=>new(0,0x0d);
    internal static HotkeyChoice ImageOpenDefault=>new(2,0x4f);
    internal static HotkeyChoice ImagePasteDefault=>new(2,0x56);
    internal static HotkeyChoice CancelDefault=>new(0,0x1b);
    private bool LetterOrDigit=>Key is >=0x30 and <=0x39 or >=0x41 and <=0x5a;
    private bool Function=>Key is >=0x70 and <=0x7a; // F12 reserved by Windows debugger.
    private bool Special=>Key is 0x0d or 0x1b or 0x20 or 0x08 or 0x09 or 0x21 or 0x22 or 0x23 or 0x24 or 0x25 or 0x26 or 0x27 or 0x28 or 0x2e;
    private bool Reserved=>Modifiers>7||((Modifiers&1)!=0&&(Key is 0x09 or 0x73 or 0x1b or 0x20))||
        ((Modifiers&3)==3&&Key==0x2e)||Modifiers==4&&Key==0x0d;
    internal bool Valid=>ValidFor(DesktopShortcutAction.SelectedText);
    internal bool ValidFor(DesktopShortcutAction action)
    {
        if(Reserved||!(LetterOrDigit||Function||Special))return false;
        bool global=action is DesktopShortcutAction.SelectedText or DesktopShortcutAction.ScreenRegion;
        if(global)return (Modifiers is 1 or 3 or 5 or 6 or 7)&&(Key is >=0x30 and <=0x39||Modifiers!=1&&(LetterOrDigit||Function||Special));
        // Never consume ordinary typing or standalone editing/navigation keys.
        if(Modifiers==0&&!(Function||Key==0x0d&&action==DesktopShortcutAction.Submit||Key==0x1b&&action==DesktopShortcutAction.Cancel))return false;
        // Preserve Windows conventional editing; Ctrl+V is explicit Image-only.
        if(Modifiers==2&&(Key is 0x41 or 0x43 or 0x58 or 0x56 or 0x5a or 0x59 or 0x46 or 0x50 or 0x53 or 0x4e or 0x57))
            return action==DesktopShortcutAction.ImagePaste&&Key==0x56;
        return true;
    }
    private string KeyName=>Key switch{
        0x0d=>"Enter",0x1b=>"Esc",0x20=>"Space",0x08=>"Backspace",0x09=>"Tab",
        0x21=>"Page Up",0x22=>"Page Down",0x23=>"End",0x24=>"Home",0x25=>"←",0x26=>"↑",0x27=>"→",0x28=>"↓",0x2e=>"Delete",
        >=0x70 and <=0x7a=>"F"+(Key-0x70+1),_=>((char)Key).ToString()
    };
    public override string ToString()=>((Modifiers&2)!=0?"Ctrl+":"")+((Modifiers&1)!=0?"Alt+":"")+((Modifiers&4)!=0?"Shift+":"")+KeyName;
    internal static HotkeyChoice? FromEvent(KeyEventArgs e)
    {
        Key key=e.Key==System.Windows.Input.Key.System?e.SystemKey:e.Key;
        if(key is System.Windows.Input.Key.LeftAlt or System.Windows.Input.Key.RightAlt or System.Windows.Input.Key.LeftCtrl or System.Windows.Input.Key.RightCtrl or System.Windows.Input.Key.LeftShift or System.Windows.Input.Key.RightShift or System.Windows.Input.Key.LWin or System.Windows.Input.Key.RWin or System.Windows.Input.Key.None)return null;
        var flags=Keyboard.Modifiers;uint mods=0;
        if(flags.HasFlag(ModifierKeys.Alt))mods|=1;if(flags.HasFlag(ModifierKeys.Control))mods|=2;if(flags.HasFlag(ModifierKeys.Shift))mods|=4;if(flags.HasFlag(ModifierKeys.Windows))mods|=8;
        return new(mods,(uint)KeyInterop.VirtualKeyFromKey(key));
    }
    internal bool Matches(KeyEventArgs e)=>FromEvent(e)==this;
    // Compatibility for the existing policy test and text-based diagnostics.
    internal static bool TryParse(string input,out HotkeyChoice? choice)
    {
        choice=null;string value=input.Trim();if(value.Length is 0 or >40)return false;
        var parts=value.Split('+',StringSplitOptions.TrimEntries);if(parts.Length is <2 or >4)return false;
        uint mods=0;
        foreach(var part in parts[..^1]){
            uint bit=part.ToUpperInvariant() switch{"ALT"=>1,"CTRL" or "CONTROL"=>2,"SHIFT"=>4,_=>0};
            if(bit==0||(mods&bit)!=0)return false;mods|=bit;
        }
        string last=parts[^1].ToUpperInvariant();uint key;
        if(last.Length==1)key=last[0];
        else if(last.StartsWith("F",StringComparison.Ordinal)&&uint.TryParse(last[1..],out uint f)&&f is >=1 and <=11)key=0x70+f-1;
        else if(last=="ENTER")key=0x0d;
        else return false;
        var parsed=new HotkeyChoice(mods,key);if(!parsed.Valid)return false;choice=parsed;return true;
    }
}

internal sealed record HotkeyPreferences(HotkeyChoice? Quick,HotkeyChoice? Region,HotkeyChoice? Submit=null,HotkeyChoice? ImageOpen=null,HotkeyChoice? ImagePaste=null,HotkeyChoice? Cancel=null,int Schema=1)
{
    private static string PathName=>Path.Combine(VoxPackage.StorageRoot,"shortcuts.json");
    internal static HotkeyPreferences Defaults=>new(HotkeyChoice.QuickDefault,HotkeyChoice.RegionDefault,HotkeyChoice.SubmitDefault,HotkeyChoice.ImageOpenDefault,HotkeyChoice.ImagePasteDefault,HotkeyChoice.CancelDefault,2);
    internal static bool Global(DesktopShortcutAction action)=>action is DesktopShortcutAction.SelectedText or DesktopShortcutAction.ScreenRegion;
    internal HotkeyChoice? Choice(DesktopShortcutAction action)=>action switch{
        DesktopShortcutAction.SelectedText=>Quick,DesktopShortcutAction.ScreenRegion=>Region,DesktopShortcutAction.Submit=>Submit,
        DesktopShortcutAction.ImageOpen=>ImageOpen,DesktopShortcutAction.ImagePaste=>ImagePaste,_=>Cancel};
    internal HotkeyPreferences Set(DesktopShortcutAction action,HotkeyChoice? choice)=>action switch{
        DesktopShortcutAction.SelectedText=>this with{Quick=choice},DesktopShortcutAction.ScreenRegion=>this with{Region=choice},
        DesktopShortcutAction.Submit=>this with{Submit=choice},DesktopShortcutAction.ImageOpen=>this with{ImageOpen=choice},
        DesktopShortcutAction.ImagePaste=>this with{ImagePaste=choice},_=>this with{Cancel=choice}};
    internal bool Accepts(DesktopShortcutAction action,HotkeyChoice? choice)=>choice==null||
        choice.ValidFor(action)&&!Enum.GetValues<DesktopShortcutAction>().Any(x=>x!=action&&Choice(x)==choice);
    internal bool Matches(DesktopShortcutAction action,KeyEventArgs e)=>Choice(action)?.Matches(e)==true;
    private bool Valid=>Schema==2&&Enum.GetValues<DesktopShortcutAction>().All(x=>Accepts(x,Choice(x)));
    internal static HotkeyPreferences Load()
    {
        try{
            if(!File.Exists(PathName))return Defaults;
            if(new FileInfo(PathName).Length>4096)return Defaults with{Quick=null,Region=null};
            var parsed=JsonSerializer.Deserialize<HotkeyPreferences>(File.ReadAllText(PathName));
            if(parsed!=null&&parsed.Schema==1)parsed=Defaults with{Quick=parsed.Quick,Region=parsed.Region};
            if(parsed?.Valid==true)return parsed;
        }catch(IOException){}catch(UnauthorizedAccessException){}catch(JsonException){}
        return Defaults with{Quick=null,Region=null}; // invalid saved globals never register surprises
    }
    internal void Save()
    {
        var current=this.Schema==1?Defaults with{Quick=Quick,Region=Region}:this;
        if(!current.Valid)throw new IOException("Invalid or conflicting shortcut settings.");
        Directory.CreateDirectory(VoxPackage.StorageRoot);string partial=PathName+"."+Guid.NewGuid().ToString("N")+".part";
        try{File.WriteAllText(partial,JsonSerializer.Serialize(current));File.Move(partial,PathName,true);}
        finally{if(File.Exists(partial))File.Delete(partial);}
    }
}
