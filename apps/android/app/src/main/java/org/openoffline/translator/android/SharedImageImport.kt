package org.openoffline.translator.android

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.net.Uri
import android.os.Process
import androidx.core.content.IntentCompat
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream
import java.nio.ByteBuffer

/** The system shares one explicitly granted image; no clipboard, path or
 * network URI is accepted. A second/mismatched URI is never followed. */
internal fun Intent.incomingImageUri():Uri? {
    if(action!=Intent.ACTION_SEND || type?.startsWith("image/")!=true)return null
    if((flags and Intent.FLAG_GRANT_READ_URI_PERMISSION)==0)return null
    return try {
        val stream=IntentCompat.getParcelableExtra(this,Intent.EXTRA_STREAM,Uri::class.java)
        val clip=clipData
        if(clip!=null && clip.itemCount!=1)return null
        val clipUri=clip?.getItemAt(0)?.uri
        if(stream!=null && clipUri!=null && stream!=clipUri)return null
        val uri=stream ?: clipUri ?: return null
        uri.takeIf { it.scheme=="content" && !it.authority.isNullOrBlank() }
    } catch(_:Exception){null}
}

/** Validate a real grant, not just an intent flag. Own private providers are
 * not share targets for this externally callable receiver. */
internal fun Context.canReadIncomingImage(uri:Uri):Boolean {
    if(uri.scheme!="content" || uri.authority.isNullOrBlank() ||
        uri.authority=="${packageName}.files")return false
    return try {
        val provider=packageManager.resolveContentProvider(requireNotNull(uri.authority),0) ?: return false
        if(provider.applicationInfo.uid==Process.myUid()) return false
        checkUriPermission(uri,Process.myPid(),Process.myUid(),Intent.FLAG_GRANT_READ_URI_PERMISSION)==PackageManager.PERMISSION_GRANTED
    } catch(_:Exception){false}
}

/** Hand the finished buffer to the decoder without a second copy of the entire image.
 * The stream never escapes, and slicing excludes unused capacity from the decoder input. */
internal fun readImageBytes(input:InputStream,maxBytes:Int,checkCancelled:()->Unit):ByteBuffer {
    val output=object:ByteArrayOutputStream() {
        fun buffer():ByteBuffer = ByteBuffer.wrap(buf,0,count).slice()
    }
    val chunk=ByteArray(65536)
    while(true) {
        checkCancelled()
        val count=input.read(chunk)
        if(count<0)break
        if(count==0) throw IOException("Unable to read image")
        if(output.size()>maxBytes-count) throw IOException("Image too large")
        output.write(chunk,0,count)
    }
    checkCancelled()
    if(output.size()==0)throw IOException("Empty image")
    return output.buffer()
}

/** Read the granted object once, without persisting it. Bound compressed bytes
 * and decoded dimensions, then validate actual image format with ImageDecoder. */
internal fun decodeIncomingImage(context:Context,uri:Uri,checkCancelled:()->Unit):Bitmap {
    if(!context.canReadIncomingImage(uri)) throw IOException("Image unavailable")
    val input=context.contentResolver.openInputStream(uri) ?: throw IOException("Image unavailable")
    val bytes=input.use {
        readImageBytes(it,50*1024*1024,checkCancelled)
    }
    return ImageDecoder.decodeBitmap(ImageDecoder.createSource(bytes)) { decoder,info,_ ->
        val w=info.size.width;val h=info.size.height
        if(w<=0 || h<=0 || w>16384 || h>16384 || w.toLong()*h>64L*1024*1024)throw IOException("Image too large")
        decoder.allocator=ImageDecoder.ALLOCATOR_SOFTWARE
        val scale=minOf(1f,2048f/maxOf(w,h))
        decoder.setTargetSize((w*scale).toInt().coerceAtLeast(1),(h*scale).toInt().coerceAtLeast(1))
    }
}
