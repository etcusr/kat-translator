package org.openoffline.translator.android.camera
import java.nio.ByteBuffer
import org.junit.Assert.*
import org.junit.Test
class CameraGeometryTest {
    @Test fun sensorRotationAccountsForEveryDisplayOrientation(){
        assertEquals(listOf(90,0,270,180),listOf(0,90,180,270).map{CameraGeometry.rotation(90,it)})
        assertEquals(listOf(270,180,90,0),listOf(0,90,180,270).map{CameraGeometry.rotation(270,it)})
    }
    @Test fun uprightCoordinatesHaveAnExactInverse(){
        for(rotation in listOf(0,90,180,270)){
            val p=CameraGeometry.upright(.2f,.7f,rotation);val raw=CameraGeometry.sensor(p.first,p.second,rotation)
            assertEquals(.2f,raw.first,.00001f);assertEquals(.7f,raw.second,.00001f)
        }
        assertEquals(1f to 0f,CameraGeometry.upright(0f,0f,90))
    }
    @Test fun focusUndoesPreviewFillCrop(){
        // A square view displays only the central half of a 2:1 buffer.
        val left=CameraGeometry.focus(0f,.5f,100,100,200,100,0)
        val right=CameraGeometry.focus(1f,.5f,100,100,200,100,0)
        assertEquals(.25f,left.first,.00001f);assertEquals(.75f,right.first,.00001f)
        val center=CameraGeometry.focus(.5f,.5f,900,1600,1280,720,90)
        assertEquals(.5f,center.first,.00001f);assertEquals(.5f,center.second,.00001f)
    }
    @Test fun perspectiveRejectsCrossedAndDegenerateCorners(){
        ImagePerspective.validate(floatArrayOf(.1f,.1f,.9f,.2f,.8f,.9f,.2f,.8f))
        assertThrows(IllegalArgumentException::class.java){ImagePerspective.validate(floatArrayOf(0f,0f,1f,1f,1f,0f,0f,1f))}
        assertThrows(IllegalArgumentException::class.java){ImagePerspective.validate(floatArrayOf(0f,0f,0f,0f,0f,0f,0f,0f))}
        assertThrows(IllegalArgumentException::class.java){ImagePerspective.validate(floatArrayOf(Float.NaN,0f,1f,0f,1f,1f,0f,1f))}
    }
    @Test fun cameraYuvConversionUsesAllThreeComponents(){
        assertEquals(0xff000000.toInt(),CameraPixels.yuvColor(16,128,128))
        assertEquals(0xffffffff.toInt(),CameraPixels.yuvColor(235,128,128))
        val red=CameraPixels.yuvColor(81,90,240)
        assertTrue((red ushr 16 and 255)>=250);assertTrue((red ushr 8 and 255)<=3);assertTrue((red and 255)<=3)
    }

    @Test fun oddCropRespectsIndependentPlaneOffsetsStridesAndEveryRotation() {
        fun plane(start:Int,row:Int,pixel:Int,indices:List<Int>,values:List<Int>):CameraPixels.Plane {
            val data=ByteBuffer.allocateDirect(indices.max()+1)
            data.position(start)
            indices.forEachIndexed { i,index -> data.put(index,values[i].toByte()) }
            return CameraPixels.Plane(data.asReadOnlyBuffer(),row,pixel)
        }
        // Crop [1,1]..[3,2]. The second and third columns share chroma, the two rows do not.
        val y=plane(2,6,1,listOf(9,10,11,15,16,17),listOf(70,80,90,100,110,120))
        val u=plane(1,5,2,listOf(1,3,6,8),listOf(110,120,130,140))
        val v=plane(3,4,1,listOf(3,4,7,8),listOf(140,130,120,110))
        val colors=IntArray(6) { i ->
            val chroma=listOf(0,1,1,2,3,3)[i]
            CameraPixels.yuvColor(70+i*10,110+chroma*10,140-chroma*10)
        }
        val orders=mapOf(0 to listOf(0,1,2,3,4,5),90 to listOf(3,0,4,1,5,2),
            180 to listOf(5,4,3,2,1,0),270 to listOf(2,5,1,4,0,3))
        for((rotation,order) in orders) {
            val frame=CameraPixels.convert(y,u,v,1,1,3,2,rotation,1600)
            assertEquals(if(rotation%180==0)3 else 2,frame.width)
            assertEquals(if(rotation%180==0)2 else 3,frame.height)
            assertArrayEquals(order.map { colors[it] }.toIntArray(),frame.pixels)
        }
        assertEquals(listOf(2,1,3),listOf(y,u,v).map { it.buffer.position() })
    }

    @Test fun downsamplingAndRotationKeepTheSameSensorSamples() {
        val y=CameraPixels.Plane(ByteBuffer.wrap(ByteArray(64*4) { it.toByte() }),64,1)
        val neutral=CameraPixels.Plane(ByteBuffer.wrap(ByteArray(32*2) { 128.toByte() }),32,1)
        val frame=CameraPixels.convert(y,neutral,neutral,0,0,64,4,90,32)
        assertEquals(2,frame.width)
        assertEquals(32,frame.height)
        for(i in 0 until 32) {
            assertEquals(CameraPixels.yuvColor(128+i*2,128,128),frame.pixels[i*2])
            assertEquals(CameraPixels.yuvColor(i*2,128,128),frame.pixels[i*2+1])
        }
    }
}
