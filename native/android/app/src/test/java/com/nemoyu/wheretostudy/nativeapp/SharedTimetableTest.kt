package com.nemoyu.wheretostudy.nativeapp

import java.util.Calendar
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class SharedTimetableTest {
    private val sample = """WTS1:{"v":1,"start":"2026-09-07","courses":[{"n":"数学","t":"张老师","r":"教1","d":1,"s":0,"e":1,"w":[1,3]}]}"""

    @Test fun protocolAcceptsPlainCrossPlatformTextAndCanonicalizesWeeks() {
        val packet = SharedTimetableCodec.decode(sample.replace("[1,3]", "[3,1,3]"))
        assertEquals("2026-09-07", packet.start)
        assertEquals(listOf(1, 3), packet.courses.single().weeks)
        assertEquals("数学", packet.courses.single().name)
        val encoded = SharedTimetableCodec.encode(packet)
        assertTrue(encoded.startsWith("WTS1:{"))
        assertFalse(encoded.contains('\n'))
        assertEquals(SharedTimetableCodec.decode(sample), SharedTimetableCodec.decode(encoded))
        assertEquals(encoded, SharedTimetableCodec.encode(SharedTimetableCodec.decode(encoded)))
    }

    @Test fun parserRejectsInvalidDatesUnknownFieldsCoercionsAndProtocolLimits() {
        val invalid = listOf(
            sample.replace("2026-09-07", "2026-09-08"), sample.replace("2026-09-07", "2100-09-06"),
            sample.replace("2026-09-07", "2026-02-30"), sample.replace("\"v\":1", "\"v\":2"),
            sample.replace("\"v\":1", "\"v\":1,\"v\":1"), sample.replace("\"v\":1", "v:1"),
            sample.replace("\"v\":1", "'v':1"), sample.replace("\"d\":1", "\"d\":\"1\""),
            sample.replace("\"d\":1", "\"d\":1.0"), sample.replace("\"d\":1", "\"d\":8"),
            sample.replace("\"s\":0", "\"s\":2"), sample.replace("\"e\":1", "\"e\":14"),
            sample.replace("[1,3]", "[0,3]"), sample.replace("[1,3]", "[1,54]"),
            sample.replace("[1,3]", "[1,null]"), sample.replace("[1,3]", "[]"),
            sample.replace("[1,3]", List(54) { 1 }.joinToString(prefix = "[", postfix = "]")),
            sample.replace("\"数学\"", "\"   \""), sample.replace("\"数学\"", "\"\\n\""),
            sample.replace("\"数学\"", "\"数学\\u2028研讨\""), sample.replace("\"数学\"", "\"数学\\u2029研讨\""),
            sample.replace("\"数学\"", "\"\\uD800\""), sample.replace("张老师", "a".repeat(129)),
            sample.replace("\"r\":\"教1\"", "\"r\":null"), sample.replace("\"r\":\"教1\",", ""),
            sample.dropLast(1),
            sample.replace("\"n\":\"数学\"", "\"id\":\"private\",\"n\":\"数学\""),
            sample.replace("\"v\"", "\n\"v\""), sample + "true", sample + " ".repeat(SharedTimetableCodec.maximumBytes),
        )
        invalid.forEach { payload ->
            assertTrue("Reject invalid payload prefix ${payload.take(75)}", runCatching { SharedTimetableCodec.decode(payload) }.isFailure)
        }
        val root = JSONObject(sample.removePrefix(SharedTimetableCodec.prefix))
        val row = root.getJSONArray("courses").getJSONObject(0)
        root.put("courses", JSONArray(List(513) { row }))
        assertTrue(runCatching { SharedTimetableCodec.decode(SharedTimetableCodec.prefix + root) }.isFailure)
    }

    @Test fun onlyPublicOrdinaryFieldsLeaveThePersonalSnapshot() {
        val sampleCourse = Course("private-id", "数学", "张老师", "教1", "1,3", listOf(1, 3), emptyList(),
            1, 0, 1, "1–2", "08:00–09:35", sourceCourseID = "private-source")
        val other = sampleCourse.copy(id = "second", name = "英语")
        val exam = sampleCourse.copy(id = "exam", name = "数学期末", eventKind = "exam", eventDate = "2026-09-07")
        val personal = ScheduleSnapshot("private-semester-id", "2026-09-07", "private-timestamp", listOf(sampleCourse, exam, other))
        val all = SharedTimetableCodec.fromPersonalSchedule(personal)
        assertEquals(setOf("数学", "英语"), all.courses.map { it.name }.toSet())
        val subset = SharedTimetableCodec.encode(SharedTimetableCodec.fromPersonalSchedule(personal, setOf("数学")))
        assertFalse(subset.contains("private"))
        assertEquals(SharedTimetableCodec.decode(sample), SharedTimetableCodec.decode(subset))
    }

    @Test fun overlaysUseTheirOwnAbsoluteStartAndDisappearWhenHidden() {
        val first = StoredSharedTimetable("a", "同学甲", SharedTimetableCodec.decode(sample), visible = true)
        val second = StoredSharedTimetable("b", "同学乙",
            SharedTimetableCodec.decode(sample.replace("2026-09-07", "2027-03-01")), visible = true)
        val projection = SharedTimetableProjection(listOf(first, second, second.copy(id = "hidden", visible = false)))
        fun on(date: String) = projection.coursesOn(requireNotNull(CampusPublicDay.calendar(date)))
        assertTrue(on("2026-08-31").isEmpty())
        assertTrue(on("2026-09-14").isEmpty())
        assertEquals("[同学甲] 数学", on("2026-09-21").single().name)
        val nextTerm = on("2027-03-01").single()
        assertEquals("[同学乙] 数学", nextTerm.name)
        assertEquals("2027-03-01", nextTerm.eventDate)
        assertEquals(sharedTimetableCourseKind, nextTerm.eventKind)
        assertEquals(480 to 575, AcademicScheduleLogic.interval(nextTerm))
        assertTrue(ScheduleLogic.courses(null, requireNotNull(CampusPublicDay.calendar("2027-03-01"))).isEmpty())
    }

    @Test fun annualOverlayCountsDoNotMaterializeCalendarRowsForEveryDay() {
        val rows = (0 until 128).map { index ->
            SharedTimetableCourse("Synthetic course $index", "Teacher", "Room",
                index % 7 + 1, index % 14, index % 14, (1..53).toList())
        }
        val records = (0 until 4).map { index ->
            StoredSharedTimetable("fixture-$index", "Partner $index", SharedTimetable("2026-01-05", rows), visible = true)
        }
        val start = requireNotNull(CampusPublicDay.calendar("2026-01-01"))
        val dates = List(365) { offset -> (start.clone() as Calendar).apply { add(Calendar.DATE, offset) } }
        val cache = SharedTimetableProjection::class.java.getDeclaredField("byDate").apply { isAccessible = true }
        val legacy = SharedTimetableProjection(records)
        val legacyStarted = System.nanoTime()
        val expected = dates.map { legacy.coursesOn(it).size }
        val legacyElapsed = System.nanoTime() - legacyStarted
        val materializedRows = (cache.get(legacy) as Map<*, *>).values.sumOf { (it as List<*>).size }
        assertTrue(materializedRows > 25_000)

        val counts = SharedTimetableProjection(records)
        val countStarted = System.nanoTime()
        assertEquals(expected, dates.map(counts::courseCountOn))
        val countElapsed = System.nanoTime() - countStarted
        assertTrue("Year markers must avoid building and holding each dated course", (cache.get(counts) as Map<*, *>).isEmpty())
        val day = dates[12]
        assertEquals(counts.coursesOn(day).size, counts.courseCountOn(day))
        println("Annual shared timetable: $materializedRows projected rows, legacy ${legacyElapsed / 1_000_000} ms, counts ${countElapsed / 1_000_000} ms")
    }

    @Test fun qrRoundTripUsesTheSameUtf8Payload() {
        val pixels = SharedTimetableQr.pixels(sample)
        assertEquals(sample, SharedTimetableQr.decodePixels(768, 768, pixels))
        assertTrue(runCatching { SharedTimetableQr.pixels("a".repeat(3_500)) }.isFailure)
    }
}
