using Kat.Core;
using System.IO;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Microsoft.Win32;

namespace Kat.Desktop;

internal sealed record ImageTranslationResult(OcrImage Image,OcrDocument Document,string Source,string Target,string Complete,bool Accurate,string Backend,bool Remote=false,Guid? HistoryId=null,bool ReadingOrderFallback=false);
internal sealed class ImagePreview:Window
{
    internal ImagePreview(Window owner,ImageTranslationResult result,Func<CancellationToken,Task<ImageOverlayPlan>> translate)
    {
        Owner=owner;Title=UiText.T("Photo translation");Width=Math.Min(850,owner.ActualWidth-20);Height=Math.Min(640,owner.ActualHeight-20);MinWidth=380;MinHeight=300;
        WindowStartupLocation=WindowStartupLocation.CenterOwner;ShowInTaskbar=false;WindowStyle=WindowStyle.None;ResizeMode=ResizeMode.NoResize;Background=Brushes.Black;Foreground=Brushes.White;
        var panel=new ImagePreviewSurface(this,result,translate,Close);
        Content=panel;Closing+=(_,e)=>{if(panel.IsBusy){e.Cancel=true;panel.CancelWork();}};
        PreviewKeyDown+=(_,e)=>{if(e.Key==System.Windows.Input.Key.Escape){e.Handled=true;if(panel.IsBusy)panel.CancelWork();else Close();}};
    }
}
/// Same verified image surface in main Image workspace and optional reader.
/// No overlay inference on merely changing view; remote extra region text
/// always requires the existing explicit confirmation.
internal sealed class ImagePreviewSurface:UserControl
{
    private readonly Window owner;
    internal bool IsBusy=>active!=null;
    internal void CancelWork()=>active?.Cancel();
    private readonly ImageTranslationResult result;
    private readonly Func<CancellationToken,Task<ImageOverlayPlan>> translate;
    private readonly Image display=new(){Stretch=Stretch.Uniform};
    private readonly Image sourceDisplay=new(){Stretch=Stretch.Uniform};
    private readonly ScrollViewer scroll=new(){HorizontalScrollBarVisibility=ScrollBarVisibility.Disabled,VerticalScrollBarVisibility=ScrollBarVisibility.Disabled,HorizontalContentAlignment=HorizontalAlignment.Left,VerticalContentAlignment=VerticalAlignment.Center};
    private readonly TextBox editor=new(){AcceptsReturn=true,TextWrapping=TextWrapping.Wrap,FontSize=22,BorderThickness=new Thickness(0),VerticalScrollBarVisibility=ScrollBarVisibility.Auto,Padding=new Thickness(12),MaxLength=200_000};
    private readonly TextBlock status=new(){Margin=new Thickness(8,3,8,7),TextWrapping=TextWrapping.Wrap,FontSize=13};
    private readonly Button overlay=new(){Content=UiText.T("On image")};
    private readonly Button original=new(){Content=UiText.T("Text")};
    private readonly Button independent=new(){Content=UiText.T("Translate each region separately…"),Visibility=Visibility.Collapsed};
    private readonly Button save=new(){IsEnabled=false};
    private readonly Button share=new(){IsEnabled=false,Visibility=NativeShare.BitmapAvailable?Visibility.Visible:Visibility.Collapsed};
    private readonly Button cancel=new(){Content=UiText.T("Cancel"),Visibility=Visibility.Collapsed};
    private readonly Button close=new(){Content=UiText.T("Done")};
    private readonly Button read=new();
    private readonly Button copy=new();
    private readonly Button zoom=new(){Content="100%"};
    private readonly KatIcon pronunciationIcon=KatIcon.Create("Speaker",22);
    private readonly TextBlock pronunciationLabel=new(){Text=UiText.T("Pronunciation"),VerticalAlignment=VerticalAlignment.Center,Margin=new Thickness(5,0,0,0)};
    private readonly Button zoomOut=new(),zoomIn=new(),speak=new(),resetEdits=new(){Content=UiText.T("Reset edited translation"),Visibility=Visibility.Collapsed};
    private readonly BitmapSource bitmap;
    private readonly Grid rightPane=new();
    private readonly Action<bool>? onViewChanged;
    private BitmapSource? rendered;
    private CancellationTokenSource? active;
    private bool overlaySelected;
    private string? renderedStatus;
    private ImageOverlayPlan? pendingIndependent;
    private ImageOverlayPlan? verifiedAssociation;
    private ImageOverlayPlan? displayedPlan;
    private Popup? regionPopup;
    private double scale=1;
    internal bool HasEdits=>editor.Text!=result.Complete;
    internal bool EditingText=>editor.IsKeyboardFocusWithin;
    internal ImagePreviewSurface(Window owner,ImageTranslationResult result,Func<CancellationToken,Task<ImageOverlayPlan>> translate,Action? dismiss=null,Action<string>? reader=null,
        Action<string>? speakText=null,bool startsOnImage=false,Action<bool>? modeChanged=null)
    {
        this.owner=owner;this.result=result;this.translate=translate;onViewChanged=modeChanged;overlaySelected=startsOnImage;Background=Brushes.Black;Foreground=Brushes.White;
        if(dismiss==null)close.Visibility=Visibility.Collapsed;
        if(reader==null)read.Visibility=Visibility.Collapsed;
        speak.Visibility=speakText==null?Visibility.Collapsed:Visibility.Visible;
        result.Image.Validate();
        bitmap=BitmapSource.Create(result.Image.Width,result.Image.Height,96,96,PixelFormats.Bgra32,null,result.Image.Bgra,result.Image.Width*4);bitmap.Freeze();
        sourceDisplay.Source=bitmap;display.Source=bitmap;
        foreach(var img in new[]{sourceDisplay,display}){img.HorizontalAlignment=HorizontalAlignment.Left;img.VerticalAlignment=VerticalAlignment.Center;}
        AutomationProperties.SetAutomationId(sourceDisplay,"ImageOriginalBitmap");AutomationProperties.SetName(sourceDisplay,UiText.T("Original image"));
        AutomationProperties.SetAutomationId(display,"ImagePreviewBitmap");AutomationProperties.SetName(display,UiText.T("Translated image"));
        AutomationProperties.SetAutomationId(editor,"ImageTranslationEditor");AutomationProperties.SetName(editor,UiText.T("Translated text"));
        editor.Text=result.Complete;
        void Icon(Button b,string kind,string text,double size=25){b.Style=(Style)FindResource("IconAction");b.Content=KatIcon.Create(kind,size);b.ToolTip=UiText.T(text);AutomationProperties.SetName(b,UiText.T(text));}
        Icon(save,"Download","Save image…");Icon(share,"Share","Share image…");Icon(read,"Expand","Read translation");Icon(copy,"Copy","Copy translation");Icon(speak,"Speaker","Pronunciation");
        var pronounce=new StackPanel{Orientation=Orientation.Horizontal};pronounce.Children.Add(pronunciationIcon);pronounce.Children.Add(pronunciationLabel);speak.Content=pronounce;
        Icon(zoomOut,"ZoomOut","Zoom out",21);Icon(zoomIn,"ZoomIn","Zoom in",21);AutomationProperties.SetName(zoom,UiText.T("Fit image"));
        var dock=new DockPanel{Margin=new Thickness(0,0,0,4)};
        var toolbar=new Grid{Margin=new Thickness(0,0,0,4)};
        toolbar.ColumnDefinitions.Add(new ColumnDefinition{Width=new GridLength(1,GridUnitType.Star)});toolbar.ColumnDefinitions.Add(new ColumnDefinition{Width=GridLength.Auto});
        var leftControls=new WrapPanel{VerticalAlignment=VerticalAlignment.Center};var rightControls=new WrapPanel{VerticalAlignment=VerticalAlignment.Center,HorizontalAlignment=HorizontalAlignment.Right};
        foreach(var (button,id) in new[]{(read,"ImageOverlayReadText"),(copy,"ImageOverlayCopyText"),(share,"ImageOverlayShare"),(save,"ImageOverlaySave"),(cancel,"ImageOverlayCancel"),(resetEdits,"ImageResetEdits"),(close,"ImageOverlayDone")})
        {AutomationProperties.SetAutomationId(button,id);leftControls.Children.Add(button);}
        foreach(var (button,id) in new[]{(zoomOut,"ImageZoomOut"),(zoom,"ImageOverlayZoom"),(zoomIn,"ImageZoomIn"),(original,"ImageOverlayOriginal"),(overlay,"ImageOverlayTranslate")})
        {AutomationProperties.SetAutomationId(button,id);rightControls.Children.Add(button);}
        toolbar.Children.Add(leftControls);Grid.SetColumn(rightControls,1);toolbar.Children.Add(rightControls);
        DockPanel.SetDock(toolbar,Dock.Top);dock.Children.Add(toolbar);
        DockPanel.SetDock(status,Dock.Top);dock.Children.Add(status);AutomationProperties.SetAutomationId(status,"ImageOverlayStatus");
        if(result.ReadingOrderFallback){
            var warning=new TextBlock{Text=UiText.T("Structure not confirmed. Ordinary reading order used."),Foreground=Brushes.Orange,FontSize=13,TextWrapping=TextWrapping.Wrap,Margin=new Thickness(8,3,8,7)};
            AutomationProperties.SetAutomationId(warning,"ImageReadingOrderFallback");DockPanel.SetDock(warning,Dock.Top);dock.Children.Add(warning);
        }

        AutomationProperties.SetAutomationId(independent,"ImageOverlayIndependent");DockPanel.SetDock(independent,Dock.Top);dock.Children.Add(independent);
        var split=new Grid();
        split.ColumnDefinitions.Add(new ColumnDefinition{Width=new GridLength(1,GridUnitType.Star),MinWidth=180});
        split.ColumnDefinitions.Add(new ColumnDefinition{Width=new GridLength(16)});
        split.ColumnDefinitions.Add(new ColumnDefinition{Width=new GridLength(1,GridUnitType.Star),MinWidth=180});
        var sourcePanel=new Border{Child=sourceDisplay,Margin=new Thickness(0,0,6,0),ClipToBounds=true};
        split.Children.Add(sourcePanel);
        var divider=new GridSplitter{HorizontalAlignment=HorizontalAlignment.Stretch,VerticalAlignment=VerticalAlignment.Stretch,ResizeDirection=GridResizeDirection.Columns,ResizeBehavior=GridResizeBehavior.PreviousAndNext,
            Background=new SolidColorBrush(Color.FromRgb(20,25,11)),Width=16,Cursor=System.Windows.Input.Cursors.SizeWE};
        AutomationProperties.SetAutomationId(divider,"ImageDivider");AutomationProperties.SetName(divider,UiText.T("Image pane sizes"));Grid.SetColumn(divider,1);split.Children.Add(divider);
        var textDock=new DockPanel{Background=Brushes.Black};DockPanel.SetDock(speak,Dock.Bottom);textDock.Children.Add(speak);textDock.Children.Add(editor);
        AutomationProperties.SetAutomationId(speak,"ImagePronunciation");
        scroll.Content=display;rightPane.Children.Add(scroll);rightPane.Children.Add(textDock);
        Grid.SetColumn(rightPane,2);split.Children.Add(rightPane);dock.Children.Add(split);Content=dock;
        rightPane.SizeChanged+=(_,_)=>Fit();
        // Mac: 100% is the geometry fit of the complete image into its current
        // pane, not native pixel size. Base zoom on the actual pane, not the
        // ScrollViewer viewport (which is zero on switching from hidden text
        // and changes when scrollbars appear).
        void Fit(){
            double width=rightPane.ActualWidth,height=rightPane.ActualHeight;
            if(width<=0||height<=0||!double.IsFinite(width)||!double.IsFinite(height))return;
            double fit=Math.Min(width/bitmap.PixelWidth,height/bitmap.PixelHeight);
            display.Width=bitmap.PixelWidth*fit*scale;display.Height=bitmap.PixelHeight*fit*scale;
        }
        display.MouseLeftButtonUp+=(_,e)=>{if(rendered!=null&&displayedPlan!=null)ShowRegionAt(e.GetPosition(display));};
        void View(bool image,bool remember){
            CloseRegion();overlaySelected=image;scroll.Visibility=image?Visibility.Visible:Visibility.Collapsed;textDock.Visibility=image?Visibility.Collapsed:Visibility.Visible;
            foreach(var b in new[]{zoomOut,zoom,zoomIn})b.Visibility=image?Visibility.Visible:Visibility.Collapsed;
            var accent=(Brush)FindResource("Accent");var dark=new SolidColorBrush(Color.FromRgb(20,23,13));var surface=new SolidColorBrush(Color.FromRgb(32,32,32));
            overlay.Background=image?accent:surface;overlay.Foreground=image?dark:Brushes.White;original.Background=!image?accent:surface;original.Foreground=!image?dark:Brushes.White;
            if(remember)onViewChanged?.Invoke(image);
            if(image)Fit();
        }
        void SetZoom(double value){
            CloseRegion();scale=Math.Clamp(value,1,6);
            scroll.HorizontalScrollBarVisibility=scroll.VerticalScrollBarVisibility=scale>1?ScrollBarVisibility.Auto:ScrollBarVisibility.Disabled;
            if(scale==1){scroll.ScrollToHorizontalOffset(0);scroll.ScrollToVerticalOffset(0);}
            Fit();zoom.Content=(int)(100*scale)+"%";zoomOut.IsEnabled=scale>1;zoomIn.IsEnabled=scale<6;
        }
        void Changed(){
            if(active!=null)return;
            CloseRegion();rendered=null;displayedPlan=null;renderedStatus=null;pendingIndependent=null;independent.Visibility=Visibility.Collapsed;display.Source=bitmap;RefreshFileActions();
            resetEdits.Visibility=HasEdits?Visibility.Visible:Visibility.Collapsed;
            status.Text=HasEdits?UiText.T("Edited text. Image placement is checked before rendering."):UiText.T("Translation complete");
        }
        editor.TextChanged+=(_,_)=>Changed();resetEdits.Click+=(_,_)=>editor.Text=result.Complete;
        status.Text=UiText.T("Original · ")+result.Image.Width+" × "+result.Image.Height+" px · "+result.Document.Lines.Count+" text regions";
        overlay.Click+=async(_,_)=>{View(true,true);await ShowOverlay();};
        independent.Click+=(_,_)=>ShowIndependent();
        original.Click+=(_,_)=>{View(false,true);status.Text=HasEdits?UiText.T("Edited text. Image placement is checked before rendering."):UiText.T("Translation complete");};
        cancel.Click+=(_,_)=>CancelWork();close.Click+=(_,_)=>dismiss?.Invoke();read.Click+=(_,_)=>reader?.Invoke(editor.Text);speak.Click+=(_,_)=>speakText?.Invoke(editor.Text);
        copy.Click+=(_,_)=>{try{if(!string.IsNullOrWhiteSpace(editor.Text))Clipboard.SetText(editor.Text);}catch(System.Runtime.InteropServices.COMException){status.Text=UiText.T("Clipboard busy. Try again.");}};
        zoom.Click+=(_,_)=>SetZoom(1);zoomOut.Click+=(_,_)=>SetZoom(scale/1.5);zoomIn.Click+=(_,_)=>SetZoom(scale*1.5);
        save.Click+=async(_,_)=>{if(active==null){if(rendered==null)await ShowOverlay();if(rendered!=null)Save();}};
        share.Click+=async(_,_)=>{if(active==null){if(rendered==null)await ShowOverlay();if(rendered!=null&&!NativeShare.ShowBitmap(owner,rendered))status.Text=UiText.T("Windows image sharing is unavailable. Use Save instead.");}};
        Unloaded+=(_,_)=>{CloseRegion();CancelWork();};
        View(startsOnImage,false);SetZoom(1);RefreshFileActions();
    }
    internal void UpdateSpeechState(bool playing,bool available){
        pronunciationIcon.Kind=playing?"SpeakerOff":"Speaker";pronunciationLabel.Text=UiText.T(playing?"Stop pronunciation":"Pronunciation");speak.IsEnabled=available;
        AutomationProperties.SetName(speak,UiText.T(playing?"Stop pronunciation":"Pronunciation"));
    }
    private string[]? EditedLabels(){
        if(!HasEdits||string.IsNullOrWhiteSpace(editor.Text))return null;
        if(result.Document.Lines.Count==1)return new[]{editor.Text};
        // Explicit paragraphs may replace an already verified one-to-one
        // association, as on Mac. A changed count or unknown original mapping
        // must never guess line placement.
        if(verifiedAssociation is not {FullAligned:true})return null;
        var paragraphs=System.Text.RegularExpressions.Regex.Split(editor.Text.Replace("\r\n","\n"),@"\n[ \t]*\n").Select(p=>p.Trim()).ToArray();
        return paragraphs.Length==result.Document.Lines.Count&&paragraphs.All(p=>p.Length>0)?paragraphs:null;
    }
    private void RefreshFileActions(){
        bool ready=active==null&&!string.IsNullOrWhiteSpace(editor.Text)&&(!HasEdits||EditedLabels()!=null);
        save.IsEnabled=ready;share.IsEnabled=ready&&NativeShare.BitmapAvailable;
    }
    internal Task PrepareInitialOverlay()=>overlaySelected||result.Document.Lines.Count==1?ShowOverlay():Task.CompletedTask;
    private async Task ShowOverlay()
    {
        if(active!=null)return;
        if(rendered!=null){display.Source=rendered;RefreshFileActions();status.Text=renderedStatus??UiText.T("Translation complete");return;}
        if(pendingIndependent!=null){independent.Visibility=Visibility.Visible;status.Text=UiText.T("Full translation could not be matched safely to individual regions. Use the complete text or explicitly choose separate region translation.");return;}
        if(string.IsNullOrWhiteSpace(editor.Text)){status.Text=UiText.T("Translation text is empty.");return;}
        var editedLabels=EditedLabels();if(HasEdits&&editedLabels==null){status.Text=UiText.T("Edited paragraphs cannot be matched safely to image regions. Use edited text or reset edits.");return;}
        if(!HasEdits&&result.Remote&&result.Document.Lines.Count>1&&KatDialog.Show(owner,UiText.T("Send the recognized text of individual image regions again to ChatGPT to match the translated image? The image itself stays local."),UiText.T("Online translation"),MessageBoxButton.YesNo)!=MessageBoxResult.Yes)return;
        using var token=new CancellationTokenSource();active=token;overlay.IsEnabled=original.IsEnabled=save.IsEnabled=share.IsEnabled=false;editor.IsReadOnly=true;cancel.Visibility=Visibility.Visible;cancel.IsEnabled=true;
        status.Text=UiText.T(result.Remote?"Matching recognized region text with ChatGPT…":"Translating recognized regions locally…")+" · "+result.Backend;
        try
        {
            // Edits with proven region association need no model or network call. They are
            // rendered from this explicit user text; old history is not changed.
            var plan=editedLabels!=null?new ImageOverlayPlan(editedLabels,true,result.Backend,"edited"):
                result.Document.Lines.Count==1?ImageOverlayPolicy.Plan(result.Complete,new[]{result.Complete},result.Backend):await translate(token.Token);
            token.Token.ThrowIfCancellationRequested();var labels=plan.Labels;
            if(labels.Count!=result.Document.Lines.Count||labels.Any(string.IsNullOrWhiteSpace))
                throw new InvalidDataException("Translation regions do not align.");
            if(!plan.FullAligned){
                pendingIndependent=plan;independent.Visibility=Visibility.Visible;
                status.Text=UiText.T("Full translation could not be matched safely to individual regions. Use the complete text or explicitly choose separate region translation.");return;
            }
            rendered=Render(labels);token.Token.ThrowIfCancellationRequested();
            ShowRendered(plan);
        }
        catch(OperationCanceledException){status.Text=UiText.T("Cancelled. Original retained.");}
        catch(IndexInitializationException e){status.Text=UiText.IndexReason(e.Message);}
        catch(PlanException e){status.Text=UiText.T(e.Message)+" · "+UiText.T("Original and complete text retained.");}
        catch(Exception){status.Text=UiText.T("Translated image unavailable. Original and complete text retained.");}
        finally{active=null;overlay.IsEnabled=original.IsEnabled=true;editor.IsReadOnly=false;cancel.Visibility=Visibility.Collapsed;cancel.IsEnabled=false;RefreshFileActions();}
    }
    private void ShowIndependent()
    {
        if(active!=null||pendingIndependent is not { } plan||HasEdits)return;
        try{rendered=Render(plan.Labels);ShowRendered(plan);RefreshFileActions();}
        catch(Exception){status.Text=UiText.T("Translated image unavailable. Original and complete text retained.");}
    }
    private void ShowRendered(ImageOverlayPlan plan)
    {
        CloseRegion();display.Source=rendered;displayedPlan=plan;independent.Visibility=Visibility.Collapsed;
        if(!HasEdits&&plan.FullAligned)verifiedAssociation=plan;
        renderedStatus=plan.Association=="edited"?UiText.T("Rendered with your edited text."):
            plan.Association=="anchors"?UiText.T("Full translation matched by distinct text anchors. Review important text."):
            !plan.FullAligned?UiText.T("Line-by-line translation; compare with full text."):UiText.T("Translation complete");
        if(LocalHistory.Options.Diagnostics)renderedStatus+=" · "+plan.Labels.Count+" "+UiText.T("text regions")+" · "+plan.Backend;
        // Never attach an edited view to the earlier unedited history entry,
        // nor run inference or make an extra network request for history.
        if(!HasEdits&&result.HistoryId is Guid id&&rendered!=null&&!LocalHistory.AttachTranslatedImage(id,()=>HistoryMedia.Image(rendered)))
            renderedStatus+=UiText.T(" · History unavailable");
        status.Text=renderedStatus;
    }
    private void CloseRegion(){if(regionPopup!=null){regionPopup.IsOpen=false;regionPopup=null;}}
    private void ShowRegionAt(Point position)
    {
        if(displayedPlan is not { } plan||display.ActualWidth<=0||display.ActualHeight<=0)return;
        double x=position.X/display.ActualWidth*bitmap.PixelWidth,y=position.Y/display.ActualHeight*bitmap.PixelHeight;
        var regions=result.Document.PaintRegions(bitmap.PixelWidth,bitmap.PixelHeight);
        int selected=Enumerable.Range(0,regions.Count).Where(i=>x>=regions[i].Left&&x<=regions[i].Right&&y>=regions[i].Top&&y<=regions[i].Bottom)
            .OrderBy(i=>(long)(regions[i].Right-regions[i].Left)*(regions[i].Bottom-regions[i].Top)).DefaultIfEmpty(-1).First();
        if(selected<0||selected>=plan.Labels.Count)return;
        CloseRegion();
        var text=new TextBox{Text=plan.Labels[selected],IsReadOnly=true,TextWrapping=TextWrapping.Wrap,FontSize=20,BorderThickness=new Thickness(0),
            Background=Brushes.Transparent,VerticalScrollBarVisibility=ScrollBarVisibility.Auto,MaxHeight=280,Padding=new Thickness(8)};
        AutomationProperties.SetAutomationId(text,"ImageRegionText");AutomationProperties.SetName(text,UiText.T("Translated text"));
        var close=new Button{Content=KatIcon.Create("Close",18),Style=(Style)FindResource("IconAction"),Width=32,Height=32,HorizontalAlignment=HorizontalAlignment.Right};
        AutomationProperties.SetAutomationId(close,"ImageRegionClose");AutomationProperties.SetName(close,UiText.T("Close"));
        var panel=new DockPanel();DockPanel.SetDock(close,Dock.Top);panel.Children.Add(close);panel.Children.Add(text);
        var popup=new Popup{PlacementTarget=display,Placement=PlacementMode.MousePoint,StaysOpen=false,AllowsTransparency=true,
            Child=new Border{Child=panel,Width=Math.Clamp(rightPane.ActualWidth,260,420),MaxHeight=350,CornerRadius=new CornerRadius(10),Padding=new Thickness(8),
                Background=new SolidColorBrush(Color.FromRgb(32,32,32)),BorderBrush=new SolidColorBrush(Color.FromRgb(66,66,66)),BorderThickness=new Thickness(1)}};
        regionPopup=popup;popup.Closed+=(_,_)=>{if(ReferenceEquals(regionPopup,popup))regionPopup=null;};
        close.Click+=(_,_)=>CloseRegion();text.PreviewKeyDown+=(_,e)=>{if(e.Key==System.Windows.Input.Key.Escape){CloseRegion();e.Handled=true;}};
        popup.IsOpen=true;text.Focus();
    }
    private BitmapSource Render(IReadOnlyList<string> labels)
    {
        var regions=result.Document.PaintRegions(bitmap.PixelWidth,bitmap.PixelHeight);
        var visual=new DrawingVisual();
        using(var dc=visual.RenderOpen())
        {
            dc.DrawImage(bitmap,new Rect(0,0,bitmap.PixelWidth,bitmap.PixelHeight));
            var placements=new List<(Rect Bounds,FormattedText Text,Brush Fill)>();
            for(int i=0;i<labels.Count;i++)
            {
                var line=regions[i];
                Rect bounds=new(line.Left,line.Top,line.Right-line.Left,line.Bottom-line.Top);
                if(bounds.Width<=0||bounds.Height<=0||bounds.Left<0||bounds.Top<0||bounds.Right>bitmap.PixelWidth||bounds.Bottom>bitmap.PixelHeight)
                    throw new InvalidDataException("OCR bounds invalid.");
                // Only paint inside the actual bounded recognized region with edge padding. Preserve all
                // other pixels and never clip translated text silently.
                var palette=OverlayPalette.Colors(result.Image,line);
                var ink=new SolidColorBrush(palette.Ink==255?Colors.White:Colors.Black);ink.Freeze();
                var fill=new SolidColorBrush(Color.FromRgb(palette.Red,palette.Green,palette.Blue));fill.Freeze();
                string text=string.Join(" ",labels[i].Split((char[]?)null,StringSplitOptions.RemoveEmptyEntries));
                double size=Math.Min(72,bounds.Height*.7);FormattedText? formatted=null;
                for(;size>=6;size-=1)
                {
                    formatted=new FormattedText(text,System.Globalization.CultureInfo.InvariantCulture,FlowDirection.LeftToRight,
                        new Typeface("Segoe UI"),size,ink,1){MaxTextWidth=Math.Max(1,bounds.Width-4)};
                    if(formatted.Height<=bounds.Height-2&&formatted.Width<=bounds.Width-4)break;
                }
                if(size<6||formatted==null)throw new InvalidDataException("Text will not fit the region.");
                placements.Add((bounds,formatted,fill));
            }
            // Paint all masks first, so a later adjacent mask cannot erase
            // earlier translated glyphs. Preserve every pixel outside regions.
            foreach(var item in placements)dc.DrawRectangle(item.Fill,null,item.Bounds);
            foreach(var item in placements){
                var bounds=item.Bounds;
                dc.PushClip(new RectangleGeometry(bounds));
                dc.DrawText(item.Text,new Point(bounds.Left+2,bounds.Top+Math.Max(1,(bounds.Height-item.Text.Height)/2)));
                dc.Pop();
            }
        }
        var output=new RenderTargetBitmap(bitmap.PixelWidth,bitmap.PixelHeight,96,96,PixelFormats.Pbgra32);
        output.Render(visual);output.Freeze();
        // WPF's Pbgra render may round color/alpha on untouched pixels.
        // Explicitly composite only the verified OCR rectangles back into an
        // exact clone of source pixels, preserving every outside byte.
        var converted=new FormatConvertedBitmap(output,PixelFormats.Bgra32,null,0);
        byte[] replacement=new byte[result.Image.Bgra.Length];converted.CopyPixels(replacement,bitmap.PixelWidth*4,0);
        byte[] pixels=(byte[])result.Image.Bgra.Clone();
        foreach(var line in regions)
            for(int y=line.Top;y<line.Bottom;y++)
            {
                int offset=(y*bitmap.PixelWidth+line.Left)*4;
                Buffer.BlockCopy(replacement,offset,pixels,offset,(line.Right-line.Left)*4);
            }
        var exact=BitmapSource.Create(bitmap.PixelWidth,bitmap.PixelHeight,96,96,PixelFormats.Bgra32,null,pixels,bitmap.PixelWidth*4);exact.Freeze();return exact;
    }
    private void Save()
    {
        if(rendered==null)return;
        var path=new SaveFileDialog{Filter="PNG image (*.png)|*.png",DefaultExt=".png",AddExtension=true,OverwritePrompt=true,FileName="kat-translation.png"};
        if(path.ShowDialog(owner)!=true)return;
        try{
            var encoder=new PngBitmapEncoder();encoder.Frames.Add(BitmapFrame.Create(rendered));using var file=new FileStream(path.FileName,FileMode.Create,FileAccess.Write,FileShare.None);encoder.Save(file);status.Text=UiText.T("Translated image saved.");
        }catch(IOException){status.Text=UiText.T("Image could not be saved.");}catch(UnauthorizedAccessException){status.Text=UiText.T("Image destination unavailable.");}
    }
}
