using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;

namespace Kat.Desktop;

/// <summary>Application-owned alerts only. Native file/security pickers remain native.
/// The result starts closed: only a deliberate affirmative button can return Yes.
/// Body text is already localized by its caller and is never rewritten here.</summary>
internal sealed class KatDialog : Window
{
    internal MessageBoxResult Result { get; private set; }
    private readonly Button safeButton;
    private bool initialFocus=true;

    internal static MessageBoxResult Show(string text,string caption="Kat translator")=>Show(null,text,caption);
    internal static MessageBoxResult Show(Window? owner,string text,string caption="Kat translator",
        MessageBoxButton buttons=MessageBoxButton.OK,MessageBoxImage icon=MessageBoxImage.None,MessageBoxResult defaultResult=MessageBoxResult.None)
    {
        // A late async completion must not revive a closed/hidden owner or approve work.
        if(owner!=null&&!owner.IsVisible)return DismissedResult(buttons);
        var dialog=new KatDialog(owner,text,caption,buttons,icon,defaultResult);
        dialog.ShowDialog();return dialog.Result;
    }

    internal static MessageBoxResult DismissedResult(MessageBoxButton buttons)=>buttons switch{
        MessageBoxButton.OK=>MessageBoxResult.OK,
        MessageBoxButton.YesNo=>MessageBoxResult.No,
        MessageBoxButton.OKCancel or MessageBoxButton.YesNoCancel=>MessageBoxResult.Cancel,
        _=>throw new ArgumentOutOfRangeException(nameof(buttons))
    };

