package org.openoffline.translator.android.camera

import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.graphics.ImageFormat
import android.media.Image
import java.nio.ByteBuffer
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

object CameraPixels {
    internal class Plane(val buffer:ByteBuffer,val rowStride:Int,val pixelStride:Int) {
        private val start=buffer.position()
        fun row(y:Int)=start+y*rowStride
        fun read(row:Int,x:Int)=buffer.get(row+x*pixelStride).toInt() and 255
    }
    internal class Frame(val pixels:IntArray,val width:Int,val height:Int)

    /** YUV_420_888 planes may have independent row/pixel strides and nonzero positions. */
    fun yuv(image:Image,rotation:Int,maxSide:Int=1600):Bitmap {
        require(image.format==ImageFormat.YUV_420_888)
        val planes=image.planes
        require(planes.size==3)
        val crop=image.cropRect
        fun plane(i:Int)=planes[i].let { Plane(it.buffer,it.rowStride,it.pixelStride) }
        val frame=convert(plane(0),plane(1),plane(2),crop.left,crop.top,crop.width(),crop.height(),rotation,maxSide)
        return Bitmap.createBitmap(frame.pixels,frame.width,frame.height,Bitmap.Config.ARGB_8888)
    }

    /** Rotate into the output array while converting, without a second full-size bitmap.
     * Chroma coordinates belong to the sensor, including when a crop starts on an odd pixel. */
    internal fun convert(luma:Plane,u:Plane,v:Plane,left:Int,top:Int,width:Int,height:Int,
                         rotation:Int,maxSide:Int):Frame {
        require(left>=0 && top>=0 && width>0 && height>0 && maxSide in 32..3072)
        val scale=min(1f,maxSide.toFloat()/max(width,height))
        val w=max(1,(width*scale).roundToInt())
        val h=max(1,(height*scale).roundToInt())
        val step=when(rotation) {
            0 -> 1
            90 -> h
            180 -> -1
            270 -> -h
            else -> throw IllegalArgumentException("Expected right-angle rotation")
        }
        val columns=IntArray(w) { left+min(width-1,(it/scale).toInt()) }
        val pixels=IntArray(w*h)
        for(y in 0 until h) {
            val sy=top+min(height-1,(y/scale).toInt())
            val yRow=luma.row(sy)
            val uRow=u.row(sy/2)
            val vRow=v.row(sy/2)
            var index=when(rotation) {
                0 -> y*w
                90 -> h-1-y
                180 -> pixels.lastIndex-y*w
                else -> (w-1)*h+y
            }
            for(sx in columns) {
                pixels[index]=yuvColor(luma.read(yRow,sx),u.read(uRow,sx/2),v.read(vRow,sx/2))
                index+=step
            }
        }
        return if(rotation%180==0)Frame(pixels,w,h) else Frame(pixels,h,w)
    }
    /** Limited-range BT.601 conversion used by Android camera YUV output. */
    fun yuvColor(y:Int,u:Int,v:Int):Int {
        val c=max(0,y-16);val d=u-128;val e=v-128
        val r=((298*c+409*e+128) shr 8).coerceIn(0,255)
        val g=((298*c-100*d-208*e+128) shr 8).coerceIn(0,255)
        val b=((298*c+516*d+128) shr 8).coerceIn(0,255)
        return (255 shl 24) or (r shl 16) or (g shl 8) or b
    }
    /** ImageDecoder applies camera JPEG EXIF orientation exactly once. */
    fun jpeg(bytes:ByteArray,maxSide:Int=3072):Bitmap {
        require(bytes.isNotEmpty() && maxSide in 32..4096)
        return ImageDecoder.decodeBitmap(ImageDecoder.createSource(ByteBuffer.wrap(bytes))){decoder,info,_->
            decoder.allocator=ImageDecoder.ALLOCATOR_SOFTWARE
            val scale=min(1f,maxSide.toFloat()/max(info.size.width,info.size.height))
            decoder.setTargetSize(max(1,(info.size.width*scale).roundToInt()),max(1,(info.size.height*scale).roundToInt()))
        }
    }
}
