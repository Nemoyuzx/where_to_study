package com.nemoyu.wheretostudy.nativeapp

import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.charset.CodingErrorAction
import java.util.Calendar
import java.util.zip.Deflater
import java.util.zip.DeflaterOutputStream
import java.util.zip.Inflater
import kotlin.io.encoding.Base64
import kotlin.io.encoding.ExperimentalEncodingApi
import org.json.JSONArray
import org.json.JSONObject

internal data class SharedTimetableCourse(
    val name: String,
    val teacher: String,
    val room: String,
    val weekday: Int,
    val firstSlot: Int,
    val lastSlot: Int,
    val weeks: List<Int>,
)

internal data class SharedTimetable(val start: String, val courses: List<SharedTimetableCourse>)

internal fun Course.isShareableTimetableCourse(): Boolean =
    eventKind.isNullOrEmpty() && eventDate.isNullOrEmpty() && weekNumbers.isNotEmpty()

@OptIn(ExperimentalEncodingApi::class)
internal object SharedTimetableCodec {
    const val prefix = "WTS1:"
    const val compressedPrefix = "WTSZ1:"
    const val compactPrefix = "WTSZ2:"
    const val maximumBytes = 128 * 1024
    private const val maximumQrBytes = 2_950
    private const val plainQrThreshold = 512
    const val maximumCourses = 512

