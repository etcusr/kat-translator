using Kat.Core;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace Kat.Desktop;

internal static class ImageInput
{
    public static OcrImage ReadLocal(string path,CancellationToken cancel=default)
    {
        cancel.ThrowIfCancellationRequested();
        if(path.Length<3 || !char.IsAsciiLetter(path[0]) || path[1]!=':' || path[2] is not ('\\' or '/') ||
            !Path.IsPathFullyQualified(path))throw new InvalidDataException("Choose a local image.");
        path=Path.GetFullPath(path);
        string root=Path.GetPathRoot(path)!;
        if(new DriveInfo(root).DriveType is not (DriveType.Fixed or DriveType.Removable or DriveType.CDRom))
            throw new InvalidDataException("Choose local storage.");
        for(string? p=path;p!=null&&p!=root;p=Path.GetDirectoryName(p))
            if((File.GetAttributes(p)&FileAttributes.ReparsePoint)!=0)throw new InvalidDataException("Choose a local copy.");
        using var file=new FileStream(path,FileMode.Open,FileAccess.Read,FileShare.Read);
        if(file.Length<16||file.Length>32*1024*1024)throw new InvalidDataException("Image file exceeds size limit.");
        // Local stream only; approved WIC formats, check dimensions before pixel copy.
        Span<byte> header=stackalloc byte[21];
        int count=file.Read(header);file.Position=0;
        bool webp=IsStillWebP(header[..count]);
        var decoder=BitmapDecoder.Create(file,BitmapCreateOptions.PreservePixelFormat|BitmapCreateOptions.DelayCreation,BitmapCacheOption.None);
        bool supported=decoder is PngBitmapDecoder or JpegBitmapDecoder or BmpBitmapDecoder||
            webp&&decoder.CodecInfo.ContainerFormat==new Guid("e094b0e2-67f2-45b3-b0ea-115337ca7cf3");
        if(!supported||decoder.Frames.Count!=1)
            throw new InvalidDataException("Use one PNG, JPEG, BMP or supported static WebP image.");
        var frame=decoder.Frames[0];
        return FromBitmap(frame,decoder is JpegBitmapDecoder?Orientation(frame):1,cancel);
    }

    // WIC can expose only the first frame of an animated WebP. Reject its
    // animation flag even if the decoder advertises a single frame.
    internal static bool IsStillWebP(ReadOnlySpan<byte> header)=>
        header.Length>=21&&header[..4].SequenceEqual("RIFF"u8)&&header[8..12].SequenceEqual("WEBP"u8)&&
        (header[12..16].SequenceEqual("VP8 "u8)||header[12..16].SequenceEqual("VP8L"u8)||
            header[12..16].SequenceEqual("VP8X"u8)&&(header[20]&2)==0);

    private static int Orientation(BitmapFrame frame)
    {
        try{
            if(frame.Metadata is BitmapMetadata meta &&
                meta.GetQuery("/app1/ifd/{ushort=274}") is ushort value && value is >=2 and <=8)
                return value;
        }
        catch(Exception e) when(e is NotSupportedException or ArgumentException or InvalidOperationException or IOException or COMException or FormatException){
            // A missing or unreadable optional tag must not discard a decodable JPEG.
        }
        return 1;
    }

    internal static OcrImage FromBitmap(BitmapSource source,int orientation=1,CancellationToken cancel=default)
    {
        cancel.ThrowIfCancellationRequested();
        int w=source.PixelWidth,h=source.PixelHeight;
        if(w<=0||h<=0||(long)w*h>OcrImage.MaximumPixels)throw new InvalidDataException("Image pixel limit exceeded.");
        var bgra=source.Format==PixelFormats.Bgra32?source:new FormatConvertedBitmap(source,PixelFormats.Bgra32,null,0);
        byte[] pixels=new byte[checked(w*h*4)];
        if(orientation is <2 or >8){
            bgra.CopyPixels(pixels,w*4,0);
            cancel.ThrowIfCancellationRequested();
            return new OcrImage(w,h,pixels);
        }

        // Read JPEG scanlines in order. Only the result needs a full-frame
        // buffer. Use the same upright pixels for recognition, preview and history.
        bool transpose=orientation>=5;
        int width=transpose?h:w,height=transpose?w:h;
        int rows=Math.Clamp(65536/w,1,h);
        var strip=new byte[rows*w*4];
        var output=MemoryMarshal.Cast<byte,uint>(pixels.AsSpan());
        int step=orientation switch{2 or 3=>-1,4=>1,5 or 6=>width,_=>-width};
        for(int top=0;top<h;top+=rows){
            cancel.ThrowIfCancellationRequested();
            int count=Math.Min(rows,h-top);
            bgra.CopyPixels(new Int32Rect(0,top,w,count),strip,w*4,0);
            var input=MemoryMarshal.Cast<byte,uint>(strip.AsSpan());
            for(int y=top;y<top+count;y++){
                int dest=orientation switch{
                    2=>(y+1)*w-1,3=>(h-y)*w-1,4=>(h-y-1)*w,
                    5=>y,6=>h-y-1,7=>w*h-1-y,_=>(w-1)*h+y
                };
                int src=(y-top)*w;
                for(int x=0;x<w;x++,dest+=step)output[dest]=input[src+x];
            }
        }
        return new OcrImage(width,height,pixels);
    }
}
