package tachiyomi.decoder

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Rect
import java.io.InputStream

/** The Android app's own image library, which a few extensions decode with, over the phone's. */
class ImageDecoder private constructor(private var picture: Bitmap?) {
    val width: Int = picture!!.width
    val height: Int = picture!!.height

    fun decode(region: Rect = Rect(0, 0, width, height), sampleSize: Int = 1): Bitmap? {
        val whole = picture ?: return null
        val cut = Bitmap.createBitmap(whole, region.left, region.top, region.width(), region.height())
        if (sampleSize <= 1) return cut
        return Bitmap.createScaledBitmap(cut, maxOf(1, cut.width / sampleSize), maxOf(1, cut.height / sampleSize), true)
    }

    fun recycle() {
        picture = null
    }

    companion object {
        fun newInstance(stream: InputStream, cropBorders: Boolean = false, displayProfile: ByteArray? = null): ImageDecoder? =
            BitmapFactory.decodeStream(stream)?.let(::ImageDecoder)
    }
}