    fun decode(value: String): SharedTimetable {
        require(value.length <= maximumBytes && value.toByteArray(Charsets.UTF_8).size <= maximumBytes)
        val trimmed = value.trim()
        return when {
            trimmed.startsWith(compactPrefix) -> {
                val timetable = SharedTimetableCompact.decode(decompress(trimmed, compactPrefix))
                encodePlainRows(timetable) // Bound the complete WTS1 document before removing duplicate rows.
                normalize(timetable)
            }
            trimmed.startsWith(compressedPrefix) -> {
                val plain = Charsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT)
                    .onUnmappableCharacter(CodingErrorAction.REPORT)
                    .decode(ByteBuffer.wrap(decompress(trimmed, compressedPrefix))).toString()
                require(plain.startsWith(prefix) && plain == plain.trim())
                normalize(parsePlain(plain))
            }
            else -> normalize(parsePlain(trimmed))
        }
    }

    fun qrPayload(value: String): String {
        require(value == value.trim())
        val timetable = parsePlain(value)
        normalize(timetable)
        val bytes = value.toByteArray(Charsets.UTF_8)
        var payload = value
        if (bytes.size > plainQrThreshold) {
            val compressed = compress(bytes, compressedPrefix)
            if (compressed.length < bytes.size) payload = compressed
            val compact = try {
                encodePlainRows(timetable)
                compress(SharedTimetableCompact.encode(timetable), compactPrefix)
            } catch (_: IllegalArgumentException) {
                null
            }
            if (compact != null && compact.length < payload.toByteArray(Charsets.UTF_8).size) payload = compact
        }
        require(payload.toByteArray(Charsets.UTF_8).size <= maximumQrBytes)
        return payload
    }

    private fun compress(value: ByteArray, prefix: String): String {
        val deflater = Deflater(Deflater.BEST_COMPRESSION)
        val compressed = ByteArrayOutputStream()
        try {
            DeflaterOutputStream(compressed, deflater).use { it.write(value) }
        } finally {
            deflater.end()
        }
        return prefix + base64Url(compressed.toByteArray())
    }

    private fun decompress(value: String, prefix: String): ByteArray {
        require(value.length <= maximumQrBytes)
        val encoded = value.removePrefix(prefix)
        require(encoded.isNotEmpty() && encoded.all { it in 'A'..'Z' || it in 'a'..'z' || it in '0'..'9' || it == '-' || it == '_' })
        require(encoded.length % 4 != 1)
        val compressed = Base64.UrlSafe.decode(encoded.padEnd((encoded.length + 3) / 4 * 4, '='))
        require(base64Url(compressed) == encoded)
        val inflated = ByteArrayOutputStream()
        val inflater = Inflater()
        try {
            inflater.setInput(compressed)
            val buffer = ByteArray(4_096)
            while (!inflater.finished()) {
                val count = inflater.inflate(buffer)
                require(count > 0 || inflater.finished())
                require(inflated.size() + count <= maximumBytes)
                inflated.write(buffer, 0, count)
            }
            require(inflater.remaining == 0)
        } finally {
            inflater.end()
        }
        return inflated.toByteArray()
    }

    private fun base64Url(value: ByteArray): String = Base64.UrlSafe.encode(value).trimEnd('=')

    private fun parsePlain(value: String): SharedTimetable {
        require(value.startsWith(prefix) && value.length <= maximumBytes &&
            '\n' !in value && '\r' !in value && value.toByteArray(Charsets.UTF_8).size <= maximumBytes)
        val reader = SharedTimetableJson(value, prefix.length)
        var version: Int? = null
        var start: String? = null
        var courses: List<SharedTimetableCourse>? = null
        reader.readObject { key ->
            when (key) {
                "v" -> version = reader.readInt()
                "start" -> start = reader.readString()
                "courses" -> courses = buildList { reader.readArray(maximumCourses) { add(readCourse(reader)) } }
                else -> throw IllegalArgumentException("Unknown timetable field")
            }
        }
        reader.requireEnd()
        require(version == 1)
        return SharedTimetable(requireNotNull(start), requireNotNull(courses))
    }

    fun encode(timetable: SharedTimetable): String = encodePlainRows(normalize(timetable))

    private fun encodePlainRows(timetable: SharedTimetable): String {
        val courses = JSONArray(timetable.courses.map { course ->
            JSONObject().put("n", course.name).put("t", course.teacher).put("r", course.room)
                .put("d", course.weekday).put("s", course.firstSlot).put("e", course.lastSlot)
                .put("w", JSONArray(course.weeks))
        })
        val value = prefix + JSONObject().put("v", 1).put("start", timetable.start).put("courses", courses).toString()
        require(value.toByteArray(Charsets.UTF_8).size <= maximumBytes)
        return value
    }

    fun fromPersonalSchedule(schedule: ScheduleSnapshot, selectedNames: Set<String>? = null): SharedTimetable =
        normalize(SharedTimetable(schedule.termStartDate, schedule.courses.asSequence()
            .filter(Course::isShareableTimetableCourse)
            .filter { selectedNames == null || it.name in selectedNames }
            .map {
                SharedTimetableCourse(it.name, it.teacher, it.room, it.weekday, it.startSlot, it.endSlot, it.weekNumbers)
            }.toList()))

    fun isValidText(value: String, required: Boolean): Boolean {
        if (value.length > 128 || (required && value.isBlank()) ||
            value.any { it.isISOControl() || it == '\u2028' || it == '\u2029' }) return false
        var index = 0
        while (index < value.length) {
            val char = value[index++]
            if (char.isHighSurrogate()) {
                if (index == value.length || !value[index++].isLowSurrogate()) return false
            } else if (char.isLowSurrogate()) return false
        }
        return true
    }

    private fun normalize(value: SharedTimetable): SharedTimetable {
        require((value.start.take(4).toIntOrNull() ?: 0) in 2000..2099)
        require(CampusPublicDay.calendar(value.start)?.get(Calendar.DAY_OF_WEEK) == Calendar.MONDAY)
        require(value.courses.size in 1..maximumCourses)
        val courses = value.courses.map { course ->
            require(isValidText(course.name, required = true) && isValidText(course.teacher, required = false) &&
                isValidText(course.room, required = false))
            require(course.weekday in 1..7 && course.firstSlot in AppMetadata.slots.indices &&
                course.lastSlot in course.firstSlot..AppMetadata.slots.lastIndex)
            require(course.weeks.isNotEmpty() && course.weeks.all { it in 1..53 })
            course.copy(weeks = course.weeks.distinct().sorted())
        }.distinct().sortedWith(compareBy(SharedTimetableCourse::weekday, SharedTimetableCourse::firstSlot,
            SharedTimetableCourse::lastSlot, SharedTimetableCourse::name, SharedTimetableCourse::teacher,
            SharedTimetableCourse::room, { it.weeks.joinToString(",") }))
        return value.copy(courses = courses)
    }

    private fun readCourse(reader: SharedTimetableJson): SharedTimetableCourse {
        var name: String? = null
        var teacher: String? = null
        var room: String? = null
        var weekday: Int? = null
        var first: Int? = null
        var last: Int? = null
        var weeks: Set<Int>? = null
        reader.readObject { key ->
            when (key) {
                "n" -> name = reader.readString()
                "t" -> teacher = reader.readString()
                "r" -> room = reader.readString()
                "d" -> weekday = reader.readInt()
                "s" -> first = reader.readInt()
                "e" -> last = reader.readInt()
                "w" -> weeks = buildSet {
                    reader.readArray(53) {
                        val week = reader.readInt()
                        require(week in 1..53)
                        add(week)
                    }
                }
                else -> throw IllegalArgumentException("Unknown course field")
            }
        }
        return SharedTimetableCourse(requireNotNull(name), requireNotNull(teacher), requireNotNull(room),
            requireNotNull(weekday), requireNotNull(first), requireNotNull(last), requireNotNull(weeks).toList())
    }
}

