namespace Kat.Core;

/// Bounded sampling of recognized block and its exterior ring. This follows
/// the current Mac OverlayPalette median/background agreement and sRGB luma
/// decision; sample the original BGRA buffer directly instead of resampling
/// the entire image. No image content leaves the device.
public static class OverlayPalette
{
    public readonly record struct Palette(byte Red,byte Green,byte Blue,byte Ink);
    private readonly record struct Rgb(double R,double G,double B)
    {
        public static Rgb operator +(Rgb a,Rgb b)=>new(a.R+b.R,a.G+b.G,a.B+b.B);
        public static Rgb operator /(Rgb a,double value)=>new(a.R/value,a.G/value,a.B/value);
        internal double DistanceSquared(Rgb b)=>Math.Pow(R-b.R,2)+Math.Pow(G-b.G,2)+Math.Pow(B-b.B,2);
    }
    public static Palette Colors(OcrImage image,OcrLine region)
    {
        image.Validate();
        if(region.Left<0||region.Top<0||region.Right>image.Width||region.Bottom>image.Height||region.Right<=region.Left||region.Bottom<=region.Top)
            throw new InvalidDataException("Invalid overlay palette region.");
        Rgb Sample(double x,double y){
            int ix=Math.Clamp((int)x,0,image.Width-1),iy=Math.Clamp((int)y,0,image.Height-1),i=checked((iy*image.Width+ix)*4);
            var p=image.Bgra;double a=p[i+3]/255d/255d;return new(p[i+2]*a,p[i+1]*a,p[i]*a);
        }
        // Keep maximum sample count independent of input size, equivalent to
        // the 384-side Mac sample grid and narrow normalized exterior ring.
        var interior=new List<Rgb>(117);var exterior=new List<Rgb>(52);
        double width=region.Right-region.Left,height=region.Bottom-region.Top;
        for(int row=0;row<=8;row++)for(int col=0;col<=12;col++)
            interior.Add(Sample(region.Left+col/12d*width,region.Top+row/8d*height));
        double marginX=Math.Max(1,1.5/384*image.Width),marginY=Math.Max(1,1.5/384*image.Height);
        for(int i=0;i<=12;i++){
            double x=region.Left+i/12d*width,y=region.Top+i/12d*height;
            exterior.Add(Sample(x,region.Top-marginY));exterior.Add(Sample(x,region.Bottom+marginY));
            exterior.Add(Sample(region.Left-marginX,y));exterior.Add(Sample(region.Right+marginX,y));
        }
        static Rgb? Background(IEnumerable<Rgb> source,double agreement){
            var values=source.ToArray();var center=new Rgb(values.Select(x=>x.R).Order().ElementAt(values.Length/2),
                values.Select(x=>x.G).Order().ElementAt(values.Length/2),values.Select(x=>x.B).Order().ElementAt(values.Length/2));
            var paper=values.Where(x=>x.DistanceSquared(center)<0.014).ToArray();
            if(paper.Length<agreement*values.Length)return null;
            return paper.Aggregate(new Rgb(),(a,b)=>a+b)/paper.Length;
        }
        var mean=Background(exterior,.8)??Background(interior.Concat(exterior),.5);
        if(mean is not Rgb color)return new(23,23,23,255);
        static double Linear(double c)=>c<=.04045?c/12.92:Math.Pow((c+.055)/1.055,2.4);
        static byte Byte(double c)=>(byte)Math.Clamp(Math.Round(c*255),0,255);
        double luma=Linear(color.R)*.2126+Linear(color.G)*.7152+Linear(color.B)*.0722;
        return new(Byte(color.R),Byte(color.G),Byte(color.B),luma>.179?(byte)0:(byte)255);
    }
}
