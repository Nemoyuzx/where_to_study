package com.nemoyu.wheretostudy.nativeapp

import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.charset.CodingErrorAction
import java.util.Locale

/** The binary payload inside a WTSZ2 envelope. Course rows stay in their original order. */
internal object SharedTimetableCompact {
    fun encode(timetable: SharedTimetable): ByteArray {
        val rows = timetable.courses
        require(rows.size in 1..SharedTimetableCodec.maximumCourses)
        val pairs = rows.map { it.name to it.teacher }
        val rooms = rows.map { it.room }
        val weeks = rows.map { it.weeks.distinct().sorted() }
        val output = CompactWriter()
        output.byte(timetable.start.substring(0, 4).toInt() - 2000)
        output.byte(timetable.start.substring(5, 7).toInt())
        output.byte(timetable.start.substring(8, 10).toInt())
        output.unsigned(rows.size)

        val pairTable = pairs.distinct()
        val roomTable = rooms.distinct()
        val weekTable = weeks.distinct()
        output.unsigned(pairTable.size)
        pairTable.forEach { (name, teacher) -> output.string(name); output.string(teacher) }
        output.unsigned(roomTable.size)
        roomTable.forEach(output::string)
        output.unsigned(weekTable.size)
        weekTable.forEach(output::weeks)

        output.indexes(pairs, pairTable)
        output.indexes(rooms, roomTable)
        output.indexes(weeks, weekTable)
        output.column(rows.map { it.weekday - 1 }, 7)
        rows.forEach { output.byte((it.firstSlot shl 4) or it.lastSlot) }
        return output.bytes().also { require(it.size <= SharedTimetableCodec.maximumBytes) }
    }

    fun decode(bytes: ByteArray): SharedTimetable {
        require(bytes.size <= SharedTimetableCodec.maximumBytes)
        val input = CompactReader(bytes)
        val year = input.byte().also { require(it in 0..99) }
        val month = input.byte().also { require(it in 1..12) }
        val day = input.byte().also { require(it in 1..31) }
        val start = "%04d-%02d-%02d".format(Locale.ROOT, 2000 + year, month, day)
        val count = input.tableCount(SharedTimetableCodec.maximumCourses)
        val pairs = List(input.tableCount(count)) { input.string(required = true) to input.string() }
        val rooms = List(input.tableCount(count)) { input.string() }
        val weeks = List(input.tableCount(count)) { input.weeks() }
        val pairIds = input.column(count, pairs.size)
        val roomIds = input.column(count, rooms.size)
        val weekIds = input.column(count, weeks.size)
        val weekdays = input.column(count, 7)
        val rows = List(count) { index ->
            val slots = input.byte()
            val first = slots ushr 4
            val last = slots and 0x0f
            require(first <= last && last <= 13)
            val (name, teacher) = pairs[pairIds[index]]
            SharedTimetableCourse(name, teacher, rooms[roomIds[index]], weekdays[index] + 1,
                first, last, weeks[weekIds[index]])
        }
        input.requireEnd()
        // This also enforces first-seen, unique and fully referenced dictionaries and shortest field encodings.
        return SharedTimetable(start, rows).also { require(encode(it).contentEquals(bytes)) }
    }

    private fun width(cardinality: Int): Int = Int.SIZE_BITS - Integer.numberOfLeadingZeros(cardinality - 1)

    private class CompactWriter {
        private val output = ByteArrayOutputStream()

        fun byte(value: Int) {
            require(value in 0..255)
            output.write(value)
        }

        fun unsigned(value: Int) {
            require(value in 0..16_383)
            if (value < 128) byte(value) else {
                byte((value and 0x7f) or 0x80)
                byte(value ushr 7)
            }
        }

        fun string(value: String) {
            val utf8 = value.toByteArray(Charsets.UTF_8)
            val utf16Size = value.length * 2
            if (utf16Size < utf8.size) {
                unsigned(utf16Size * 2 + 1)
                value.forEach { char ->
                    byte(char.code and 0xff)
                    byte(char.code ushr 8)
                }
            } else {
                unsigned(utf8.size * 2)
                output.write(utf8)
            }
        }

        fun weeks(values: List<Int>) {
            require(values.isNotEmpty() && values.size <= 53 && values.all { it in 1..53 })
            when {
                values.size == 1 -> byte(values.single())
                values.last() - values.first() + 1 == values.size -> {
                    byte(64 + values.first()); byte(values.last())
                }
                else -> {
                    byte(128 + values.size)
                    values.forEach(::byte)
                }
            }
        }

        fun <T> indexes(values: List<T>, dictionary: List<T>) {
            val indexes = dictionary.withIndex().associate { it.value to it.index }
            column(values.map { indexes.getValue(it) }, dictionary.size)
        }

        fun column(values: List<Int>, cardinality: Int) {
            val width = width(cardinality)
            var buffer = 0
            var bits = 0
            values.forEach { value ->
                require(value in 0 until cardinality)
                buffer = buffer or (value shl bits)
                bits += width
                while (bits >= 8) {
                    byte(buffer and 0xff)
                    buffer = buffer ushr 8
                    bits -= 8
                }
            }
            if (bits > 0) byte(buffer)
        }

        fun bytes(): ByteArray = output.toByteArray()
    }

    private class CompactReader(private val data: ByteArray) {
        private var position = 0

        fun byte(): Int {
            require(position < data.size)
            return data[position++].toInt() and 0xff
        }

        fun unsigned(maximum: Int): Int {
            val first = byte()
            val value = if (first < 128) first else {
                val second = byte().also { require(it in 1..127) }
                (first and 0x7f) or (second shl 7)
            }
            return value.also { require(it <= maximum) }
        }

        fun tableCount(maximum: Int): Int = unsigned(maximum).also { require(it > 0) }

        fun string(required: Boolean = false): String {
            val tag = unsigned(768)
            val size = tag ushr 1
            val utf16 = tag and 1 != 0
            require(size <= data.size - position)
            val value = if (utf16) {
                require(size <= 256 && size % 2 == 0)
                // Explicit UTF-16LE code units preserve a legitimate leading U+FEFF.
                String(CharArray(size / 2) { index ->
                    val offset = position + index * 2
                    ((data[offset].toInt() and 0xff) or ((data[offset + 1].toInt() and 0xff) shl 8)).toChar()
                })
            } else {
                require(size <= 384)
                Charsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT)
                    .onUnmappableCharacter(CodingErrorAction.REPORT)
                    .decode(ByteBuffer.wrap(data, position, size)).toString()
            }
            position += size
            require(SharedTimetableCodec.isValidText(value, required))
            return value
        }

        fun weeks(): List<Int> {
            val tag = byte()
            return when (tag) {
                in 1..53 -> listOf(tag)
                in 65..117 -> {
                    val first = tag - 64
                    val last = byte()
                    require(last in (first + 1)..53)
                    (first..last).toList()
                }
                in 130..181 -> List(tag - 128) { byte().also { require(it in 1..53) } }
                    .also { values -> require(values.zipWithNext().all { (first, next) -> first < next }) }
                else -> throw IllegalArgumentException("Invalid week encoding")
            }
        }

        fun column(count: Int, cardinality: Int): IntArray {
            val width = width(cardinality)
            val mask = (1 shl width) - 1
            var buffer = 0
            var bits = 0
            return IntArray(count) {
                while (bits < width) {
                    buffer = buffer or (byte() shl bits)
                    bits += 8
                }
                val value = buffer and mask
                require(value < cardinality)
                buffer = buffer ushr width
                bits -= width
                value
            }.also { require(buffer == 0) }
        }

        fun requireEnd() { require(position == data.size) }
    }
}
