package com.nemoyu.wheretostudy.nativeapp

import com.google.zxing.BinaryBitmap
import com.google.zxing.RGBLuminanceSource
import com.google.zxing.ResultMetadataType
import com.google.zxing.common.HybridBinarizer
import com.google.zxing.qrcode.QRCodeReader
import java.io.ByteArrayOutputStream
import java.util.Base64
import java.util.zip.Deflater
import java.util.zip.DeflaterOutputStream
import kotlin.random.Random
import org.junit.Assert.*
import org.junit.Test

class SharedTimetableCompressionTest {
    private val sample = fixture("schedule-share-v1.txt")
    private val sharedVector = fixture("schedule-share-z1.txt")

    @Test fun decodesCrossPlatformVectorWithOuterWhitespaceAndKeepsPlainTextEncoding() {
        val timetable = SharedTimetableCodec.decode(sample)
        assertEquals(timetable, SharedTimetableCodec.decode(sharedVector))
        assertEquals(timetable, SharedTimetableCodec.decode(" \n$sharedVector\r\n"))
        assertEquals("WTS1:", SharedTimetableCodec.encode(timetable).take(5))
    }

    @Test fun qrKeepsLegacyPayloadAt512Utf8BytesAndCompressesLongerInput() {
        fun padded(size: Int): String = sample.dropLast(1) +
            " ".repeat(size - sample.toByteArray(Charsets.UTF_8).size) + "}"
        val short = padded(512)
        val long = padded(513)
        assertEquals(512, short.toByteArray(Charsets.UTF_8).size)
        assertEquals(short, readQr(short).text)
        assertEquals("M", readQr(short).resultMetadata[ResultMetadataType.ERROR_CORRECTION_LEVEL])
        val packed = readQr(long).text
        assertEquals(shortest(long), packed)
        assertTrue(packed.length < 513)
        assertEquals(SharedTimetableCodec.decode(long), SharedTimetableCodec.decode(packed))
    }

    @Test fun fullSemesterQrRoundTripsAndFitsSingleCode() {
        val full = SharedTimetable("2026-09-07", (0 until 32).map { index ->
            SharedTimetableCourse("Synthetic seminar ${index + 1}", "Fixture teacher ${index % 9}",
                "Building ${index % 7} room ${200 + index}", index % 7 + 1, index % 12,
                index % 12, (1..16).toList())
        })
        val text = SharedTimetableCodec.encode(full)
        assertTrue(text.toByteArray(Charsets.UTF_8).size > 2_950)
        val qr = readQr(text)
        assertEquals(shortest(text), qr.text)
        assertTrue(qr.text.length <= 2_950)
        assertEquals("M", qr.resultMetadata[ResultMetadataType.ERROR_CORRECTION_LEVEL])
        assertEquals(SharedTimetableCodec.decode(text), SharedTimetableCodec.decode(qr.text))
    }

    @Test fun denseQrFallsBackToLAndOversizedPacketStillRequiresText() {
        val random = Random(359)
        fun randomField() = (1..128).map { "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"[random.nextInt(62)] }.joinToString("")
        val courses = (1..28).map { index ->
            SharedTimetableCourse(randomField(), randomField(), randomField(), index % 7 + 1, 0, 0, listOf(1))
        }
        fun text(count: Int) = SharedTimetableCodec.encode(SharedTimetable("2026-09-07", courses.take(count)))
        val candidate = (1..courses.size).map(::text).first { shortest(it).toByteArray(Charsets.UTF_8).size in 2_350..2_950 }
        val qr = readQr(candidate)
        assertEquals("L", qr.resultMetadata[ResultMetadataType.ERROR_CORRECTION_LEVEL])
        assertEquals(shortest(candidate), qr.text)
        assertEquals(SharedTimetableCodec.decode(candidate), SharedTimetableCodec.decode(qr.text))
        val tooLarge = text(courses.size)
        assertTrue(shortest(tooLarge).toByteArray(Charsets.UTF_8).size > 2_950)
        assertTrue(runCatching { SharedTimetableQr.pixels(tooLarge) }.isFailure)
        assertEquals(courses.size, SharedTimetableCodec.decode(tooLarge).courses.size)
    }

    @Test fun doesNotCompressWhenTheEncodedEnvelopeIsLonger() {
        val random = Random(97)
        val alphabet = (33..126).map(Int::toChar).filter { it !in listOf('"', '\\', '/') }
        fun randomField() = (1..128).map { alphabet[random.nextInt(alphabet.size)] }.joinToString("")
        val text = SharedTimetableCodec.encode(SharedTimetable("2026-09-07", (1..2).map { day ->
            SharedTimetableCourse(randomField(), randomField(), randomField(), day, 0, 1, listOf(1))
        }))
        assertTrue(text.toByteArray(Charsets.UTF_8).size > 512)
        assertTrue(wrapped(text).length >= text.toByteArray(Charsets.UTF_8).size)
        assertTrue(wrappedCompact(text).length >= text.toByteArray(Charsets.UTF_8).size)
        assertEquals(text, readQr(text).text)
    }

