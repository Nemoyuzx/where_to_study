package com.nemoyu.wheretostudy.nativeapp

import android.content.ContentResolver
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import com.google.zxing.BarcodeFormat
import com.google.zxing.BinaryBitmap
import com.google.zxing.DecodeHintType
import com.google.zxing.EncodeHintType
import com.google.zxing.RGBLuminanceSource
import com.google.zxing.WriterException
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.qrcode.QRCodeReader
import com.google.zxing.qrcode.QRCodeWriter
import com.google.zxing.qrcode.decoder.ErrorCorrectionLevel

internal object SharedTimetableQr {
    private const val imageSize = 768

    fun pixels(text: String): IntArray {
        val payload = SharedTimetableCodec.qrPayload(text)
        val writer = QRCodeWriter()
        val matrix = try {
            writer.encode(payload, BarcodeFormat.QR_CODE, imageSize, imageSize,
                mapOf(EncodeHintType.CHARACTER_SET to "UTF-8", EncodeHintType.ERROR_CORRECTION to ErrorCorrectionLevel.M))
        } catch (_: WriterException) {
            writer.encode(payload, BarcodeFormat.QR_CODE, imageSize, imageSize,
                mapOf(EncodeHintType.CHARACTER_SET to "UTF-8", EncodeHintType.ERROR_CORRECTION to ErrorCorrectionLevel.L))
        }
        return IntArray(imageSize * imageSize) { index ->
            if (matrix[index % imageSize, index / imageSize]) 0xff000000.toInt() else -1
        }
    }

    fun bitmap(text: String): Bitmap =
        Bitmap.createBitmap(pixels(text), imageSize, imageSize, Bitmap.Config.ARGB_8888)

    fun decodePixels(width: Int, height: Int, pixels: IntArray): String {
        val reader = QRCodeReader()
        val source = RGBLuminanceSource(width, height, pixels)
        val hints = mapOf(DecodeHintType.TRY_HARDER to true, DecodeHintType.CHARACTER_SET to "UTF-8")
        return runCatching { reader.decode(BinaryBitmap(HybridBinarizer(source)), hints).text }.getOrElse {
            reader.reset()
            reader.decode(BinaryBitmap(HybridBinarizer(source.invert())), hints).text
        }
    }

    fun readImage(resolver: ContentResolver, uri: Uri): SharedTimetable {
        require(uri.scheme == "content")
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        requireNotNull(resolver.openInputStream(uri)).use { BitmapFactory.decodeStream(it, null, options) }
        require(options.outWidth in 1..32_768 && options.outHeight in 1..32_768)
        var sample = 1
        while (maxOf(options.outHeight, options.outWidth) / sample > 1_920) sample *= 2
        options.inSampleSize = sample
        options.inJustDecodeBounds = false
        val bitmap = requireNotNull(resolver.openInputStream(uri)).use {
            requireNotNull(BitmapFactory.decodeStream(it, null, options))
        }
        try {
            val pixels = IntArray(bitmap.width * bitmap.height)
            bitmap.getPixels(pixels, 0, bitmap.width, 0, 0, bitmap.width, bitmap.height)
            return SharedTimetableCodec.decode(decodePixels(bitmap.width, bitmap.height, pixels))
        } finally {
            bitmap.recycle()
        }
    }
}
