using Kat.Core;
using System.IO;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace Kat.Desktop;

internal static class ImageInput
{
    public static OcrImage ReadLocal(string path)
    {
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
        var decoder=BitmapDecoder.Create(file,BitmapCreateOptions.PreservePixelFormat|BitmapCreateOptions.DelayCreation,BitmapCacheOption.None);
        if(decoder is not (PngBitmapDecoder or JpegBitmapDecoder or BmpBitmapDecoder)||decoder.Frames.Count!=1)
            throw new InvalidDataException("Use one PNG, JPEG or BMP image.");
        return FromBitmap(decoder.Frames[0]);
    }
    internal static OcrImage FromBitmap(BitmapSource source)
    {
        int w=source.PixelWidth,h=source.PixelHeight;
        if(w<=0||h<=0||(long)w*h>OcrImage.MaximumPixels)throw new InvalidDataException("Image pixel limit exceeded.");
        var bgra=source.Format==PixelFormats.Bgra32?source:new FormatConvertedBitmap(source,PixelFormats.Bgra32,null,0);
        byte[] pixels=new byte[checked(w*h*4)];
        bgra.CopyPixels(pixels,w*4,0);
        return new OcrImage(w,h,pixels);
    }
}