    internal KatDialog(Window? owner,string text,string caption,MessageBoxButton buttons=MessageBoxButton.OK,
        MessageBoxImage icon=MessageBoxImage.None,MessageBoxResult defaultResult=MessageBoxResult.None)
    {
        Result=DismissedResult(buttons);
        // Retain the MessageBox call contract, but never default a consent to Yes.
        if(defaultResult is not (MessageBoxResult.None or MessageBoxResult.No or MessageBoxResult.Cancel or MessageBoxResult.OK))
            throw new ArgumentOutOfRangeException(nameof(defaultResult),"Consent cannot default to Yes.");
        Title=caption;WindowStyle=WindowStyle.None;ResizeMode=ResizeMode.NoResize;
        AllowsTransparency=true;Background=Brushes.Transparent;Foreground=(Brush)FindResource("PrimaryText");
        FontFamily=(FontFamily)FindResource("KatFont");FontSize=15;UseLayoutRounding=true;SnapsToDevicePixels=true;
        Topmost=false;ShowInTaskbar=owner==null;ShowActivated=owner==null||owner.IsActive;
        if(owner!=null)Owner=owner;
        WindowStartupLocation=owner==null?WindowStartupLocation.CenterScreen:WindowStartupLocation.CenterOwner;
        var area=WorkArea(owner);
        double availableWidth=area.Width-32,availableHeight=area.Height-32;
        if(owner!=null&&owner.ActualWidth>0&&owner.ActualHeight>0){availableWidth=Math.Min(availableWidth,owner.ActualWidth-24);availableHeight=Math.Min(availableHeight,owner.ActualHeight-24);}
        Width=Math.Max(180,Math.Min(520,availableWidth));MaxWidth=Width;
        MaxHeight=Math.Max(180,availableHeight);SizeToContent=SizeToContent.Height;
        KeyboardNavigation.SetTabNavigation(this,KeyboardNavigationMode.Cycle);
        AutomationProperties.SetAutomationId(this,"KatDialog");AutomationProperties.SetName(this,caption);

        var grid=new Grid{Margin=new Thickness(24)};
        grid.RowDefinitions.Add(new RowDefinition{Height=GridLength.Auto});
        grid.RowDefinitions.Add(new RowDefinition{Height=new GridLength(1,GridUnitType.Star)});
        grid.RowDefinitions.Add(new RowDefinition{Height=GridLength.Auto});
        var header=new DockPanel{LastChildFill=true,Margin=new Thickness(0,0,0,16)};
        var close=new Button{Content=KatIcon.Create("Close",18),Style=(Style)FindResource("IconAction"),
            Width=32,Height=32,Margin=new Thickness(12,-4,-8,0),Foreground=(Brush)FindResource("Muted")};
        AutomationProperties.SetAutomationId(close,"DialogClose");AutomationProperties.SetName(close,UiText.T("Close"));close.ToolTip=UiText.T("Close");
        close.Click+=(_,_)=>Close();DockPanel.SetDock(close,Dock.Right);header.Children.Add(close);
        var title=new TextBlock{Text=caption,FontSize=18,FontWeight=FontWeights.SemiBold,TextWrapping=TextWrapping.Wrap,VerticalAlignment=VerticalAlignment.Center};
        AutomationProperties.SetAutomationId(title,"DialogTitle");header.Children.Add(title);grid.Children.Add(header);
        title.MouseLeftButtonDown+=(_,e)=>{if(e.ButtonState==MouseButtonState.Pressed){DragMove();e.Handled=true;}};
        var body=new TextBlock{Text=text,TextWrapping=TextWrapping.Wrap,FontSize=15,FontWeight=FontWeights.Normal,LineHeight=23};
        AutomationProperties.SetAutomationId(body,"DialogBody");AutomationProperties.SetName(body,text);
        var scroll=new ScrollViewer{Content=body,VerticalScrollBarVisibility=ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility=ScrollBarVisibility.Disabled,HorizontalContentAlignment=HorizontalAlignment.Stretch,Padding=new Thickness(0,0,8,0),Focusable=true};
        AutomationProperties.SetAutomationId(scroll,"DialogScroll");AutomationProperties.SetName(scroll,caption);
        Grid.SetRow(scroll,1);grid.Children.Add(scroll);
        var actions=new WrapPanel{HorizontalAlignment=HorizontalAlignment.Right,Margin=new Thickness(0,20,0,0)};
        Button Add(string label,MessageBoxResult value,bool primary){
            var button=new Button{Content=label,MinWidth=88,MinHeight=36,Padding=new Thickness(16,8,16,8),
                Margin=new Thickness(8,0,0,0),FontSize=15,FontWeight=FontWeights.SemiBold,FocusVisualStyle=null};
            if(primary){button.Background=(Brush)FindResource("Accent");button.Foreground=(Brush)FindResource("Panel");}
            else button.Foreground=(Brush)FindResource("PrimaryText");
            AutomationProperties.SetAutomationId(button,"Dialog"+value);AutomationProperties.SetName(button,label);
            button.Click+=(_,_)=>{Result=value;Close();};actions.Children.Add(button);return button;
        }
        if(buttons==MessageBoxButton.OK){safeButton=Add(UiText.T("OK"),MessageBoxResult.OK,true);}
        else{
            safeButton=buttons==MessageBoxButton.YesNo?Add(UiText.T("No"),MessageBoxResult.No,false):Add(UiText.T("Cancel"),MessageBoxResult.Cancel,false);
            if(buttons==MessageBoxButton.YesNoCancel)Add(UiText.T("No"),MessageBoxResult.No,false);
            Add(buttons==MessageBoxButton.OKCancel?UiText.T("OK"):UiText.T("Yes"),buttons==MessageBoxButton.OKCancel?MessageBoxResult.OK:MessageBoxResult.Yes,true);
        }
        safeButton.IsDefault=true;safeButton.IsCancel=true;FocusManager.SetFocusedElement(this,safeButton);
        Grid.SetRow(actions,2);grid.Children.Add(actions);
        // Auto-sized header/actions with a constrained body keep long manifests scrollable,
        // even at narrow widths or per-monitor high DPI. Buttons never scroll off-screen.
        header.Measure(new Size(Math.Max(1,Width-50),double.PositiveInfinity));
        actions.Measure(new Size(Math.Max(1,Width-50),double.PositiveInfinity));
        scroll.MaxHeight=Math.Max(24,MaxHeight-50-header.DesiredSize.Height-actions.DesiredSize.Height);
        Content=new Border{CornerRadius=new CornerRadius(14),BorderThickness=new Thickness(1),BorderBrush=(Brush)FindResource("SubtleBorder"),
            Background=(Brush)FindResource("RaisedPanel"),Child=grid};
        PreviewKeyDown+=(_,e)=>{if(e.Key==Key.Escape){Close();e.Handled=true;}};
        Loaded+=(_,_)=>FocusSafeAction();Activated+=(_,_)=>FocusSafeAction();
    }
    private void FocusSafeAction(){if(initialFocus&&IsActive){initialFocus=false;safeButton.Focus();}}

    private static Size WorkArea(Window? owner)
    {
        if(owner!=null){
            var source=PresentationSource.FromVisual(owner);
            var handle=new WindowInteropHelper(owner).Handle;
            if(handle!=IntPtr.Zero&&source?.CompositionTarget!=null){
                var info=new MonitorInfo{Size=Marshal.SizeOf<MonitorInfo>()};
                if(GetMonitorInfo(MonitorFromWindow(handle,2),ref info)){
                    var transform=source.CompositionTarget.TransformFromDevice;
                    var rect=Rect.Transform(new Rect(info.Work.Left,info.Work.Top,info.Work.Right-info.Work.Left,info.Work.Bottom-info.Work.Top),transform);
                    return rect.Size;
                }
            }
        }
        return SystemParameters.WorkArea.Size;
    }
    [StructLayout(LayoutKind.Sequential)] private struct NativeRect{public int Left,Top,Right,Bottom;}
    [StructLayout(LayoutKind.Sequential)] private struct MonitorInfo{public int Size;public NativeRect Monitor,Work;public uint Flags;}
    [DllImport("user32.dll")] private static extern IntPtr MonitorFromWindow(IntPtr window,uint flags);
    [DllImport("user32.dll",CharSet=CharSet.Auto)] [return:MarshalAs(UnmanagedType.Bool)] private static extern bool GetMonitorInfo(IntPtr monitor,ref MonitorInfo info);
}
