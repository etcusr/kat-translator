using Kat.Core;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Shapes;

namespace Kat.Desktop;

public readonly record struct PixelBox(int X,int Y,int Width,int Height)
{
    public static PixelBox Drag(int x0,int y0,int x1,int y1,PixelBox monitor)
    {
        int left=Math.Clamp(Math.Min(x0,x1),monitor.X,checked(monitor.X+monitor.Width));
        int right=Math.Clamp(Math.Max(x0,x1),monitor.X,checked(monitor.X+monitor.Width));
        int top=Math.Clamp(Math.Min(y0,y1),monitor.Y,checked(monitor.Y+monitor.Height));
        int bottom=Math.Clamp(Math.Max(y0,y1),monitor.Y,checked(monitor.Y+monitor.Height));
        return new(left,top,right-left,bottom-top);
    }
    public bool Valid => Width>0&&Height>0&&(long)Width*Height<=OcrImage.MaximumPixels;
}

/// <summary>First region slice: physical pixels on the monitor under pointer.
/// Never capture on overlay open, mouse-move or Escape. Drag release confirms.</summary>
public static class RegionCapture
{
    [StructLayout(LayoutKind.Sequential)] private struct POINT {public int X,Y;}
    [StructLayout(LayoutKind.Sequential)] private struct RECT {public int Left,Top,Right,Bottom;}
    [StructLayout(LayoutKind.Sequential)] private struct MonitorInfo {public int Size;public RECT Monitor,Work;public uint Flags;}
    [StructLayout(LayoutKind.Sequential)] private struct DibHeader
    {
        public uint Size;public int Width,Height;public ushort Planes,BitCount;
        public uint Compression,ImageSize;public int XPels,YPels;public uint ClrUsed,ClrImportant;
    }
    [DllImport("user32.dll")]private static extern bool GetCursorPos(out POINT p);
    [DllImport("user32.dll")]private static extern nint MonitorFromPoint(POINT p,uint flags);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)]private static extern bool GetMonitorInfoW(nint monitor,ref MonitorInfo info);
    [DllImport("user32.dll")]private static extern bool SetWindowPos(nint hwnd,nint after,int x,int y,int w,int h,uint flags);
    [DllImport("user32.dll")]private static extern nint GetForegroundWindow();
    [DllImport("user32.dll")]private static extern bool GetWindowRect(nint hwnd,out RECT rect);
    [DllImport("user32.dll")]private static extern nint GetDC(nint hwnd);
    [DllImport("user32.dll")]private static extern int ReleaseDC(nint hwnd,nint dc);
    [DllImport("gdi32.dll")]private static extern nint CreateCompatibleDC(nint dc);
    [DllImport("gdi32.dll")]private static extern bool DeleteDC(nint dc);
    [DllImport("gdi32.dll")]private static extern nint CreateDIBSection(nint dc,ref DibHeader info,uint usage,out nint pixels,nint section,uint offset);
    [DllImport("gdi32.dll")]private static extern nint SelectObject(nint dc,nint obj);
    [DllImport("gdi32.dll")]private static extern bool DeleteObject(nint obj);
    [DllImport("gdi32.dll")]private static extern bool BitBlt(nint target,int x,int y,int w,int h,nint source,int sx,int sy,uint op);
    [DllImport("dwmapi.dll")]private static extern int DwmFlush();

    private static POINT Cursor()
    {
        if(!GetCursorPos(out var p))throw new InvalidOperationException("Screen pointer unavailable.");
        return p;
    }
    private static PixelBox Monitor(POINT p)
    {
        var info=new MonitorInfo{Size=Marshal.SizeOf<MonitorInfo>()};
        nint monitor=MonitorFromPoint(p,2);
        if(monitor==0||!GetMonitorInfoW(monitor,ref info))throw new InvalidOperationException("Display unavailable.");
        return new PixelBox(info.Monitor.Left,info.Monitor.Top,checked(info.Monitor.Right-info.Monitor.Left),checked(info.Monitor.Bottom-info.Monitor.Top));
    }

    public static OcrImage? SelectAndCapture()
    {
        nint foreground=GetForegroundWindow();
        if(foreground==0)return null;
        var box=Monitor(Cursor());
        var overlay=new Selector(box);
        if(overlay.ShowDialog()!=true||overlay.Selected is not PixelBox selected)return null;
        // Overlay removed before capture; confirmation is the completed drag.
        if(DwmFlush()<0||GetForegroundWindow()!=foreground)return null;
        if(!selected.Valid)throw new InvalidDataException("Select a smaller screen rectangle.");
        // Re-check monitor to avoid copying unexpected pixels after a display change.
        if(Monitor(new POINT{X=selected.X,Y=selected.Y})!=box)throw new InvalidOperationException("Display changed.");
        return Capture(selected);
    }

    private static OcrImage Capture(PixelBox rect)
    {
        if(!rect.Valid)throw new InvalidDataException("Selected region exceeds pixel limit.");
        nint screen=GetDC(0),dc=0,dib=0,previous=0;
        if(screen==0)throw new InvalidOperationException("Screen capture unavailable.");
        try {
            dc=CreateCompatibleDC(screen);
            if(dc==0)throw new InvalidOperationException("Screen capture unavailable.");
            var header=new DibHeader{Size=(uint)Marshal.SizeOf<DibHeader>(),Width=rect.Width,Height=-rect.Height,Planes=1,BitCount=32};
            dib=CreateDIBSection(dc,ref header,0,out nint pixels,0,0);
            if(dib==0||pixels==0)throw new InvalidOperationException("Screen bitmap unavailable.");
            previous=SelectObject(dc,dib);
            if(previous==0||previous==-1||!BitBlt(dc,0,0,rect.Width,rect.Height,screen,rect.X,rect.Y,0x00CC0020))
                throw new InvalidOperationException("Selected screen region unavailable.");
            byte[] data=new byte[checked(rect.Width*rect.Height*4)];
            Marshal.Copy(pixels,data,0,data.Length);
            for(int i=3;i<data.Length;i+=4)data[i]=255;
            return new OcrImage(rect.Width,rect.Height,data);
        } finally {
            if(previous!=0&&previous!=-1&&dc!=0)SelectObject(dc,previous);
            if(dib!=0)DeleteObject(dib);
            if(dc!=0)DeleteDC(dc);
            ReleaseDC(0,screen);
        }
    }

    private sealed class Selector:Window
    {
        private readonly PixelBox monitor;
        private readonly Canvas canvas;
        private readonly Rectangle rectangle;
        private POINT? anchor;
        public PixelBox? Selected {get;private set;}
        public Selector(PixelBox monitor)
        {
            this.monitor=monitor; Title="Select region for offline translation";
            WindowStyle=WindowStyle.None; ResizeMode=ResizeMode.NoResize; AllowsTransparency=true;
            Background=new SolidColorBrush(Color.FromArgb(95,0,0,0)); Topmost=true; ShowInTaskbar=false;
            Cursor=Cursors.Cross; WindowStartupLocation=WindowStartupLocation.Manual;
            Width=monitor.Width; Height=monitor.Height;
            canvas=new Canvas{Background=Brushes.Transparent};
            rectangle=new Rectangle{Stroke=new SolidColorBrush(Color.FromRgb(204,255,36)),StrokeThickness=2,Fill=Brushes.Transparent,Visibility=Visibility.Collapsed};
            canvas.Children.Add(rectangle);
            var hint=new TextBlock{Text="Drag a region to translate · Esc cancels",Foreground=Brushes.White,Background=Brushes.Black,FontSize=17,Padding=new Thickness(10)};
            canvas.Children.Add(hint);Canvas.SetLeft(hint,20);Canvas.SetTop(hint,20);
            Content=canvas;
            Loaded+=(s,e)=>{if(!Place()){DialogResult=false;return;} Activate(); Focus();};
            PreviewKeyDown+=(s,e)=>{if(e.Key==Key.Escape){e.Handled=true;DialogResult=false;}};
            MouseLeftButtonDown+=(s,e)=>{anchor=RegionCapture.Cursor();CaptureMouse();rectangle.Visibility=Visibility.Visible;Update();};
            MouseMove+=(s,e)=>{if(anchor!=null)Update();};
            MouseLeftButtonUp+=(s,e)=>{
                if(anchor is null)return;
                POINT end=RegionCapture.Cursor(),start=anchor.Value;
                Selected=PixelBox.Drag(start.X,start.Y,end.X,end.Y,monitor);
                anchor=null;ReleaseMouseCapture();DialogResult=Selected.Value.Valid;
            };
            LostMouseCapture+=(s,e)=>{if(anchor!=null){anchor=null;DialogResult=false;}};
        }
        protected override void OnSourceInitialized(EventArgs e)
        {
            base.OnSourceInitialized(e);
            // HWND geometry is explicitly physical, not WPF 96-DPI units.
            if(!Place())throw new InvalidOperationException("Region overlay could not be positioned.");
        }
        private bool Place()
        {
            nint hwnd=new WindowInteropHelper(this).Handle;
            return SetWindowPos(hwnd,new nint(-1),monitor.X,monitor.Y,monitor.Width,monitor.Height,0x0040)
                && GetWindowRect(hwnd,out RECT actual)
                && actual.Left==monitor.X&&actual.Top==monitor.Y
                && actual.Right==monitor.X+monitor.Width&&actual.Bottom==monitor.Y+monitor.Height;
        }
        private void Update()
        {
            if(anchor is null)return;
            var end=RegionCapture.Cursor();var start=anchor.Value;
            PixelBox b=PixelBox.Drag(start.X,start.Y,end.X,end.Y,monitor);
            Point p0=canvas.PointFromScreen(new Point(b.X,b.Y)),p1=canvas.PointFromScreen(new Point(b.X+b.Width,b.Y+b.Height));
            Canvas.SetLeft(rectangle,p0.X);Canvas.SetTop(rectangle,p0.Y);
            rectangle.Width=Math.Max(0,p1.X-p0.X);rectangle.Height=Math.Max(0,p1.Y-p0.Y);
        }
    }
}
