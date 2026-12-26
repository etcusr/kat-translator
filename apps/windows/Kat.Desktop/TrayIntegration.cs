using Kat.Core;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;

namespace Kat.Desktop;

/// Native notification-area icon for the running application only. No
/// autostart, hidden capture, task scheduling or background service.
internal sealed class TrayIntegration:IDisposable
{
    private const uint Message=0x8000+0x2a,Id=1;
    private const uint Add=0,Delete=2,SetFocus=3,SetVersion=4;
    private const uint Flags=0x1|0x2|0x4|0x80; // message/icon/tip/showtip
    private readonly HwndSource source;
    private readonly MainWindow main;
    private readonly uint taskbarCreated;
    private nint icon;
    private bool added;
    private bool disposed;
    [StructLayout(LayoutKind.Sequential,CharSet=CharSet.Unicode)]
    private struct NotifyIconData
    {
        public uint Size;public nint Window;public uint Id,Flags,Callback;public nint Icon;
        [MarshalAs(UnmanagedType.ByValTStr,SizeConst=128)]public string Tip;
        public uint State,StateMask;
        [MarshalAs(UnmanagedType.ByValTStr,SizeConst=256)]public string Info;
        public uint Version;
        [MarshalAs(UnmanagedType.ByValTStr,SizeConst=64)]public string InfoTitle;
        public uint InfoFlags;public Guid Guid;public nint BalloonIcon;
    }
    [StructLayout(LayoutKind.Sequential)]private struct Point{public int X,Y;}
    [DllImport("shell32.dll",CharSet=CharSet.Unicode,EntryPoint="Shell_NotifyIconW",SetLastError=true)]
    [return:MarshalAs(UnmanagedType.Bool)]private static extern bool Notify(uint action,ref NotifyIconData data);
    [DllImport("user32.dll",CharSet=CharSet.Unicode,EntryPoint="LoadImageW",SetLastError=true)]
    private static extern nint LoadImage(nint instance,string name,uint type,int x,int y,uint flags);
    [DllImport("user32.dll")]private static extern bool DestroyIcon(nint icon);
    [DllImport("user32.dll",CharSet=CharSet.Unicode,EntryPoint="RegisterWindowMessageW")]private static extern uint RegisterWindowMessage(string name);
    [DllImport("user32.dll")]private static extern nint CreatePopupMenu();
    [DllImport("user32.dll",CharSet=CharSet.Unicode,EntryPoint="AppendMenuW")]private static extern bool AppendMenu(nint menu,uint flags,nuint id,string? text);
    [DllImport("user32.dll")]private static extern bool DestroyMenu(nint menu);
    [DllImport("user32.dll")]private static extern bool GetCursorPos(out Point point);
    [DllImport("user32.dll")]private static extern bool SetForegroundWindow(nint hwnd);
    [DllImport("user32.dll")]private static extern uint TrackPopupMenuEx(nint menu,uint flags,int x,int y,nint hwnd,nint reserved);
    [DllImport("user32.dll")]private static extern bool PostMessage(nint hwnd,uint msg,nint wparam,nint lparam);
    [DllImport("user32.dll")]private static extern int GetSystemMetrics(int index);
    private NotifyIconData Data=>new(){Size=(uint)Marshal.SizeOf<NotifyIconData>(),Window=source.Handle,Id=Id,Flags=Flags,Callback=Message,Icon=icon,Tip="Kat translator",Info="",InfoTitle="",Version=4};
    internal bool Added=>added;
    internal TrayIntegration(MainWindow main)
    {
        this.main=main;source=HwndSource.FromHwnd(new WindowInteropHelper(main).Handle)??throw new InvalidOperationException("Window handle unavailable");
        int x=GetSystemMetrics(49),y=GetSystemMetrics(50);
        icon=LoadImage(0,Path.Combine(AppContext.BaseDirectory,"Kat.ico"),1,Math.Max(16,x),Math.Max(16,y),0x10);
        if(icon==0)return;
        taskbarCreated=RegisterWindowMessage("TaskbarCreated");
        source.AddHook(Receive);AddIcon();
    }
    private void AddIcon()
    {
        if(disposed||icon==0)return;
        var data=Data;added=Notify(Add,ref data);
        if(added&&!Notify(SetVersion,ref data)){Notify(Delete,ref data);added=false;}
    }
    private nint Receive(nint hwnd,int message,nint wparam,nint lparam,ref bool handled)
    {
        if(taskbarCreated!=0&&message==taskbarCreated){added=false;AddIcon();return 0;}
        if(message!=Message||!added)return 0;
        uint value=unchecked((uint)lparam.ToInt64());if((value>>16)!=Id)return 0;
        handled=true;
        switch(value&0xffff)
        {
            case 0x400:case 0x401:case 0x203:main.Dispatcher.BeginInvoke((Action)main.ShowKatWindow);break;
            case 0x7b:main.Dispatcher.BeginInvoke((Action)ShowMenu);break;
        }
        return 0;
    }
    private void ShowMenu()
    {
        if(disposed||!added)return;
        nint menu=CreatePopupMenu();if(menu==0)return;
        uint selected=0;
        try{
            AppendMenu(menu,0,1,UiText.T("Show Kat"));
            AppendMenu(menu,main.CanTrayAct?0u:1u,2,UiText.T("Quick input"));
            AppendMenu(menu,main.CanTrayAct&&main.RegionShortcutAvailable?0u:1u,3,UiText.T("Select region"));
            AppendMenu(menu,main.CanTrayAct?0u:1u,4,UiText.T("Settings"));
            AppendMenu(menu,0x800,0,null);AppendMenu(menu,0,5,UiText.T("Quit Kat"));
            if(!GetCursorPos(out var point))return;
            SetForegroundWindow(source.Handle);
            selected=TrackPopupMenuEx(menu,0x0100|0x0002,point.X,point.Y,source.Handle,0);
            PostMessage(source.Handle,0,0,0);
        }finally{DestroyMenu(menu);var data=Data;Notify(SetFocus,ref data);}
        // Explicit click only; never inspect foreground text when opening the menu.
        switch(selected){case 1:main.ShowKatWindow();break;case 2:main.TrayQuick();break;case 3:main.TrayRegion();break;case 4:main.TraySettings();break;case 5:main.Close();break;}
    }
    public void Dispose()
    {
        if(disposed)return;disposed=true;
        if(icon!=0){if(added){var data=Data;Notify(Delete,ref data);}source.RemoveHook(Receive);DestroyIcon(icon);icon=0;}
        added=false;
    }
    private static string Preference=>Path.Combine(VoxPackage.StorageRoot,"tray.pref");
    internal static bool Enabled
    {
        get{try{return !File.Exists(Preference)||(new FileInfo(Preference).Length<=8&&File.ReadAllText(Preference)=="1");}
            catch(IOException){return false;}catch(UnauthorizedAccessException){return false;}}
    }
    internal static void Save(bool enabled)
    {
        Directory.CreateDirectory(VoxPackage.StorageRoot);string partial=Preference+"."+Guid.NewGuid().ToString("N")+".part";
        try{File.WriteAllText(partial,enabled?"1":"0");File.Move(partial,Preference,true);}
        finally{if(File.Exists(partial))File.Delete(partial);}
    }
}
