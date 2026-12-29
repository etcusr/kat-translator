using Kat.Core;
using Kat.Desktop;
using System.IO;
using System.Windows.Media;
using System.Windows.Media.Imaging;

internal static class ImageInputTests
{
    private static void Check(bool success,string message)
    {
        if(!success)throw new InvalidOperationException(message);
    }

    private static byte[] Jpeg()
    {
        // Non-square, non-uniform, and large enough to cross a scanline strip.
        const int w=317,h=233;
        var pixels=new byte[w*h*3];
        new Random(72).NextBytes(pixels);
        var source=BitmapSource.Create(w,h,96,96,PixelFormats.Bgr24,null,pixels,w*3);
        var encoder=new JpegBitmapEncoder();
        encoder.Frames.Add(BitmapFrame.Create(source));
        using var buffer=new MemoryStream();
        encoder.Save(buffer);
        return buffer.ToArray();
    }

    private static OcrImage CheckJpeg(string root)
    {
        string path=Path.Combine(root,"test.jpg");
        byte[] jpeg=Jpeg();
        File.WriteAllBytes(path,jpeg);
        var basis=ImageInput.ReadLocal(path);
        int w=basis.Width,h=basis.Height;
        Check(w==317&&h==233,"Unexpected JPEG dimensions.");
        for(byte orientation=1;orientation<=9;orientation++){
            // Standalone little-endian EXIF IFD0 with one SHORT. Avoid
            // depending on the metadata-writing capabilities of the test host.
            using(var file=File.Create(path)){
                file.Write(jpeg.AsSpan(0,2));
                file.Write(new byte[]{
                    0xff,0xe1,0,34, 69,120,105,102,0,0,
                    73,73,42,0,8,0,0,0, 1,0,
                    0x12,1,3,0,1,0,0,0,orientation,0,0,0, 0,0,0,0
                });
                file.Write(jpeg.AsSpan(2));
            }
            var output=Task.Run(()=>ImageInput.ReadLocal(path)).GetAwaiter().GetResult();
            bool rotated=orientation is >=5 and <=8;
            Check(output.Width==(rotated?h:w)&&output.Height==(rotated?w:h),"EXIF dimensions "+orientation);
            for(int y=0;y<output.Height;y++)for(int x=0;x<output.Width;x++){
                var (sx,sy)=orientation switch{
                    2=>(w-1-x,y),3=>(w-1-x,h-1-y),4=>(x,h-1-y),
                    5=>(y,x),6=>(y,h-1-x),7=>(w-1-y,h-1-x),8=>(w-1-y,x),_=>(x,y)
                };
                if(!output.Bgra.AsSpan(4*(y*output.Width+x),4).SequenceEqual(basis.Bgra.AsSpan(4*(sy*w+sx),4)))
                    throw new Exception($"EXIF {orientation} mismatch at {x},{y}");
            }
        }
        try{ImageInput.ReadLocal(path,new CancellationToken(true));throw new Exception("Ignored JPEG cancellation.");}
        catch(OperationCanceledException){}
        return basis;
    }

    private static void CheckOverlay()
    {
        const int w=800,h=500;
        var image=new OcrImage(w,h,new byte[w*h*4]);
        new Random(11).NextBytes(image.Bgra);
        var replacement=new byte[w*h*4];
        Array.Fill(replacement,(byte)255);
        var bitmap=BitmapSource.Create(w,h,96,96,PixelFormats.Pbgra32,null,replacement,w*4);
        bitmap.Freeze();
        OcrLine[] regions=[new(0,0,57,38,"a"),new(100,136,380,155,"b"),new(w-79,h-20,w,h,"c")];
        var expected=(byte[])image.Bgra.Clone();
        foreach(var line in regions)
            for(int y=line.Top;y<line.Bottom;y++)
                Array.Fill(expected,(byte)255,(y*w+line.Left)*4,(line.Right-line.Left)*4);
        var baseline=(byte[])image.Bgra.Clone();
        _=ImagePreviewSurface.Composite(bitmap,image,regions);
        long start=GC.GetAllocatedBytesForCurrentThread();
        var output=ImagePreviewSurface.Composite(bitmap,image,regions);
        long bytes=GC.GetAllocatedBytesForCurrentThread()-start;
        Check(output.IsFrozen&&ImageInput.FromBitmap(output).Bgra.SequenceEqual(expected)&&image.Bgra.SequenceEqual(baseline),"Overlay changed bytes outside labels or modified the source.");
        Check(bytes<image.Bgra.Length+256*1024,"Overlay allocated a second frame.");
        Console.WriteLine($"IMAGE_OVERLAY_PASS managed_bytes={bytes} frame_bytes={image.Bgra.Length}");
    }

