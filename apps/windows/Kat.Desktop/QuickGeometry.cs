using System.Windows;

namespace Kat.Desktop;

/// Bounded estimate before translation, independent of draft tokens. Position
/// is relative to the available work area, not raw monitor coordinates.
internal static class QuickGeometry
{
    internal const double Inset=12;
    internal static Size SelectionSize(string source,Rect work,double minWidth,double minHeight)
    {
        double maxWidth=Math.Min(820,Math.Max(minWidth,work.Width-2*Inset));
        double maxHeight=Math.Max(minHeight,work.Height-2*Inset);
        double width=QuickPreferences.Clamp(420+Math.Sqrt(Math.Min(source.Length,4096))*10,minWidth,maxWidth);
        if(source.Length>4096)return new Size(width,maxHeight);
        int wide=0;
        foreach(char c in source)if(IsWide(c))wide++;
        double expansion=wide*3>=Math.Max(1,source.Length)?2.2:1.45;
        double capacity=Math.Max(20,(width-48)/8);
        double lines=0,units=0;
        for(int i=0;i<source.Length;i++){
            char c=source[i];
            if(c=='\r'&&i+1<source.Length&&source[i+1]=='\n')continue;
            if(c is '\r' or '\n'){lines+=Math.Max(1,Math.Ceiling(units*expansion/capacity));units=0;continue;}
            units+=IsWide(c)?2:1;
        }
        lines+=Math.Max(1,Math.Ceiling(units*expansion/capacity));
        return new Size(width,QuickPreferences.Clamp(212+lines*23,minHeight,maxHeight));
    }
    private static bool IsWide(char c)=>c is >= '\u3400' and <= '\u9fff' or >= '\u3040' and <= '\u30ff' or >= '\uac00' and <= '\ud7af';
    internal static bool Valid(double? value)=>value is double v&&double.IsFinite(v)&&v>=0&&v<=1;
    internal static Point Place(Rect work,Size size,double? x,double? y)
    {
        double roomX=Math.Max(0,work.Width-2*Inset-size.Width),roomY=Math.Max(0,work.Height-2*Inset-size.Height);
        return new Point(work.Left+Inset+roomX*(Valid(x)?x!.Value:.5),work.Top+Inset+roomY*(Valid(y)?y!.Value:.5));
    }
    internal static Point? Normalize(Rect work,Rect frame,double? oldX,double? oldY)
    {
        if(!Finite(frame)||frame.Width<=0||frame.Height<=0||
            frame.Left<work.Left-1||frame.Top<work.Top-1||frame.Right>work.Right+1||frame.Bottom>work.Bottom+1)return null;
        double roomX=work.Width-2*Inset-frame.Width,roomY=work.Height-2*Inset-frame.Height;
        return new Point(roomX>1?Math.Clamp((frame.Left-work.Left-Inset)/roomX,0,1):(Valid(oldX)?oldX!.Value:.5),
                         roomY>1?Math.Clamp((frame.Top-work.Top-Inset)/roomY,0,1):(Valid(oldY)?oldY!.Value:.5));
    }
    internal static bool Finite(Rect r)=>double.IsFinite(r.Left)&&double.IsFinite(r.Top)&&double.IsFinite(r.Width)&&double.IsFinite(r.Height);
}