    @Test fun rejectsMalformedEnvelopeAndNonCanonicalBase64() {
        val compressed = zlib(sample.toByteArray(Charsets.UTF_8))
        val canonical = envelop(compressed)
        val withTailBits = (0..8).map { sample.dropLast(1) + " ".repeat(it) + "}" }
            .map { zlib(it.toByteArray(Charsets.UTF_8)) }.first { it.size % 3 != 0 }
        val base64 = envelop(withTailBits)
        val alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
        val nonCanonical = base64.dropLast(1) + alphabet[alphabet.indexOf(base64.last()) xor 1]
        val badChecksum = compressed.copyOf().also { it[it.lastIndex] = (it.last().toInt() xor 1).toByte() }
        val malformed = listOf(
            "WTSZ1:", "WTSZ1:A", "WTSZ1:AA+A", "WTSZ1:AA/A", "WTSZ1:AA A", "WTSZ1:AA\nA",
            "WTSZ1:中文", canonical + "=", nonCanonical, envelop(compressed.copyOf(compressed.size - 1)),
            envelop(badChecksum), envelop(compressed + byteArrayOf(0)),
            envelop(compressed + compressed), envelop(zlib(sample.toByteArray(Charsets.UTF_8), raw = true)),
            "WTSZ1:" + "A".repeat(2_945), canonical + " ".repeat(SharedTimetableCodec.maximumBytes),
        )
        malformed.forEach { value -> assertTrue("Rejected invalid envelope", runCatching { SharedTimetableCodec.decode(value) }.isFailure) }
    }

    @Test fun innerMustBeStrictUtf8OnePlainTimetableAndWithinExpansionLimit() {
        val (before, after) = sample.split("数学")
        val invalidUtf8 = before.toByteArray(Charsets.UTF_8) + byteArrayOf(0xc0.toByte(), 0xaf.toByte()) +
            after.toByteArray(Charsets.UTF_8)
        val badInner = listOf(
            wrapped(sharedVector), wrapped(" $sample"), wrapped("$sample "), wrapped("$sample\n"),
            wrapped(sample.replace("\"v\":1", "\"v\":2")), wrapped(sample.replace("\"d\":1", "\"d\":8")),
            envelop(zlib(invalidUtf8)),
        )
        badInner.forEach { value -> assertTrue("Rejected invalid inner payload", runCatching { SharedTimetableCodec.decode(value) }.isFailure) }
        val atLimit = sample.dropLast(1) +
            " ".repeat(SharedTimetableCodec.maximumBytes - sample.toByteArray(Charsets.UTF_8).size) + "}"
        assertEquals(SharedTimetableCodec.maximumBytes, atLimit.toByteArray(Charsets.UTF_8).size)
        assertEquals(SharedTimetableCodec.decode(sample), SharedTimetableCodec.decode(wrapped(atLimit)))
        assertTrue(runCatching { SharedTimetableCodec.decode(wrapped(atLimit.dropLast(1) + " }")) }.isFailure)
    }

    private fun fixture(name: String): String =
        requireNotNull(javaClass.getResourceAsStream("/$name")).bufferedReader().use { it.readText().trimEnd() }

    private fun readQr(text: String): com.google.zxing.Result {
        val pixels = SharedTimetableQr.pixels(text)
        return QRCodeReader().decode(BinaryBitmap(HybridBinarizer(RGBLuminanceSource(768, 768, pixels))))
    }

    private fun wrapped(value: String): String = envelop(zlib(value.toByteArray(Charsets.UTF_8)))
    private fun envelop(bytes: ByteArray): String = "WTSZ1:" + Base64.getUrlEncoder().withoutPadding().encodeToString(bytes)
    private fun wrappedCompact(value: String): String = "WTSZ2:" + Base64.getUrlEncoder().withoutPadding()
        .encodeToString(zlib(SharedTimetableCompact.encode(SharedTimetableCodec.decode(value))))
    private fun shortest(value: String): String =
        listOf(value, wrapped(value), wrappedCompact(value)).minBy { it.toByteArray(Charsets.UTF_8).size }

    private fun zlib(value: ByteArray, raw: Boolean = false): ByteArray {
        val output = ByteArrayOutputStream()
        val deflater = Deflater(9, raw)
        try {
            DeflaterOutputStream(output, deflater).use { it.write(value) }
        } finally {
            deflater.end()
        }
        return output.toByteArray()
    }
}