    private static void CheckCancellation(MainWindow owner,ImageTranslationResult result)
    {
        int calls=0;
        var surface=new ImagePreviewSurface(owner,result,async token=>{
            calls++;
            await Task.Delay(Timeout.Infinite,token);
            throw new Exception("Unexpected continuation after cancellation.");
        },startsOnImage:true);
        var draft=surface.PrepareInitialOverlay();
        Check(calls==1&&surface.IsBusy,"Image preview did not start.");
        var idle=surface.StopAsync();
        var clock=System.Diagnostics.Stopwatch.StartNew();
        while(!idle.IsCompleted||!draft.IsCompleted){
            owner.Dispatcher.Invoke(()=>{},System.Windows.Threading.DispatcherPriority.ApplicationIdle);
            if(clock.ElapsedMilliseconds>5000)throw new TimeoutException("Preview did not return to idle.");
            Thread.Sleep(2);
        }
        draft.GetAwaiter().GetResult();
        Check(!surface.IsBusy&&!surface.HasEdits&&surface.StopAsync().IsCompletedSuccessfully,"Image preview did not release its work.");
    }

    private static void CheckImageLanguage()
    {
        const string heading="UNA HISTORIA EN DOS PARTES";
        Check(ImageLanguage.DetectorSample(heading)==heading.ToLowerInvariant()&&
            ImageLanguage.DetectorSample("NASA")=="NASA"&&
            ImageLanguage.DetectorSample("The QUICK brown fox")=="The QUICK brown fox","Unexpected image detector input.");
        var doc=new OcrDocument([new(100,50,900,100,"UNA HISTORIA"),new(180,108,820,156,"EN DOS PARTES")]);
        var joined=ImageLanguage.Captions(doc,1000);
        Check(joined.Lines.Count==1&&joined.Text==heading&&joined.Lines[0].Bottom==156&&doc.Lines.Count==2,
            "Wrapped heading lost a line or modified the original.");
        foreach(var different in new[]{doc.Lines[1] with{Left=10},doc.Lines[1] with{Text="en dos partes"},
            doc.Lines[1] with{Top=380,Bottom=430}}){
            var other=new OcrDocument([doc.Lines[0],different]);
            Check(ReferenceEquals(other,ImageLanguage.Captions(other,1000)),"Merged unrelated image captions.");
        }
        var available=ImageLanguage.Candidates("fr","es",m=>m==OcrPackages.Latin||m==OcrPackages.Russian);
        Check(available.SequenceEqual(["fr","ru"]),"Duplicated a multilingual OCR pack or requested a download.");
        var recognized=new List<string>();
        var es=VoxPackage.Languages.Single(l=>l.Code=="es");
        var ru=VoxPackage.Languages.Single(l=>l.Code=="ru");
        Task<OcrDocument?> Read(string code){recognized.Add(code);return Task.FromResult<OcrDocument?>(doc);}
        var auto=ImageLanguage.RecognizeAsync(["en","ru","es"],default,Read,_=>Task.FromResult<Language?>(es)).GetAwaiter().GetResult();
        Check(auto.Source==es&&auto.Document==doc&&recognized.SequenceEqual(["en","es"]),"Auto missed a matching installed pack.");
        recognized.Clear();
        var unknown=ImageLanguage.RecognizeAsync(["es"],default,Read,_=>Task.FromResult<Language?>(ru)).GetAwaiter().GetResult();
        Check(unknown.Source==null&&recognized.Count==1,"Accepted another script with no matching OCR.");
        try{
            _=ImageLanguage.RecognizeAsync(["es"],new CancellationToken(true),Read,_=>Task.FromResult<Language?>(es)).GetAwaiter().GetResult();
            throw new Exception("Ignored cancelled automatic OCR.");
        }catch(OperationCanceledException){}
        byte[] riff="RIFF0000WEBPVP8X0000\0"u8.ToArray();
        Check(ImageInput.IsStillWebP(riff),"Static WebP rejected.");
        riff[20]=2;
        Check(!ImageInput.IsStillWebP(riff)&&!ImageInput.IsStillWebP(riff.AsSpan(0,12)),"Animated or truncated WebP accepted.");
        Console.WriteLine("IMAGE_LANGUAGE_PASS automatic, recognition reuse, captions, uncertainty, cancellation, static WebP");
    }

