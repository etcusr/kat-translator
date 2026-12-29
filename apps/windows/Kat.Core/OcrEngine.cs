using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text.Json;
using System.Text;

namespace Kat.Core;

public record OcrModel(string Id, long Bytes, string Sha256)
{
    public string Path => System.IO.Path.Combine(VoxPackage.StorageRoot,"models",Id+".onnx");
    public Task VerifyAsync(CancellationToken token) => VoxPackage.VerifyFileAsync(Path,Bytes,Sha256,token);
    public Task ImportAsync(string source,CancellationToken token) => VoxPackage.ImportFileAsync(source,Path,Bytes,Sha256,token);
}
public static class OcrPackages
{
    // Exact current Kat shared recognizers and Android mobile detector.
    public static readonly OcrModel Detector=new("ppocr-v5-mobile-det",4819576,"4d97c44a20d30a81aad087d6a396b08f786c4635742afc391f6621f5c6ae78ae");
    public static readonly OcrModel English=new("ppocr-v5-english",7830888,"4e16deb22c4da6468bdca539b2cd3c8687825538b67109177c47d359ab994cd7");
    public static readonly OcrModel Russian=new("ppocr-v5-eslav",7870092,"dc6bf0e855247decce214ba6dae5bc135fa0ad725a5918a7fcfb59fad6c9cdee");
    public static readonly OcrModel Latin=new("ppocr-v5-latin",7862832,"614ffc2d6d3902d360fad7f1b0dd455ee45e877069d14c4e51a99dc4ef144409");
    public static readonly OcrModel Chinese=new("ppocr-v5-chinese",84468836,"26fa4f47060f58e25962b9af6beaee05c8182b90e026c4ecc6db165d9dfdc38a");
    public static readonly OcrModel Korean=new("ppocr-v5-korean",13401252,"322f140154c820fcb83c3d24cfe42c9ec70dd1a1834163306a7338136e4f1eaa");
    public static readonly OcrModel Thai=new("ppocr-v5-thai",7873480,"2b6e56b1872200349e227574c25aeb0e0f9af9b8356e9ff5f75ac543a535669a");
    public static IReadOnlyList<OcrModel> RecognitionModels {get;}=Array.AsReadOnly(new[]{English,Russian,Latin,Chinese,Korean,Thai});
    public static OcrModel? ForLanguage(string code) => code switch {
        "en"=>English,"ru" or "uk"=>Russian,
        "cs" or "de" or "es" or "fr" or "id" or "it" or "ms" or "nl" or "pl" or "pt" or "tl" or "tr"=>Latin,
        "zh" or "ja"=>Chinese,"ko"=>Korean,"th"=>Thai,_=>null
    };
    public static OcrModel FromSize(long bytes) => RecognitionModels.Prepend(Detector).SingleOrDefault(x=>x.Bytes==bytes)
        ?? throw new InvalidDataException("Unknown OCR model size.");
    public static async Task<string[]> Dictionary(string code,CancellationToken token)
    {
        var model=ForLanguage(code)??throw new InvalidDataException("Unsupported OCR source language.");
        string suffix=model.Id["ppocr-v5-".Length..];
        var (sha,expected) = suffix switch{
            "english"=>("30068d4c87b2f94e4f3e8a4f962e41da42d5f29a750dd59a2a8fcac31ed8e70d",438),
            "eslav"=>("63e3619f924e96d8341772bbf5a9507001919955d80e8b77ba2ca5436bb1f824",519),
            "latin"=>("2bb03799af5931b611d7d97fe50c9672f960cc1327fadbd51f695cf311bc41ba",504),
            "chinese"=>("43308a883b3ec2c074b97515e392ad1c4c18b227abfffbd0030fc163dcdd4477",18385),
            "korean"=>("02e8c9f6b45638819b77821b1abbebb5922c7071426ffbecc9a9aad7d71667cb",11947),
            "thai"=>("f404f4c88227b6b2547122e8a285c699a857af6bea0648ed80188b2b6ed01b98",526),
            _=>throw new InvalidDataException("Unknown OCR dictionary.")
        };
        var filename="ocr-"+suffix+"-characters.json";
        var data=await File.ReadAllBytesAsync(System.IO.Path.Combine(AppContext.BaseDirectory,filename),token);
        if(data.Length>1024*1024 || !Convert.ToHexString(SHA256.HashData(data)).Equals(sha,StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("Bundled OCR dictionary integrity mismatch.");
        var words=JsonSerializer.Deserialize<string[]>(data);
        if (words is null || words.Length<2 || expected>0&&words.Length!=expected || words[0]!="" || words[^1]!=" ")
            throw new InvalidDataException("Invalid OCR dictionary.");
        return words;
    }
}

public record OcrImage(int Width, int Height, byte[] Bgra)
{
    public const int MaximumPixels=12_000_000;
    public void Validate()
    {
        if (Width<=0 || Height<=0 || (long)Width*Height>MaximumPixels ||
            Bgra.Length!=(long)Width*Height*4) throw new InvalidDataException("Image exceeds supported bounds.");
    }
}

public sealed record OcrLine(int Left,int Top,int Right,int Bottom,string Text);
public sealed record OcrDocument(IReadOnlyList<OcrLine> Lines)
{
    public IReadOnlyList<OcrLine> PaintRegions(int width,int height)
    {
        if(width<=0||height<=0)throw new ArgumentException("Invalid image bounds");
        var regions=new List<OcrLine>();
        foreach(var line in Lines)
        {
            if(line.Left<0||line.Top<0||line.Right>width||line.Bottom>height||line.Right<=line.Left||line.Bottom<=line.Top)
                throw new InvalidDataException("Invalid recognized line boundary");
            int pad=Math.Clamp((int)Math.Ceiling((line.Bottom-line.Top)*.24),3,24);
            int l=Math.Max(0,line.Left-pad),r=Math.Min(width,line.Right+pad),t=Math.Max(0,line.Top-pad),b=Math.Min(height,line.Bottom+pad);
            foreach(var neighbor in Lines)
            {
                if(ReferenceEquals(line,neighbor))continue;
                // Give adjacent recognized text half of the inter-line gap.
                if(neighbor.Right>line.Left&&neighbor.Left<line.Right)
                {
                    if(neighbor.Bottom<=line.Top)t=Math.Max(t,(neighbor.Bottom+line.Top)/2);
                    if(neighbor.Top>=line.Bottom)b=Math.Min(b,(neighbor.Top+line.Bottom)/2);
                }
                if(neighbor.Bottom>line.Top&&neighbor.Top<line.Bottom)
                {
                    if(neighbor.Right<=line.Left)l=Math.Max(l,(neighbor.Right+line.Left)/2);
                    if(neighbor.Left>=line.Right)r=Math.Min(r,(neighbor.Left+line.Right)/2);
                }
            }
            regions.Add(new(l,t,r,b,line.Text));
        }
        // Never paint overlapping recognized labels; use complete plain text if
        // spatial assignment is ambiguous instead of obscuring another line.
        for(int i=0;i<regions.Count;i++)for(int j=i+1;j<regions.Count;j++)
        {
            var a=regions[i];var b=regions[j];
            if(a.Left<b.Right&&a.Right>b.Left&&a.Top<b.Bottom&&a.Bottom>b.Top)
                throw new InvalidDataException("Ambiguous overlapping recognition regions.");
        }
        return regions.AsReadOnly();
    }
    public string Text=>string.Join("\n",Lines.Select(x=>x.Text));
}

public static class OcrEngine
{
    private const string Dll="KatOCRRuntime";
    private static readonly SemaphoreSlim operation=new(1,1);
    [DllImport(Dll,CallingConvention=CallingConvention.Cdecl,ExactSpelling=true)]
    private static extern nint kat_ocr_version();
    [DllImport(Dll,CallingConvention=CallingConvention.Cdecl,ExactSpelling=true)]
    private static extern int kat_ocr_abi();
    [DllImport(Dll,CallingConvention=CallingConvention.Cdecl,ExactSpelling=true)]
    private static extern int kat_detect([In] byte[] model,nuint size,[In] float[] input,int width,int height,[Out] float[] output);
    [DllImport(Dll,CallingConvention=CallingConvention.Cdecl,ExactSpelling=true)]
    private static extern nint ot_ocr_load([In] byte[] model,nuint size);
    [DllImport(Dll,CallingConvention=CallingConvention.Cdecl,ExactSpelling=true)]
    private static extern int ot_ocr_height(nint ctx);
    [DllImport(Dll,CallingConvention=CallingConvention.Cdecl,ExactSpelling=true)]
    private static extern int ot_ocr_run(nint ctx,[In] float[] input,int width,[Out] int[] ids,int capacity,int expectedClasses);
    [DllImport(Dll,CallingConvention=CallingConvention.Cdecl,ExactSpelling=true)]
    private static extern void ot_ocr_free(nint ctx);

    public static async Task<string?> RecognizeAsync(OcrImage image,string code,CancellationToken token)=>
        (await RecognizeDocumentAsync(image,code,token))?.Text;

    public static async Task<OcrDocument?> RecognizeDocumentAsync(OcrImage image,string code,CancellationToken token)
    {
        image.Validate();
        var recognizer=OcrPackages.ForLanguage(code) ?? throw new InvalidDataException("Unsupported explicit OCR source language.");
        await operation.WaitAsync(token).ConfigureAwait(false);
        try {
            // Keep verification (up to 84 MB), dictionary decoding and native
            // model setup off WPF even when the file reads complete inline.
            return await Task.Run(async ()=>{
                Environment.SetEnvironmentVariable("ORT_DISABLE_TELEMETRY","1",EnvironmentVariableTarget.Process);
                if(Environment.GetEnvironmentVariable("ORT_DISABLE_TELEMETRY")!="1")throw new InvalidOperationException("OCR privacy gate failed.");
                byte[] det=await ReadVerified(OcrPackages.Detector,token);
                byte[] rec=await ReadVerified(recognizer,token);
                var dictionary=await OcrPackages.Dictionary(code,token);
                return Recognize(image,det,rec,dictionary,token);
            },token).ConfigureAwait(false);
        } finally {operation.Release();}
    }

    private static async Task<byte[]> ReadVerified(OcrModel model,CancellationToken token)
    {
        // Hash the same bytes actually passed to ORT; never expose path to runtime.
        await using var f=new FileStream(model.Path,FileMode.Open,FileAccess.Read,FileShare.Read,65536,true);
        if(f.Length!=model.Bytes) throw new InvalidDataException("OCR model size mismatch.");
        byte[] data=new byte[checked((int)model.Bytes)];
        await f.ReadExactlyAsync(data,token);
        token.ThrowIfCancellationRequested();
        if (!Convert.ToHexString(SHA256.HashData(data)).Equals(model.Sha256,StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException("OCR model SHA mismatch.");
        return data;
    }
    private static OcrDocument? Recognize(OcrImage image,byte[] det,byte[] rec,string[] dictionary,CancellationToken token)
    {
        token.ThrowIfCancellationRequested();
        if(kat_ocr_abi()!=2||Marshal.PtrToStringUTF8(kat_ocr_version())!="1.28.3") throw new InvalidOperationException("Unexpected ORT runtime.");
        double scale=Math.Min(1,960.0/Math.Max(image.Width,image.Height));
        int w=Math.Max(32,(int)Math.Round(image.Width*scale/32,MidpointRounding.AwayFromZero)*32);
        int h=Math.Max(32,(int)Math.Round(image.Height*scale/32,MidpointRounding.AwayFromZero)*32);
        float[] input=Tensor(image,0,0,image.Width,image.Height,w,h,w,true,token);
        float[] probabilities=new float[w*h];
        if(kat_detect(det,(nuint)det.Length,input,w,h,probabilities)!=1)
            throw new InvalidOperationException("Offline text detection failed.");
        token.ThrowIfCancellationRequested();
        var boxes=Boxes(probabilities,w,h,token);
        if(boxes.Count==0)return null;
        nint ctx=ot_ocr_load(rec,(nuint)rec.Length);
        if(ctx==0) throw new InvalidOperationException("OCR recognizer failed.");
        try {
            int height=ot_ocr_height(ctx);
            if(height<16 || height>96) throw new InvalidOperationException("OCR input height mismatch.");
            List<OcrLine> lines=new(boxes.Count);
            // The native runner consumes 3 * height * width values and
            // returns the number of valid IDs. Scratch never crosses requests.
            float[] line=[];
            int[] ids=new int[4096];
            foreach(var b in boxes) {
                token.ThrowIfCancellationRequested();
                int left=Math.Clamp((int)(b.Left*image.Width),0,image.Width-1);
                int top=Math.Clamp((int)(b.Top*image.Height),0,image.Height-1);
                int right=Math.Clamp((int)Math.Ceiling(b.Right*image.Width),left+1,image.Width);
                int bottom=Math.Clamp((int)Math.Ceiling(b.Bottom*image.Height),top+1,image.Height);
                int scaled=Math.Clamp((int)Math.Ceiling(height*(double)(right-left)/(bottom-top)),1,4096);
                int width=Math.Max(320,scaled);
                line=Tensor(image,left,top,right-left,bottom-top,scaled,height,width,false,token,line);
                int n=ot_ocr_run(ctx,line,width,ids,ids.Length,dictionary.Length);
                token.ThrowIfCancellationRequested();
                if(n<1 || n>ids.Length)throw new InvalidOperationException("Offline OCR inference failed.");
                var text=new StringBuilder(); int previous=-1;
                for(int i=0;i<n;++i) {
                    int id=ids[i];
                    if(id<0 || id>=dictionary.Length)throw new InvalidDataException("OCR dictionary mismatch.");
                    if(id!=0 && id!=previous)text.Append(dictionary[id]);
                    previous=id;
                }
                string value=text.ToString().Trim().Normalize(NormalizationForm.FormC);
                if(value.Length>0)lines.Add(new(left,top,right,bottom,value));
            }
            token.ThrowIfCancellationRequested();
            return lines.Count==0?null:new OcrDocument(lines.AsReadOnly());
        } finally {ot_ocr_free(ctx);}
    }

    internal readonly record struct Box(float Left,float Top,float Right,float Bottom);
    // DB threshold, component score and padding from Android OcrDecoding.boxes.
    internal static List<Box> Boxes(float[] probability,int width,int height,CancellationToken token)
    {
        var seen=new bool[probability.Length]; var queue=new int[probability.Length];
        var components=new List<(int Left,int Top,int Bottom,Box Crop)>();
        for(int start=0;start<probability.Length;++start) {
            if((start&4095)==0)token.ThrowIfCancellationRequested();
            if(seen[start] || !(probability[start]>=.3f))continue;
            int head=0,tail=1,x0=width,y0=height,x1=0,y1=0;
            double score=0; queue[0]=start; seen[start]=true;
            while(head<tail) {
                if((head&4095)==0)token.ThrowIfCancellationRequested();
                int i=queue[head++],x=i%width,y=i/width;
                x0=Math.Min(x0,x);y0=Math.Min(y0,y);x1=Math.Max(x1,x);y1=Math.Max(y1,y);score+=probability[i];
                void Add(int j) {if(!seen[j]&&probability[j]>=.3f){seen[j]=true;queue[tail++]=j;}}
                if(x>0)Add(i-1);if(x+1<width)Add(i+1);if(y>0)Add(i-width);if(y+1<height)Add(i+width);
            }
            if(tail<8||score/tail<.6||x1-x0<3||y1-y0<2)continue;
            float pad=Math.Max(2,(y1-y0)*.4f);
            components.Add((x0,y0,y1+1,new(Math.Max(0,(x0-pad)/width),Math.Max(0,(y0-pad)/height),
                Math.Min(1,(x1+pad+1)/width),Math.Min(1,(y1+pad+1)/height))));
            if(components.Count>256)throw new InvalidDataException("Image contains too many text regions. Crop smaller areas.");
        }
        // Compare unpadded detector components, not rounded crop coordinates.
        // Require a common vertical band across the entire row, so a series
        // of slightly shifted fragments cannot bridge two distinct lines.
        var sorted=components.OrderBy(b=>b.Top).ThenBy(b=>b.Left).ToArray();
        var byLeft=Comparer<(int Left,int Top,int Bottom,Box Crop)>.Create(static (a,b)=>
            a.Left!=b.Left?a.Left.CompareTo(b.Left):a.Top.CompareTo(b.Top));
        var result=new List<Box>(sorted.Length);
        for(int start=0;start<sorted.Length;){
            int end=start+1,bottom=sorted[start].Bottom,tallest=bottom-sorted[start].Top;
            for(;end<sorted.Length;end++){
                var next=sorted[end];
                int commonBottom=Math.Min(bottom,next.Bottom);
                int maxHeight=Math.Max(tallest,next.Bottom-next.Top);
                if(2*(commonBottom-next.Top)<maxHeight)break;
                bottom=commonBottom;tallest=maxHeight;
            }
            if(end-start>1)Array.Sort(sorted,start,end-start,byLeft);
            for(int i=start;i<end;i++)result.Add(sorted[i].Crop);
            start=end;
        }
        return result;
    }

    // Same BGR normalizations and right-hand zero tensor padding as Android.
    // Bilinear sampling uses crop-local bounds and compounds alpha against white.
    internal static float[] Tensor(OcrImage image,int left,int top,int sw,int sh,int scaledW,int h,int w,bool detector,CancellationToken token,float[]? scratch=null)
    {
        int length=3*h*w;
        float[] input=scratch!=null&&scratch.Length>=length?scratch:new float[length];
        byte[] pixels=image.Bgra;
        ReadOnlySpan<float> means=[.485f,.456f,.406f],stdev=[.229f,.224f,.225f];
        for(int y=0;y<h;++y) {
            token.ThrowIfCancellationRequested();
            // A narrower crop after a wide line must not inherit its pixels.
            if(scaledW<w&&ReferenceEquals(input,scratch))
                for(int c=0;c<3;c++)input.AsSpan((c*h+y)*w+scaledW,w-scaledW).Clear();
            double sy=Math.Clamp((y+.5)*sh/h-.5,0,sh-1)+top; int y0=(int)sy,y1=Math.Min(y0+1,top+sh-1);
            double fy=sy-y0;
            int row=y0*image.Width*4,below=y1*image.Width*4;
            for(int x=0;x<scaledW;++x) {
                double sx=Math.Clamp((x+.5)*sw/scaledW-.5,0,sw-1)+left;
                int x0=(int)sx,x1=Math.Min(x0+1,left+sw-1); double fx=sx-x0;
                int a=row+4*x0,b=row+4*x1,d=below+4*x0,e=below+4*x1;
                // JPEGs and most screen captures are opaque. Test all four
                // samples once, keeping the original operation order so even
                // partly transparent PNG edges produce the same floats.
                bool opaque=(pixels[a+3]&pixels[b+3]&pixels[d+3]&pixels[e+3])==255;
                for(int c=0;c<3;++c) {
                    static double White(byte[] data,int at,int channel){
                        double alpha=data[at+3]/255.0;
                        return data[at+channel]*alpha+255*(1-alpha);
                    }
                    float value=opaque
                        ?(float)((pixels[a+c]*(1-fx)+pixels[b+c]*fx)*(1-fy)+(pixels[d+c]*(1-fx)+pixels[e+c]*fx)*fy)
                        :(float)((White(pixels,a,c)*(1-fx)+White(pixels,b,c)*fx)*(1-fy)+(White(pixels,d,c)*(1-fx)+White(pixels,e,c)*fx)*fy);
                    input[c*h*w+y*w+x]=detector?(value/255f-means[c])/stdev[c]:value/127.5f-1;
                }
            }
        }
        return input;
    }
}
