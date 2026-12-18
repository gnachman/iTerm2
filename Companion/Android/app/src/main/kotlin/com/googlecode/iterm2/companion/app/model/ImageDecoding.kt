package com.googlecode.iterm2.companion.app.model

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import com.googlecode.iterm2.companion.app.identity.BuddyLog

/**
 * Decodes [bytes], halving the image until it fits within [maxWidth] by [maxHeight], so
 * memory goes to what will be shown. Null when it isn't an image Android reads, or when it
 * claims more than [maxSourcePixels], which is refused before any pixel memory is spent.
 */
fun decodeDownsampled(bytes: ByteArray, maxWidth: Int, maxHeight: Int, maxSourcePixels: Long): Bitmap? {
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
    val w = bounds.outWidth
    val h = bounds.outHeight
    if (w <= 0 || h <= 0 || w.toLong() * h > maxSourcePixels) {
        BuddyLog.log("Refusing a ${w}x$h image")
        return null
    }
    var sample = 1
    // Halved only while the half would still exceed the bound, so an image exactly twice the bound keeps its detail.
    while (w / (sample * 2) > maxWidth.coerceAtLeast(1) || h / (sample * 2) > maxHeight.coerceAtLeast(1)) sample *= 2
    return BitmapFactory.decodeByteArray(bytes, 0, bytes.size, BitmapFactory.Options().apply { inSampleSize = sample })
}