    internal static void Run(MainWindow owner)
    {
        var root=Directory.CreateTempSubdirectory("kat-images-");
        try{
            CheckOverlay();CheckImageLanguage();
            var image=CheckJpeg(root.FullName);
            var original=new OcrDocument([new(1,1,40,12,"one"),new(66,1,100,12,"two")]);
            var sorted=new OcrDocument(original.Lines.Reverse().ToArray());
            var result=new ImageTranslationResult(image,sorted,"en","ru","test",false,"local",OriginalDocument:original);
            CheckCancellation(owner,result);
            Check(ReferenceEquals(original,result.ForReordering(image,"en","ru",false)),"Lost standard OCR order.");
            Check(result.ForReordering(image,"ru","en",false)==null&&result.ForReordering(image,"en","ru",true)==null&&
                result.ForReordering(image with{},"en","ru",false)==null&&result.ForReordering(image,"en","fr",false)==null&&
                (result with{Remote=true}).ForReordering(image,"en","ru",false)==null,"Reused an unrelated OCR document.");
            Check(ReferenceEquals(original,(result with{TwoWay=true}).ForReordering(image,"ru","en",true)),"Lost two-way OCR direction.");
            var ordinary=result with{Document=original};
            Check(ordinary.UnchangedLayout("en","ru",false,OcrReadingOrder.Table,out var fallback)&&fallback&&
                ordinary.UnchangedLayout("en","ru",false,OcrReadingOrder.Standard,out fallback)&&!fallback&&
                !result.UnchangedLayout("en","ru",false,OcrReadingOrder.Standard,out _)&&
                !ordinary.UnchangedLayout("ru","en",false,OcrReadingOrder.Standard,out _),"Incorrect layout reuse or fallback warning.");

            var store=new HistoryFileStore(Directory.CreateDirectory(Path.Combine(root.FullName,"history")).FullName);
            store.SaveOptions(new HistoryOptions(Image:true,RetainImage:true,RetainTranslatedImage:true));
            var history=store.RecordImageAsync("en","ru","one","один",image).GetAwaiter().GetResult();
            Check(history.saved&&history.id.HasValue,"Could not record image on worker.");
            string saved=Path.Combine(root.FullName,"copy.png");
            File.WriteAllBytes(saved,store.ReadPayload(history.id!.Value));
            Check(ImageInput.ReadLocal(saved).Bgra.SequenceEqual(image.Bgra),"PNG history pixels changed.");
            var decoded=Task.Run(()=>HistoryMedia.DecodeImage(File.ReadAllBytes(saved))).GetAwaiter().GetResult();
            Check(decoded.IsFrozen&&ImageInput.FromBitmap(decoded).Bgra.SequenceEqual(image.Bgra),"History viewer changed PNG pixels.");
            string destination=Path.Combine(root.FullName,"export.png");
            File.WriteAllText(destination,"original");
            using var interrupted=new CancellationTokenSource();
            try{
                HistoryFileStore.Atomic(destination,file=>{file.WriteByte(0);interrupted.Cancel();return true;},interrupted.Token);
                throw new Exception("Committed a cancelled export.");
            }catch(OperationCanceledException){}
            try{
                HistoryFileStore.Atomic<bool>(destination,file=>{file.WriteByte(1);throw new IOException("fixture");});
                throw new Exception("Committed an incomplete export.");
            }catch(IOException){}
            Check(File.ReadAllText(destination)=="original"&&!root.EnumerateFiles("*.part").Any(),"Incomplete export damaged a previous file.");
            Task.Run(()=>ImagePreviewSurface.ExportPng(destination,decoded,default)).GetAwaiter().GetResult();
            Check(ImageInput.ReadLocal(destination).Bgra.SequenceEqual(image.Bgra),"Atomic PNG export changed pixels.");
            var tall=HistoryMedia.Image(new OcrImage(100,1600,new byte[100*1600*4]));
            var preview=HistoryMedia.DecodeImage(tall,true);
            Check(preview.IsFrozen&&preview.PixelHeight<=140&&preview.PixelWidth<=240,"Unbounded vertical thumbnail.");
            try{HistoryMedia.DecodeImage(Jpeg());throw new Exception("Accepted unexpected history format.");}
            catch(InvalidDataException){}
            Check(!store.AttachTranslatedImage(history.id.Value,()=>throw new System.Runtime.InteropServices.COMException())&&
                store.Entries().Single().TranslatedPayload==null,"Failed render committed an attachment.");
            Check(!store.Record("Image","en","ru","failure","сбой",()=>throw new System.Runtime.InteropServices.COMException())&&
                store.Entries().Single(x=>x.Original=="failure").Payload==null,"Codec failure lost the text or committed an image.");
            store.SaveOptions(new HistoryOptions(Image:true));
            var textOnly=store.RecordImageAsync("en","ru","two","два",image).GetAwaiter().GetResult();
            Check(textOnly.saved&&textOnly.id==null&&store.Entries().Single(x=>x.Original=="two").Payload==null,"History ignored image opt-out.");
            Console.WriteLine("IMAGE_INPUT_PASS jpeg=8 invalid=1 cancel=1 reorder=ok history=ok");
        }finally{root.Delete(true);}
    }
}
