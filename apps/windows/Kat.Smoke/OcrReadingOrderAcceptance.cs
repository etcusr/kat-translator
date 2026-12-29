using Kat.Core;

internal static class OcrReadingOrderAcceptance
{
    internal static void Run(){
        void Need(bool condition,string message){if(!condition)throw new Exception(message);}
        OcrLine Box(int x,int y,string text)=>new(x,y,x+100,y+30,text);
        var grid=new OcrDocument(new[]{Box(50,50,"A1"),Box(550,50,"B1"),Box(50,150,"A2"),Box(550,150,"B2"),Box(50,250,"A3"),Box(550,250,"B3")});
        var (columns,applied)=OcrReadingLayout.Apply(grid,1000,500,OcrReadingOrder.Columns);
        Need(applied==OcrReadingOrder.Columns&&columns.Lines.Select(l=>l.Text).SequenceEqual(new[]{"A1","A2","A3","B1","B2","B3"}),"Two-column order failed.");
        var reverse=new OcrDocument(columns.Lines.Reverse().ToArray());
        var (table,tabOrder)=OcrReadingLayout.Apply(reverse,1000,500,OcrReadingOrder.Table);
        Need(tabOrder==OcrReadingOrder.Table&&table.Lines.Select(l=>l.Text).SequenceEqual(grid.Lines.Select(l=>l.Text)),"Short two-cell row order failed.");
        var larger=new OcrDocument(Enumerable.Range(0,3).SelectMany(y=>Enumerable.Range(0,3).Select(x=>Box(40+x*300,40+y*100,$"row {y} column {x}"))).Reverse().ToArray());
        var (large,largeMode)=OcrReadingLayout.Apply(larger,1000,500,OcrReadingOrder.Table);
        Need(largeMode==OcrReadingOrder.Table&&large.Lines.SequenceEqual(larger.Lines.Reverse()),"Three-cell table order failed.");
        var ambiguous=new OcrDocument(grid.Lines.Append(Box(320,210,"middle")).ToArray());
        Need(OcrReadingLayout.Apply(ambiguous,1000,500,OcrReadingOrder.Columns).Applied==OcrReadingOrder.Standard,"Ambiguous third column guessed.");
        var rtl=new OcrDocument(grid.Lines.Select((b,i)=>i==0?b with{Text="مرحبا"}:b).ToArray());
        Need(OcrReadingLayout.Apply(rtl,1000,500,OcrReadingOrder.Table).Document==rtl,"RTL layout guessed.");
        var crossing=new OcrDocument(grid.Lines.Select((b,i)=>i==0?b with{Right=620}:b).ToArray());
        Need(OcrReadingLayout.Apply(crossing,1000,500,OcrReadingOrder.Columns).Document==crossing,"Crossing regions guessed.");
        Need(OcrReadingLayout.Apply(grid,1000,500,OcrReadingOrder.Standard).Document==grid&&columns.Lines.ToHashSet().SetEquals(grid.Lines),"Ordinary identity/permutation lost.");
        // A 50-pixel offset and a 100-pixel height on a 500-pixel page
        // previously gave 0.1 + 0.2 > 0.3. Touching edges are not overlap.
        var touching=new OcrDocument(grid.Lines.Select(b=>b with{Bottom=b.Top+100}).ToArray());
        var contact=OcrReadingLayout.Apply(touching,1000,500,OcrReadingOrder.Columns);
        Need(contact.Applied==OcrReadingOrder.Columns&&contact.Document.Lines.Select(b=>b.Text).SequenceEqual(columns.Lines.Select(b=>b.Text)),
            "A shared pixel boundary broke columns.");
        Need(OcrReadingLayout.Apply(touching,1000,500,OcrReadingOrder.Table).Applied==OcrReadingOrder.Table,"Touching rows rejected.");
        var collision=new OcrDocument(touching.Lines.Select((b,i)=>i==0?b with{Bottom=b.Bottom+1}:b).ToArray());
        foreach(var mode in new[]{OcrReadingOrder.Columns,OcrReadingOrder.Table})
            Need(OcrReadingLayout.Apply(collision,1000,500,mode).Document==collision,"Real overlap ignored.");
        Components();
        ReuseInput();
        CompareSampling();
        Console.WriteLine("OCR_READING_LAYOUT_PASS standard identity, exact two-column and two-/three-cell table permutation, ambiguous/RTL/crossing fail closed; no region changed.");
    }

    private static void Components()
    {
        const int width=128,height=64;
        var pixels=new float[width*height];
        void Region(int x,int y,int h){
            for(int i=y;i<y+h;i++)pixels.AsSpan(i*width+x,12).Fill(.9f);
        }
        void Expect(params int[] order){
            var boxes=OcrEngine.Boxes(pixels,width,height,default);
            // These fixtures all have two pixels of detector padding.
            if(!boxes.Select(b=>(int)(b.Left*width)+2).SequenceEqual(order))
                throw new Exception("Detector fragments changed reading order.");
            Array.Clear(pixels);
        }
        // Translation in the vertical direction must not change row order.
        for(int shift=0;shift<24;shift++){
            Region(80,13+shift,6);Region(8,14+shift,6);Expect(8,80);
            Region(80,17+shift,4);Region(8,23+shift,4);Expect(80,8);
        }
        Region(80,12,6);Region(48,14,6);Region(8,16,6);Expect(48,80,8);
        using var cancel=new CancellationTokenSource();
        cancel.Cancel();
        try{OcrEngine.Boxes(pixels,width,height,cancel.Token);throw new Exception("Cancelled detection continued.");}
        catch(OperationCanceledException){}
        Console.WriteLine("OCR_COMPONENTS_PASS 49 row-order checks, touching and overlapping boundaries, cancellation.");
    }

