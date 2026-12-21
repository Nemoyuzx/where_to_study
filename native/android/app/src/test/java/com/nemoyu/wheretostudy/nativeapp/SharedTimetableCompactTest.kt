package com.nemoyu.wheretostudy.nativeapp

import java.io.ByteArrayOutputStream
import java.util.Base64
import java.util.zip.Deflater
import java.util.zip.DeflaterOutputStream
import java.util.zip.InflaterInputStream
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class SharedTimetableCompactTest {
    @Test fun crossPlatformVectorsMatchRawBytesAndExistingNormalizedDocuments() {
        val small = fixture("schedule-share-v1.txt")
        val smallCompact = fixture("schedule-share-z2.txt")
        assertEquals(SharedTimetableCodec.decode(small), SharedTimetableCodec.decode(smallCompact))
        assertArrayEquals(inflate(smallCompact), SharedTimetableCompact.encode(SharedTimetableCodec.decode(small)))
        assertEquals(small, SharedTimetableCodec.qrPayload(small))

        val multi = fixture("schedule-share-v1-multi.txt")
        val multiCompact = fixture("schedule-share-z2-multi.txt")
        val original = SharedTimetableCompact.decode(inflate(multiCompact))
        assertEquals(14, original.courses.size)
        assertEquals(original.courses.first(), original.courses.last())
        assertEquals(13, SharedTimetableCodec.decode(multi).courses.size)
        assertEquals(SharedTimetableCodec.decode(multi), SharedTimetableCodec.decode(" \n$multiCompact\r\n"))
        assertArrayEquals(inflate(multiCompact), SharedTimetableCompact.encode(original))
        val generated = SharedTimetableCodec.qrPayload(multi)
        assertTrue(generated.startsWith("WTSZ2:"))
        assertArrayEquals(inflate(multiCompact), inflate(generated))
    }

    @Test fun fullSyntheticSemesterFits512BytesAndLosslesslyKeepsAllFields() {
        val text = SharedTimetableCodec.encode(fullSemester("2026-09-07"))
        val original = SharedTimetableCodec.decode(text)
        val oldCompressed = wrap(text.toByteArray(Charsets.UTF_8), "WTSZ1:")
        val compact = SharedTimetableCodec.qrPayload(text)
        assertEquals(55, original.courses.size)
        assertTrue(oldCompressed.length > 512)
        assertTrue(compact.startsWith("WTSZ2:") && compact.length <= 512)
        assertEquals(original, SharedTimetableCodec.decode(compact))
        assertEquals(original, SharedTimetableCodec.decode(oldCompressed))
        assertEquals(original, SharedTimetableCompact.decode(inflate(compact)))
        val qr = SharedTimetableQr.pixels(text)
        assertEquals(compact, SharedTimetableQr.decodePixels(768, 768, qr))
    }

    @Test fun allThreeIndexColumnsSupportNineBitIdsAndPreserveExactTextAndOrder() {
        val rows = (0 until 260).map { index ->
            SharedTimetableCourse("Course $index", "Teacher $index", "Room $index",
                index % 7 + 1, index % 14, index % 14, uniqueWeeks(index))
        }
        val mixedText = listOf(
            SharedTimetableCourse("\uFEFF" + "数学".repeat(62) + "📚", "\uFEFFABC", "教室", 7, 13, 13, listOf(53)),
            SharedTimetableCourse("é", "", "Room", 2, 0, 1, listOf(1, 2)),
            SharedTimetableCourse("e\u0301", "", "room", 2, 0, 1, listOf(1, 3)),
        )
        val timetable = SharedTimetable("2026-09-07", rows + mixedText)
        val raw = SharedTimetableCompact.encode(timetable)
        assertEquals(timetable, SharedTimetableCompact.decode(raw))
        assertArrayEquals(raw, SharedTimetableCompact.encode(SharedTimetableCompact.decode(raw)))
    }

    @Test fun rejectsMalformedBinaryCountsDatesStringsWeeksColumnsAndTrailingBytes() {
        val raw = inflate(fixture("schedule-share-z2.txt"))
        val multi = inflate(fixture("schedule-share-z2-multi.txt"))
        // Replace the shorter UTF-16LE name in the small fixture with semantically identical UTF-8.
        val nonShortestString = raw.copyOfRange(0, 5) + byteArrayOf(12) +
            "数学".toByteArray(Charsets.UTF_8) + raw.copyOfRange(10, raw.size)
        val malformed = listOf(
            changed(raw, 0, 100), changed(raw, 1, 13), changed(raw, 2, 8),
            changed(raw, 3, 0), changed(raw, 4, 0), changed(raw, 4, 2),
            raw.copyOfRange(0, 3) + byteArrayOf(0x81.toByte(), 0) + raw.copyOfRange(4, raw.size),
            raw.copyOfRange(0, 3) + byteArrayOf(0x81.toByte(), 0x80.toByte(), 1) + raw.copyOfRange(4, raw.size),
            changed(changed(raw, 6, 0), 7, 0xd8), changed(raw, 19, 0xc0),
            nonShortestString, changed(raw, 24, 0), changed(raw, 25, 0), changed(raw, 26, 1),
            changed(raw, 26, 2), changed(raw, 27, 7), changed(raw, 27, 8),
            changed(raw, 28, 0xe0), changed(raw, 28, 0x21),
            changed(multi, 121, (multi[121].toInt() and 0xf8) or 7),
            changed(multi, 121, (multi[121].toInt() and 0xf8) or 1),
            raw.copyOf(raw.size - 1), raw + byteArrayOf(0),
        )
        malformed.forEachIndexed { index, bytes ->
            assertTrue("Invalid binary case $index", runCatching { SharedTimetableCodec.decode(wrap(bytes)) }.isFailure)
        }
    }

    @Test fun dictionaryEntriesMustBeUniqueAndReferencedInFirstOccurrenceOrder() {
        val raw = byteArrayOf(26, 9, 7, 2,
            2, 2, 'A'.code.toByte(), 0, 2, 'B'.code.toByte(), 0,
            1, 0, 1, 1, 2, 8, 0, 0)
        assertEquals(listOf("A", "B"), SharedTimetableCodec.decode(wrap(raw)).courses.map { it.name })
        assertTrue(runCatching { SharedTimetableCodec.decode(wrap(changed(raw, 9, 'A'.code))) }.isFailure)
        assertTrue(runCatching { SharedTimetableCodec.decode(wrap(changed(raw, 15, 0))) }.isFailure)
        assertTrue(runCatching { SharedTimetableCodec.decode(wrap(changed(raw, 15, 1))) }.isFailure)
    }

    @Test fun rejectsMalformedCompressedEnvelopeAndOversizedExpandedOrStoredDocument() {
        val raw = inflate(fixture("schedule-share-z2.txt"))
        val compressed = compress(raw)
        val canonical = envelop(compressed)
        val padded = listOf(compressed, compress(inflate(fixture("schedule-share-z2-multi.txt"))))
            .first { it.size % 3 != 0 }.let { envelop(it) }
        val alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
        val nonCanonical = padded.dropLast(1) + alphabet[alphabet.indexOf(padded.last()) xor 1]
        val invalid = listOf(
            canonical + "=", nonCanonical, "WTSZ2:AA+A", "WTSZ2:A", canonical + " ".repeat(SharedTimetableCodec.maximumBytes),
            envelop(compressed.copyOf(compressed.size - 1)), envelop(compressed + byteArrayOf(0)),
            envelop(compressed + compressed), envelop(changed(compressed, compressed.lastIndex, compressed.last().toInt() xor 1)),
            "WTSZ2:" + "A".repeat(2_945), wrap(ByteArray(SharedTimetableCodec.maximumBytes + 1)),
        )
        invalid.forEach { assertTrue(runCatching { SharedTimetableCodec.decode(it) }.isFailure) }

        val oversized = SharedTimetable("2026-09-07", (0 until 512).map { index ->
            SharedTimetableCourse("A".repeat(128), "B".repeat(128), "C".repeat(128),
                1, 0, 1, uniqueWeeks(index))
        })
        val compact = wrap(SharedTimetableCompact.encode(oversized))
        assertTrue(compact.length <= 2_950)
        assertEquals(512, SharedTimetableCompact.decode(inflate(compact)).courses.size)
        assertTrue(runCatching { SharedTimetableCodec.encode(oversized) }.isFailure)
        assertTrue(runCatching { SharedTimetableCodec.decode(compact) }.isFailure)
    }

    @Test fun repeatedRowsCannotBypassThePlainDocumentSizeLimit() {
        val row = SharedTimetableCourse("汉".repeat(128), "师".repeat(128), "室".repeat(128), 1, 0, 1, listOf(1))
        val single = SharedTimetable("2026-09-07", listOf(row))
        val courseJson = JSONObject(SharedTimetableCodec.encode(single).removePrefix(SharedTimetableCodec.prefix))
            .getJSONArray("courses").getJSONObject(0)
        fun plain(count: Int) = "WTS1:" + JSONObject().put("v", 1).put("start", single.start)
            .put("courses", JSONArray(List(count) { courseJson })).toString()
        fun compact(count: Int) = wrap(SharedTimetableCompact.encode(single.copy(courses = List(count) { row })))

        val allowedPlain = plain(100)
        assertTrue(allowedPlain.toByteArray(Charsets.UTF_8).size <= SharedTimetableCodec.maximumBytes)
        assertEquals(single, SharedTimetableCodec.decode(allowedPlain))
        assertEquals(single, SharedTimetableCodec.decode(compact(100)))
        assertEquals(single, SharedTimetableCodec.decode(SharedTimetableCodec.qrPayload(allowedPlain)))

        val oversizedPlain = plain(512)
        val oversizedCompact = compact(512)
        assertTrue(oversizedPlain.toByteArray(Charsets.UTF_8).size > SharedTimetableCodec.maximumBytes)
        assertTrue(oversizedCompact.length <= 512)
        assertEquals(512, SharedTimetableCompact.decode(inflate(oversizedCompact)).courses.size)
        assertTrue(runCatching { SharedTimetableCodec.decode(oversizedPlain) }.isFailure)
        assertTrue(runCatching { SharedTimetableCodec.decode(oversizedCompact) }.isFailure)
    }

    private fun uniqueWeeks(index: Int): List<Int> =
        (1..9).filter { index and (1 shl (it - 1)) != 0 } + 53

    private fun fixture(name: String): String =
        requireNotNull(javaClass.getResourceAsStream("/$name")).bufferedReader().use { it.readText().trimEnd() }

    private fun changed(bytes: ByteArray, index: Int, value: Int): ByteArray =
        bytes.copyOf().also { it[index] = value.toByte() }

    private fun inflate(value: String): ByteArray =
        InflaterInputStream(Base64.getUrlDecoder().decode(value.substring(6)).inputStream()).use { it.readBytes() }

    private fun wrap(raw: ByteArray, prefix: String = "WTSZ2:"): String = envelop(compress(raw), prefix)

    private fun envelop(raw: ByteArray, prefix: String = "WTSZ2:"): String =
        prefix + Base64.getUrlEncoder().withoutPadding().encodeToString(raw)

    private fun compress(raw: ByteArray): ByteArray {
        val output = ByteArrayOutputStream()
        val deflater = Deflater(9)
        try {
            DeflaterOutputStream(output, deflater).use { it.write(raw) }
        } finally {
            deflater.end()
        }
        return output.toByteArray()
    }

    private fun fullSemester(start: String): SharedTimetable {
        val names = listOf("数学分析", "数据结构", "计算机网络", "学术英语")
        val teachers = listOf("教师甲", "教师乙", "教师丙", "教师丁", "Teacher E", "教师己")
        val pairs = listOf(0 to 0, 0 to 1, 0 to 2, 1 to 2, 1 to 3, 1 to 4, 2 to 0, 2 to 4, 2 to 5, 3 to 1, 3 to 5)
        val rooms = listOf("教一101", "教二302", "实验楼 A", "Room 4", "", "主楼201")
        val weeks = listOf(listOf(1), listOf(4), (1..16).toList(), (1..4).toList(), (5..10).toList(),
            listOf(2, 3), listOf(1, 3, 5), listOf(2, 4, 6), listOf(1, 5, 9, 13),
            listOf(3, 8, 12, 16), listOf(1, 2, 3, 5))
        return SharedTimetable(start, (0 until 55).map { index ->
            val (name, teacher) = pairs[index * 7 % pairs.size]
            SharedTimetableCourse(names[name], teachers[teacher], rooms[(index * 3 + index / 4) % rooms.size],
                index % 7 + 1, index % 13, index % 13 + 1, weeks[(index + index / 11) % weeks.size])
        })
    }
}
