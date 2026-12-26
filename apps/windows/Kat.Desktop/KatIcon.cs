using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

namespace Kat.Desktop;

/// Application-owned, generic outline vectors in a 24×24 viewbox. No
/// Apple/SF Symbols or other platform font assets are copied. The owning
/// button supplies the accessible role/title and foreground color.
public sealed class KatIcon:Control
{
    public static readonly DependencyProperty KindProperty=DependencyProperty.Register(nameof(Kind),typeof(string),typeof(KatIcon),
        new FrameworkPropertyMetadata("Close",FrameworkPropertyMetadataOptions.AffectsRender));
    public static readonly DependencyProperty SizeProperty=DependencyProperty.Register(nameof(Size),typeof(double),typeof(KatIcon),
        new FrameworkPropertyMetadata(22d,FrameworkPropertyMetadataOptions.AffectsMeasure|FrameworkPropertyMetadataOptions.AffectsRender));
    public string Kind{get=>(string)GetValue(KindProperty);set=>SetValue(KindProperty,value);}
    public double Size{get=>(double)GetValue(SizeProperty);set=>SetValue(SizeProperty,value);}
    private static readonly IReadOnlyDictionary<string,Geometry> Shapes=new Dictionary<string,string>{
        ["Close"]="M6,6 L18,18 M18,6 L6,18",
        ["Check"]="M5,12 L10,17 20,6",
        ["Back"]="M14,5 L7,12 14,19",
        ["Chevron"]="M5,9 L12,16 19,9",
        ["ChevronUp"]="M5,15 L12,8 19,15",
        ["Trash"]="M4,6 L20,6 M8,6 L8,3 16,3 16,6 M6,6 L7,21 17,21 18,6 M10,10 L10,17 M14,10 L14,17",
        ["Next"]="M9,5 L16,12 9,19",
        ["Swap"]="M3,8 L20,8 M16,4 L20,8 16,12 M21,16 L4,16 M8,12 L4,16 8,20",
        ["Clock"]="M12,2.4 A9.6,9.6 0 1 1 11.99,2.4 M12,6 L12,12 7,12",
        ["Chart"]="M3,21 L21,21 M5,18 L5,8 M10,18 L10,3 M15,18 L15,10 M20,18 L20,6",
        ["Gear"]="M9.8,2.2 L14.2,2.2 14.8,5.3 17.1,6.6 20,5.5 22.1,9.2 19.8,11.3 19.8,12.7 22.1,14.8 20,18.5 17.1,17.4 14.8,18.7 14.2,21.8 9.8,21.8 9.2,18.7 6.9,17.4 4,18.5 1.9,14.8 4.2,12.7 4.2,11.3 1.9,9.2 4,5.5 6.9,6.6 9.2,5.3 Z M12,8.5 A3.5,3.5 0 1 1 11.99,8.5",
        ["Mic"]="M9,5 A3,3 0 0 1 15,5 L15,12 A3,3 0 0 1 9,12 Z M6,11 L6,12 A6,6 0 0 0 18,12 L18,11 M12,18 L12,22 M8,22 L16,22",
        ["Stop"]="M7,7 L17,7 17,17 7,17 Z",
        ["Pause"]="M9,5 L9,19 M15,5 L15,19",
        ["Play"]="M8,5 L19,12 8,19 Z",
        ["Attach"]="M8,13 L15,6 A3,3 0 0 1 19,10 L10,19 A5,5 0 0 1 3,12 L14,2 M6,15 L15,6",
        ["Expand"]="M4,10 L4,4 10,4 M4,4 L10,10 M14,20 L20,20 20,14 M20,20 L14,14",
        ["Copy"]="M8,7 L19,7 19,21 8,21 Z M16,7 L16,3 5,3 5,17 8,17",
        ["Share"]="M5,10 L5,21 19,21 19,10 M12,16 L12,3 M8,7 L12,3 16,7",
        ["Speaker"]="M3,9 L7,9 12,5 12,19 7,15 3,15 Z M15,9 A5,5 0 0 1 15,15 M18,6 A9,9 0 0 1 18,18",
        ["SpeakerOff"]="M3,9 L7,9 12,5 12,19 7,15 3,15 Z M15,8 L21,16 M21,8 L15,16",
        ["Models"]="M2,7 L12,2 22,7 12,12 Z M2,12 L12,17 22,12 M2,17 L12,22 22,17",
        ["Translation"]="M3,3 L15,3 15,12 8,12 4,16 4,12 3,12 Z M11,15 L21,15 21,21 16,18 13,18 M8,6 L10,10 M10,6 L8,10",
        ["Wave"]="M2,12 L5,12 7,5 10,19 13,6 16,15 19,12 22,12",
        ["Scan"]="M3,8 L3,3 8,3 M16,3 L21,3 21,8 M3,16 L3,21 8,21 M16,21 L21,21 21,16 M7,9 L17,9 M7,12 L17,12 M7,15 L14,15",
        ["Download"]="M12,3 L12,16 M7,11 L12,16 17,11 M4,18 L4,21 20,21 20,18",
        ["Palette"]="M12,3 A9,9 0 1 0 13,21 A3,3 0 0 0 15,18 A2,2 0 0 1 18,16 A6,6 0 0 0 12,3 M7,8 L7.2,8 M12,6 L12.2,6 M16,8 L16.2,8 M6,13 L6.2,13",
        ["Keyboard"]="M2,6 L22,6 22,18 2,18 Z M5,9 L7,9 M10,9 L12,9 M15,9 L17,9 M5,12 L7,12 M10,12 L12,12 M15,12 L18,12 M7,15 L17,15",
        ["Memory"]="M3,5 L21,5 21,19 3,19 Z M3,14 L21,14 M6,17 L8,17 M17,17 L19,17",
        ["Flask"]="M9,2 L15,2 M10,2 L10,9 3,20 21,20 14,9 14,2 M7,14 L17,14",
        ["Info"]="M12,2.5 A9.5,9.5 0 1 1 11.99,2.5 M12,10 L12,17 M12,7 L12,7.3",
        ["Wand"]="M4,20 L18,6 M12,4 L12,8 M10,6 L14,6 M18,13 L18,17 M16,15 L20,15 M5,8 L5,12 M3,10 L7,10",
        ["Chat"]="M4,3 L20,3 20,16 11,16 6,21 6,16 4,16 Z M8,8 L16,8 M8,12 L14,12",
        ["ZoomIn"]="M10,3 A7,7 0 1 1 9.99,3 M15,15 L21,21 M7,10 L13,10 M10,7 L10,13",
        ["ZoomOut"]="M10,3 A7,7 0 1 1 9.99,3 M15,15 L21,21 M7,10 L13,10",
        ["Image"]="M3,4 L21,4 21,20 3,20 Z M6,16 L11,10 15,14 18,11 21,15 M8,8 L8.2,8",
        ["Minimize"]="M5,16 L19,16",
        ["Maximize"]="M6,5 L18,5 18,19 6,19 Z",
        ["Restore"]="M7,8 L17,8 17,19 7,19 Z M10,8 L10,5 20,5 20,16 17,16"
    }.ToDictionary(x=>x.Key,x=>{var g=Geometry.Parse(x.Value);g.Freeze();return g;});
    protected override System.Windows.Size MeasureOverride(System.Windows.Size availableSize){double side=Math.Clamp(Size,8,64);return new(side,side);}
    protected override void OnRender(DrawingContext dc)
    {
        base.OnRender(dc);
        if(!Shapes.TryGetValue(Kind,out var shape)||ActualWidth<=0||ActualHeight<=0)return;
        double scale=Math.Min(ActualWidth,ActualHeight)/24;
        dc.PushTransform(new TranslateTransform((ActualWidth-24*scale)/2,(ActualHeight-24*scale)/2));
        dc.PushTransform(new ScaleTransform(scale,scale));
        var pen=new Pen(Foreground,1.8){StartLineCap=PenLineCap.Round,EndLineCap=PenLineCap.Round,LineJoin=PenLineJoin.Round};
        dc.DrawGeometry(null,pen,shape);dc.Pop();dc.Pop();
    }
    internal static KatIcon Create(string kind,double size=22)=>new(){Kind=kind,Size=size,IsHitTestVisible=false,Focusable=false};
    internal static void Set(ContentControl button,string kind,double size=22){if(button.Content is KatIcon icon){icon.Kind=kind;icon.Size=size;}else button.Content=Create(kind,size);}
}
