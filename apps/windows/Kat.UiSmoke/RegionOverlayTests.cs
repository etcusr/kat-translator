using Kat.Core;
using Kat.Desktop;
using System.Diagnostics;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Media.Imaging;

internal static partial class Program
{
    static void RegionOverlay(MainWindow owner)
    {
        const int width=960,height=360;
        var pixels=new byte[width*height*4];
        Array.Fill(pixels,(byte)255);
        var source=new OcrImage(width,height,pixels);
        var document=new OcrDocument([new(35,20,390,95,"Hello"),new(160,160,770,250,"See you!")]);
        var result=new ImageTranslationResult(source,document,"en","ru","Привет\n\nДо встречи!",false,"local",ScreenRegion:true);
        Check(ImageTranslationResult.RegionInput(document)=="Hello\n\nSee you!","Region delimiters lost.");
        Check(result.CapturedOverlay()?.Labels.SequenceEqual(["Привет","До встречи!"])==true
            &&(result with{Remote=true}).CapturedOverlay()==null
            &&(result with{ScreenRegion=false}).CapturedOverlay()==null
            &&(result with{Complete="merged"}).CapturedOverlay()==null,"Unsafe screen capture labels.");
        int calls=0,modeWrites=0,images=0;
        string? copiedText=null;
        BitmapSource? copiedImage=null;
        void Observe(IDataObject data)
        {
            // Inspect the exact WPF formats without touching the user's clipboard.
            var payload=(DataObject)data;
            if(payload.ContainsImage()){
                Check(payload.GetDataPresent("PNG",false)&&!payload.ContainsText(),"Missing PNG or mixed clipboard types.");
                copiedImage=payload.GetImage();
                images++;
            }else copiedText=payload.GetText();
        }
        Task<ImageOverlayPlan> Unexpected(CancellationToken token){
            calls++;
            throw new Exception("A view change translated the same image twice.");
        }
        var preview=new ImagePreviewSurface(owner,result,Unexpected,modeChanged:_=>modeWrites++,publishClipboard:Observe);
        var window=new Window{Owner=owner,Content=preview,Width=780,Height=440,ShowInTaskbar=false};
        T Find<T>(string id) where T:FrameworkElement=>Descendants(window).OfType<T>().Single(x=>AutomationProperties.GetAutomationId(x)==id);
        void WaitForIdle(){
            var time=Stopwatch.StartNew();
            while(preview.IsBusy){
                Flush();
                if(time.ElapsedMilliseconds>10000)throw new TimeoutException("Image copy did not finish.");
                Thread.Sleep(2);
            }
            Flush();
        }
        try{
            window.Show();Flush();
            var copy=Find<Button>("ImageOverlayCopyImage");
            var editor=Find<TextBox>("ImageTranslationEditor");
            var display=Find<Image>("ImagePreviewBitmap");
            var original=Find<Image>("ImageOriginalBitmap");
            var divider=Find<GridSplitter>("ImageDivider");
            var compare=Find<Button>("ImageOverlayCompare");
            Check(!copy.IsEnabled&&display.IsVisible&&!editor.IsVisible&&!original.IsVisible&&!divider.IsVisible,"Original offered for copy before render.");
            preview.PrepareInitialOverlay().GetAwaiter().GetResult();Flush();
            Check(copy.IsEnabled&&compare.IsVisible&&display.ActualWidth>window.ActualWidth*.75,"Alt+2 did not fit a single translated image.");
            var rendered=(BitmapSource)display.Source;
            double single=display.ActualWidth;
            Check(!ImageInput.FromBitmap(rendered).Bgra.SequenceEqual(source.Bgra),"Original shown as translation.");
            Click(compare);Flush();
            Check(original.IsVisible&&display.IsVisible&&divider.IsVisible&&display.ActualWidth<single*.8,"Could not compare against the original.");
            Click(Find<Button>("ImageZoomIn"));Flush();
            Click(copy);WaitForIdle();
            Check(images==1&&copiedText==null&&copiedImage is {PixelWidth:width,PixelHeight:height}
                &&ImageInput.FromBitmap(copiedImage).Bgra.SequenceEqual(ImageInput.FromBitmap(rendered).Bgra),"Copied the UI or the wrong pixels.");
            Click(compare);Flush();
            Check(!original.IsVisible&&!divider.IsVisible,"Could not hide comparison.");
            Click(Find<Button>("ImageOverlayOriginal"));Flush();
            Check(editor.IsVisible&&!display.IsVisible&&original.IsVisible&&copy==Find<Button>("ImageOverlayCopyText"),"Text did not reuse the active copy action.");
            editor.Text="Здравствуйте\r\n\r\nДо завтра!";
            Click(copy);Flush();
            Check(copiedText==editor.Text&&images==1,"Text mode ignored edited text.");
            Click(Find<Button>("ImageOverlayTranslate"));WaitForIdle();
            Check(display.IsVisible&&!original.IsVisible&&display.Source!=rendered,"Stale translated pixels after edits.");
            Click(copy);WaitForIdle();
            Check(images==2&&copiedImage!=null&&ImageInput.FromBitmap(copiedImage).Bgra.SequenceEqual(ImageInput.FromBitmap((BitmapSource)display.Source).Bgra),"Lost edited image.");
            Check(calls==0&&modeWrites==0,"Capture changed import preferences or requested another inference.");
            var ordinary=new ImagePreviewSurface(owner,result with{ScreenRegion=false},Unexpected);
            window.Content=ordinary;Flush();
            Check(Find<TextBox>("ImageTranslationEditor").IsVisible&&Find<Image>("ImageOriginalBitmap").IsVisible,"Normal image opening changed.");
            Console.WriteLine("REGION_OVERLAY_PASS single, compare, original-resolution clipboard, edited text, no duplicate translation");
        }finally{window.Close();Flush();}
    }
}
