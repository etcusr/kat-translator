using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace Kat.Desktop;

/// Explicit reader for already verified retained media, matching Mac's
/// fit/1.5x...4x zoom. No inference, copy, saving or external sharing.
internal sealed class HistoryImageReader:Window
{
    internal HistoryImageReader(Window owner,string title,BitmapSource bitmap)
    {
        Owner=owner;Title=title;Width=Math.Min(720,owner.ActualWidth);Height=Math.Min(560,owner.ActualHeight);
        MinWidth=300;MinHeight=240;WindowStyle=WindowStyle.None;ResizeMode=ResizeMode.NoResize;WindowStartupLocation=WindowStartupLocation.CenterOwner;
        ShowInTaskbar=false;Background=Brushes.Black;Foreground=Brushes.White;
        FontFamily=(FontFamily)FindResource("KatFont");FontSize=16;
        var panel=new DockPanel{Margin=new Thickness(10)};
        var header=new DockPanel{Margin=new Thickness(0,0,0,8)};
        Button Icon(string kind,string label,string id){
            var b=new Button{Content=KatIcon.Create(kind,21),Style=(Style)FindResource("IconAction"),Width=36,Height=36};
            AutomationProperties.SetAutomationId(b,id);AutomationProperties.SetName(b,UiText.T(label));b.ToolTip=UiText.T(label);return b;
        }
        var close=Icon("Close","Close","HistoryImageClose");close.Click+=(_,_)=>Close();DockPanel.SetDock(close,Dock.Right);header.Children.Add(close);
        var zoomPanel=new StackPanel{Orientation=Orientation.Horizontal};DockPanel.SetDock(zoomPanel,Dock.Right);header.Children.Add(zoomPanel);
        var minus=Icon("ZoomOut","Zoom out","HistoryImageZoomOut");var plus=Icon("ZoomIn","Zoom in","HistoryImageZoomIn");
        var reset=new Button{Content="100%",Style=(Style)FindResource("IconAction"),MinWidth=56};
        AutomationProperties.SetAutomationId(reset,"HistoryImageZoomPercent");AutomationProperties.SetName(reset,UiText.T("Fit image"));
        zoomPanel.Children.Add(minus);zoomPanel.Children.Add(reset);zoomPanel.Children.Add(plus);
        header.Children.Add(new TextBlock{Text=title,FontWeight=FontWeights.SemiBold,FontSize=16,VerticalAlignment=VerticalAlignment.Center,TextWrapping=TextWrapping.Wrap});
        DockPanel.SetDock(header,Dock.Top);panel.Children.Add(header);
        var root=new Grid{ClipToBounds=true};
        var image=new Image{Source=bitmap,Stretch=Stretch.Uniform,HorizontalAlignment=HorizontalAlignment.Center,VerticalAlignment=VerticalAlignment.Center};
        AutomationProperties.SetAutomationId(image,"HistoryImageBitmap");AutomationProperties.SetName(image,title);
        var scroll=new ScrollViewer{Content=new Border{Child=image,Background=Brushes.White},HorizontalContentAlignment=HorizontalAlignment.Center,VerticalContentAlignment=VerticalAlignment.Center};
        root.Children.Add(scroll);panel.Children.Add(root);double zoom=1;
        void Fit(){
            if(root.ActualWidth<=0||root.ActualHeight<=0)return;
            double scale=Math.Min(root.ActualWidth/bitmap.PixelWidth,root.ActualHeight/bitmap.PixelHeight);
            image.Width=bitmap.PixelWidth*scale*zoom;image.Height=bitmap.PixelHeight*scale*zoom;
        }
        void Set(double value){
            zoom=Math.Clamp(value,1,4);
            scroll.HorizontalScrollBarVisibility=scroll.VerticalScrollBarVisibility=zoom>1?ScrollBarVisibility.Auto:ScrollBarVisibility.Disabled;
            if(zoom==1){scroll.ScrollToHorizontalOffset(0);scroll.ScrollToVerticalOffset(0);}
            reset.Content=(int)(zoom*100)+"%";AutomationProperties.SetHelpText(reset,(int)(zoom*100)+"%");
            minus.IsEnabled=zoom>1;plus.IsEnabled=zoom<4;Fit();
        }
        root.SizeChanged+=(_,_)=>Fit();minus.Click+=(_,_)=>Set(zoom-.5);plus.Click+=(_,_)=>Set(zoom+.5);reset.Click+=(_,_)=>Set(1);
        PreviewKeyDown+=(_,e)=>{if(e.Key==System.Windows.Input.Key.Escape){Close();e.Handled=true;}};
        Content=new Border{Child=panel,CornerRadius=new CornerRadius(14),Background=Brushes.Black,BorderBrush=new SolidColorBrush(Color.FromRgb(56,56,56)),BorderThickness=new Thickness(1)};
        Set(1);
    }
}
