using Kat.Core;

namespace Kat.Smoke;
internal static class OverlayPaletteAcceptance
{
    internal static void Run()
    {
        const int width=384,height=384;
        var line=new OcrLine(72,104,300,224,"fixture");
        OcrImage Field(byte r,byte g,byte b,byte ink){
            byte[] data=new byte[width*height*4];
            for(int y=0;y<height;y++)for(int x=0;x<width;x++){
                int i=(y*width+x)*4;bool glyph=x>80&&x<295&&y>110&&y<216&&x%7<6;
                data[i]=glyph?ink:b;data[i+1]=glyph?ink:g;data[i+2]=glyph?ink:r;data[i+3]=255;
            }
            return new(width,height,data);
        }
        void Check(OcrImage image,OverlayPalette.Palette want,string name)
        {
            var before=(byte[])image.Bgra.Clone();
            if(OverlayPalette.Colors(image,line)!=want||!before.SequenceEqual(image.Bgra))throw new Exception("Palette mismatch: "+name);
        }
        Check(Field(246,242,230,8),new(246,242,230,0),"light paper");
        Check(Field(22,28,34,245),new(22,28,34,255),"dark screenshot");
        Check(Field(150,218,162,20),new(150,218,162,0),"colored bubble");
        // No conservative agreement among three deterministic separated
        // colors; the exact neutral dark Mac fallback is appropriate.
        var photo=Field(0,0,0,0);
        for(int y=0;y<height;y++)for(int x=0;x<width;x++){
            int i=(y*width+x)*4;
            int k=((x/11)+(y/13))%3;
            photo.Bgra[i]=(byte)(k==0?255:0);photo.Bgra[i+1]=(byte)(k==1?255:0);photo.Bgra[i+2]=(byte)(k==2?255:0);
        }
        Check(photo,new(23,23,23,255),"varying photographic background");
        try{OverlayPalette.Colors(photo,line with{Left=-1});throw new Exception("Invalid region accepted.");}catch(InvalidDataException){}
        Console.WriteLine("OVERLAY_PALETTE_PASS dominant exterior ring on light, dark and colored regions despite dense glyphs; photographic fallback, no mutated source bytes, exact bounds.");
    }
}