/** Reads the protocol's objects, arrays, strings and integers without Android JSON's lenient coercions. */
private class SharedTimetableJson(private val value: String, private var index: Int) {
    fun readObject(field: (String) -> Unit) {
        require(take('{'))
        if (take('}')) return
        val keys = mutableSetOf<String>()
        do {
            val key = readString()
            require(keys.add(key) && take(':'))
            field(key)
            if (take('}')) return
        } while (take(','))
        throw IllegalArgumentException("Expected object terminator")
    }

    fun readArray(maximum: Int, element: () -> Unit) {
        require(take('['))
        if (take(']')) return
        var count = 0
        do {
            require(++count <= maximum)
            element()
            if (take(']')) return
        } while (take(','))
        throw IllegalArgumentException("Expected array terminator")
    }

    fun readInt(): Int {
        skipSpaces()
        val start = index
        require((value.getOrNull(index) ?: ' ') in '0'..'9')
        if (value[index++] != '0') while ((value.getOrNull(index) ?: ' ') in '0'..'9') index++
        return requireNotNull(value.substring(start, index).toIntOrNull())
    }

    fun readString(): String {
        require(take('"'))
        val text = StringBuilder()
        while (index < value.length) {
            val char = value[index++]
            if (char == '"') return text.toString()
            require(char >= ' ')
            text.append(if (char == '\\') escape() else char)
        }
        throw IllegalArgumentException("Unterminated string")
    }

    private fun escape(): Char = when (val escaped = value.getOrNull(index++)) {
        '"', '\\', '/' -> escaped
        'b' -> '\b'
        'f' -> '\u000c'
        'n' -> '\n'
        'r' -> '\r'
        't' -> '\t'
        'u' -> {
            require(index + 4 <= value.length)
            val digits = value.substring(index, index + 4)
            require(digits.all { it in '0'..'9' || it in 'a'..'f' || it in 'A'..'F' })
            index += 4
            digits.toInt(16).toChar()
        }
        else -> throw IllegalArgumentException("Invalid escape")
    }

    fun requireEnd() {
        skipSpaces()
        require(index == value.length)
    }

    private fun take(char: Char): Boolean {
        skipSpaces()
        if (value.getOrNull(index) != char) return false
        index++
        return true
    }

    private fun skipSpaces() {
        while (value.getOrNull(index) == ' ' || value.getOrNull(index) == '\t') index++
    }
}