    // Independent scalar reference, including the alpha compositing path
    // for opaque pixels, from the previous production sampler.
    private static float[] Reference(OcrImage image,int left,int top,int sw,int sh,int scaledW,int h,int w,bool detector,CancellationToken token)
    {
        float[] input=new float[3*h*w];
        float[] means={.485f,.456f,.406f},stdev={.229f,.224f,.225f};
        for(int y=0;y<h;++y) {
            token.ThrowIfCancellationRequested();
            double sy=Math.Clamp((y+.5)*sh/h-.5,0,sh-1)+top; int y0=(int)sy,y1=Math.Min(y0+1,top+sh-1);
            double fy=sy-y0;
            for(int x=0;x<scaledW;++x) {
                double sx=Math.Clamp((x+.5)*sw/scaledW-.5,0,sw-1)+left;
                int x0=(int)sx,x1=Math.Min(x0+1,left+sw-1); double fx=sx-x0;
                for(int c=0;c<3;++c) {
                    double Pixel(int px,int py) {
                        int at=(py*image.Width+px)*4;
                        double a=image.Bgra[at+3]/255.0;
                        return image.Bgra[at+c]*a+255*(1-a);
                    }
                    float value=(float)((Pixel(x0,y0)*(1-fx)+Pixel(x1,y0)*fx)*(1-fy)+(Pixel(x0,y1)*(1-fx)+Pixel(x1,y1)*fx)*fy);
                    input[c*h*w+y*w+x]=detector?(value/255f-means[c])/stdev[c]:value/127.5f-1;
                }
            }
        }
        return input;
    }

    private static void CompareSampling()
    {
        var image=new OcrImage(525,321,new byte[525*321*4]);
        new Random(85).NextBytes(image.Bgra);
        foreach(bool opaque in new[]{false,true}){
            if(opaque)for(int j=3;j<image.Bgra.Length;j+=4)image.Bgra[j]=255;
            foreach(var (w,h,sw,sh,width,detector) in new[]{(1,1,1,1,320,false),(143,48,295,99,320,false),(320,192,514,310,320,true)}){
                var expected=Reference(image,3,7,sw,sh,w,h,width,detector,default);
                var actual=OcrEngine.Tensor(image,3,7,sw,sh,w,h,width,detector,default);
                if(!actual.AsSpan().SequenceEqual(expected))throw new Exception("OCR sampler differs from scalar reference.");
            }
        }
        double Time(bool prior){
            var clock=System.Diagnostics.Stopwatch.StartNew();
            for(int i=0;i<4;i++){
                var result=prior?Reference(image,3,7,514,310,320,192,320,true,default):
                    OcrEngine.Tensor(image,3,7,514,310,320,192,320,true,default);
                GC.KeepAlive(result);
            }
            return clock.Elapsed.TotalMilliseconds;
        }
        var old=new double[7];var current=new double[7];
        for(int i=0;i<7;i++){
            if(i%2==0){old[i]=Time(true);current[i]=Time(false);}
            else{current[i]=Time(false);old[i]=Time(true);}
        }
        Console.WriteLine($"OCR_SAMPLING_PASS pixels=245760 reference_ms={old.Order().ElementAt(3):F2} current_ms={current.Order().ElementAt(3):F2}");
    }

    private static void ReuseInput()
    {
        var image=new OcrImage(12,5,Enumerable.Range(0,12*5*4).Select(i=>(byte)(i%256)).ToArray());
        float[] Render(int scaled,int width,float[]? buffer=null)=>
            OcrEngine.Tensor(image,1,1,9,3,scaled,48,width,false,default,buffer);
        var scratch=Render(512,512);
        foreach(int scaled in new[]{320,319,17,1,260}){
            var expected=Render(scaled,320);
            var actual=Render(scaled,320,scratch);
            if(!ReferenceEquals(actual,scratch)||!expected.AsSpan().SequenceEqual(actual.AsSpan(0,expected.Length)))
                throw new Exception("OCR tensor retained pixels from an earlier line.");
        }
        long start=GC.GetAllocatedBytesForCurrentThread();
        for(int i=0;i<64;i++)Render(160,320,scratch);
        long bytes=GC.GetAllocatedBytesForCurrentThread()-start;
        if(bytes>=3*320*48*sizeof(float))throw new Exception("Repeated OCR lines allocated a new tensor.");
        Console.WriteLine($"OCR_TENSOR_PASS lines=64 allocated_bytes={bytes}");
    }
}
