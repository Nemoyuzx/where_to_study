package com.nemoyu.wheretostudy.nativeapp

import java.util.Calendar
import java.util.TimeZone
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class TodayCourseWidgetLogicTest {
    @Test
    fun consecutiveCourseUsesHalfOpenSchoolPeriodsAndSchedulesEveryBoundary() {
        val double = course("double", "连堂", 0, "08:00-09:35").copy(endSlot = 1)
        val fixture = schedule().copy(courses = listOf(double))
        val examples = listOf(
            Triple(millis(2026, 3, 2, 7, 59), "下一节 · 08:00", millis(2026, 3, 2, 8, 0)),
            Triple(millis(2026, 3, 2, 8, 44), "进行中 · 08:45 下课", millis(2026, 3, 2, 8, 45)),
            Triple(millis(2026, 3, 2, 8, 45), "课间 · 08:50 继续", millis(2026, 3, 2, 8, 50)),
            Triple(millis(2026, 3, 2, 8, 49), "课间 · 08:50 继续", millis(2026, 3, 2, 8, 50)),
            Triple(millis(2026, 3, 2, 8, 50), "进行中 · 09:35 下课", millis(2026, 3, 2, 9, 35)),
            Triple(millis(2026, 3, 2, 9, 34), "进行中 · 09:35 下课", millis(2026, 3, 2, 9, 35)),
            Triple(millis(2026, 3, 2, 9, 35), "今日课程已结束", millis(2026, 3, 3, 0, 0)),
        )
        examples.forEach { (now, status, next) ->
            val content = TodayCourseWidgetLogic.content(fixture, now + 15_000)
            assertEquals(status, content.statusText)
            assertEquals(next, content.nextRefreshAt)
            assertEquals("08:00-09:35", content.courses.single().timeRange)
        }
        assertEquals(listOf("08:45", "09:35"), TodayCourseWidgetLogic.periodEndTimes(double))
        val demo = TodayCourseWidgetLogic.previewContent()
        assertEquals("课间 · 08:50 继续", demo.statusText)
    }

    @Test
    fun lunchGapIsABreakAndAnActualOverlappingClassWins() {
        val lunch = course("lunch", "跨午休", 4, "11:30-13:45").copy(endSlot = 5)
        val other = course("other", "午间课程", 5, "12:30-12:55")
        val fixture = schedule().copy(courses = listOf(lunch, other))
        assertEquals("课间 · 13:00 继续", TodayCourseWidgetLogic.content(fixture, millis(2026, 3, 2, 12, 15)).statusText)
        val conflict = TodayCourseWidgetLogic.content(fixture, millis(2026, 3, 2, 12, 40))
        assertEquals("进行中 · 12:55 下课", conflict.statusText)
        assertEquals(other.id, conflict.highlightedCourseID)
        assertEquals(listOf(other.id), TodayCourseWidgetLogic.displayRows(conflict, 1).map { it.course.id })
        assertEquals("进行中 · 13:45 下课", TodayCourseWidgetLogic.content(fixture, millis(2026, 3, 2, 13, 0)).statusText)
    }

    @Test
    fun compactWidgetKeepsAnActiveBreakOrUpcomingCourseVisibleAfterEarlierCoursesFinish() {
        val early = course("first", "首节", 0, "08:00-08:45")
        val late = course("late", "后续连堂", 2, "09:50-11:25").copy(endSlot = 3)
        val tomorrow = late.copy(weekday = 2)
        val fixture = schedule().copy(courses = listOf(early, late, tomorrow))
        listOf(9 to 36, 10 to 0, 10 to 36).forEach { (hour, minute) ->
            val content = TodayCourseWidgetLogic.content(fixture, millis(2026, 3, 2, hour, minute))
            val row = TodayCourseWidgetLogic.displayRows(content, 1).single()
            assertEquals(late.id, row.course.id)
            assertEquals(2, content.courses.size)
            assertTrue(!row.isTomorrow)
        }
        val breakState = TodayCourseWidgetLogic.content(fixture, millis(2026, 3, 2, 10, 36))
        val rows = TodayCourseWidgetLogic.displayRows(breakState, 3)
        assertEquals(WidgetCoursePhase.BREAK, TodayCourseWidgetLogic.phase(rows[1], breakState))
        assertEquals(null, TodayCourseWidgetLogic.phase(rows[2], breakState))
    }

    @Test
    fun examSingleUnknownAndConflictingMetadataDoNotInventABreak() {
        val exam = course("exam", "考试", 0, "08:10–09:10").copy(endSlot = 1, eventKind = "exam",
            eventDate = "2026-03-02", startTime = "08:10", endTime = "09:10")
        val custom = course("custom", "时段不一致", 0, "08:10-09:10").copy(endSlot = 1)
        val single = course("single", "单节", 0, "08:00-08:45")
        val unknown = course("unknown", "时间未知", 0, "待定").copy(endSlot = 1)
        listOf(exam, custom).forEach { assertTrue(TodayCourseWidgetLogic.periodEndTimes(it).isEmpty()) }
        val customContent = TodayCourseWidgetLogic.content(schedule().copy(courses = listOf(custom)), millis(2026, 3, 2, 8, 47))
        assertEquals("进行中 · 09:10 下课", customContent.statusText)
        val singleContent = TodayCourseWidgetLogic.content(schedule().copy(courses = listOf(single)), millis(2026, 3, 2, 8, 45))
        assertEquals("今日课程已结束", singleContent.statusText)
        val unknownContent = TodayCourseWidgetLogic.content(schedule().copy(courses = listOf(unknown)), millis(2026, 3, 2, 8, 45))
        assertEquals("", unknownContent.statusText)
        assertEquals(null, unknownContent.highlightedCourseID)
        assertEquals(millis(2026, 3, 3, 0, 0), unknownContent.nextRefreshAt)
    }

    @Test
    fun spareRowsUseTomorrowWithoutDisplacingTodayOrExceedingPreference() {
        val tomorrow = course("tomorrow", "明日课程", 0, "08:00-09:35").copy(weekday = 2)
        val content = TodayCourseWidgetLogic.content(schedule().copy(courses = schedule().courses + tomorrow), mondayMorning)
        assertEquals(listOf("early", "later", "tomorrow"), TodayCourseWidgetLogic.displayRows(content, 6, 4).map { it.course.id })
        assertEquals(listOf("early", "later"), TodayCourseWidgetLogic.displayRows(content, 6, 2).map { it.course.id })
        assertEquals(listOf("early"), TodayCourseWidgetLogic.displayRows(content, 1, 6).map { it.course.id })
        assertTrue(TodayCourseWidgetLogic.displayRows(content, 3).last().isTomorrow)
    }

    @Test
    fun emptyTodayCanUseAllCapacityForTomorrowWithoutCallingItNext() {
        val course = course("only-tomorrow", "示例课程", 0, "08:00-09:35").copy(weekday = 2)
        val content = TodayCourseWidgetLogic.content(schedule().copy(courses = listOf(course)), mondayMorning)
        val rows = TodayCourseWidgetLogic.displayRows(content, 1)
        assertTrue(content.courses.isEmpty())
        assertEquals(null, content.highlightedCourseID)
        assertEquals("今天可以自由安排", content.statusText)
        assertTrue(rows.single().isTomorrow)
        assertEquals(null, TodayCourseWidgetLogic.phase(rows.single(), content))
    }

    @Test
    fun finishedTodayStaysFirstAndDuplicateCourseIDsDoNotHighlightTomorrow() {
        val base = course("same", "重复课程", 0, "08:00-09:35")
        val fixture = schedule().copy(courses = listOf(base, base.copy(weekday = 2)))
        val active = TodayCourseWidgetLogic.content(fixture, mondayMorning)
        assertEquals(null, TodayCourseWidgetLogic.phase(TodayCourseWidgetLogic.displayRows(active, 2).last(), active))
        val finished = TodayCourseWidgetLogic.content(fixture, millis(2026, 3, 2, 20, 0))
        assertEquals("今日课程已结束", finished.statusText)
        assertEquals(listOf(false, true), TodayCourseWidgetLogic.displayRows(finished, 2).map { it.isTomorrow })
    }

    @Test
    fun tomorrowUsesNewTeachingWeekAcrossSundayAndMonthBoundary() {
        val fixture = schedule().copy(courses = listOf(
            course("week14", "新一周课程", 0, "08:00-09:35").copy(weekNumbers = listOf(14)),
            course("week13", "旧一周课程", 2, "09:50-10:35").copy(weekNumbers = listOf(13)),
        ))
        val content = TodayCourseWidgetLogic.content(fixture, millis(2026, 5, 31, 12, 0))
        assertEquals(listOf("week14"), content.tomorrowCourses.map { it.id })
        assertEquals(millis(2026, 6, 1, 0, 0), TodayCourseWidgetLogic.nextMidnightAt(millis(2026, 5, 31, 12, 0)))
    }

    @Test
    fun midnightPromotesTomorrowAcrossYearWithoutSystemTimezoneDependence() {
        val original = TimeZone.getDefault()
        try {
            TimeZone.setDefault(TimeZone.getTimeZone("America/Los_Angeles"))
            val fixture = schedule().copy(termStartDate = "2026-12-28", courses = listOf(
                course("new-year", "新年课程", 0, "08:00-09:35").copy(weekday = 5),
            ))
            val before = millis(2026, 12, 31, 23, 59)
            val midnight = TodayCourseWidgetLogic.nextMidnightAt(before)
            assertEquals(millis(2027, 1, 1, 0, 0), midnight)
            assertEquals("new-year", TodayCourseWidgetLogic.content(fixture, before).tomorrowCourses.single().id)
            val after = TodayCourseWidgetLogic.content(fixture, midnight)
            assertEquals("new-year", after.courses.single().id)
            assertTrue(after.tomorrowCourses.isEmpty())
        } finally { TimeZone.setDefault(original) }
    }

    @Test
    fun previewHasTomorrowOnSundayAndNoTomorrowLeavesOnlyToday() {
        val preview = TodayCourseWidgetLogic.previewContent(millis(2026, 3, 8, 12, 0))
        assertEquals(listOf("高等数学", "数据挖掘"), preview.courses.map { it.name })
        assertEquals(3, preview.tomorrowCourses.size)
        assertEquals(5, TodayCourseWidgetLogic.displayRows(preview, 6).size)
        assertEquals("3月8日 · 周日 · 公历第10周 · 第8教学周", preview.dateContext)
        assertEquals(listOf(false, false, true, true),
            TodayCourseWidgetLogic.displayRows(preview, 6, 4).map { it.isTomorrow })
        val todayOnly = TodayCourseWidgetLogic.content(schedule(), mondayMorning)
        assertEquals(2, TodayCourseWidgetLogic.displayRows(todayOnly, 6).size)
        assertTrue(TodayCourseWidgetLogic.displayRows(TodayCourseWidgetLogic.content(null, mondayMorning), 6).isEmpty())
    }

    @Test
    fun missingScheduleUsesNoCourseState() {
        val content = TodayCourseWidgetLogic.content(null, mondayMorning)

        assertTrue(content.courses.isEmpty())
        assertEquals("尚未获取个人课表", content.emptyMessage)
        assertEquals("", content.statusText)
    }

    @Test
    fun dayWithoutCoursesUsesNoCourseState() {
        val content = TodayCourseWidgetLogic.content(schedule(), tuesdayMorning)

        assertTrue(content.courses.isEmpty())
        assertEquals("今日无课", content.emptyMessage)
        assertEquals("今天可以自由安排", content.statusText)
    }

    @Test
    fun currentCoursesAreOrderedAndDetailsIncludeRoom() {
        val content = TodayCourseWidgetLogic.content(schedule(), mondayMorning)

        assertEquals(listOf("early", "later"), content.courses.map(Course::id))
        assertEquals("3月2日 · 周一 · 公历第10周 · 第1教学周", content.dateContext)
        assertEquals("下一节 · 09:50", content.statusText)
        assertEquals(WidgetCoursePhase.UPCOMING, TodayCourseWidgetLogic.phase(WidgetDisplayRow(content.courses.first()), content))
        assertEquals(
            listOf("09:50-10:35", "第 3 节", "地点：教二楼-335", "教师：测试教师"),
            TodayCourseWidgetLogic.detailFields(content.courses.first(), true, true),
        )
        assertEquals(
            listOf("09:50-10:35", "第 3 节"),
            TodayCourseWidgetLogic.detailFields(
                content.courses.first(),
                showsLocation = false,
                showsTeacher = false,
            ),
        )
    }

    @Test
    fun emptyAndConstrainedLayoutsCannotLeakTomorrowOrASeventhRow() {
        val sample = TodayCourseWidgetLogic.previewContent(mondayMorning)
        val tomorrowOnly = sample.copy(courses = emptyList())
        assertTrue(TodayCourseWidgetLogic.displayRows(tomorrowOnly, 0).isEmpty())
        assertTrue(TodayCourseWidgetLogic.displayRows(sample.copy(hasSchedule = false), 5).isEmpty())
        val full = sample.copy(tomorrowCourses = sample.tomorrowCourses + sample.tomorrowCourses)
        for (limit in 1..6) for (space in 0..7) {
            val rows = TodayCourseWidgetLogic.displayRows(full, space, limit)
            assertEquals(minOf(space, limit), rows.size)
            assertEquals(minOf(space, limit, 2), rows.takeWhile { !it.isTomorrow }.size)
            assertTrue(rows.drop(2).all { it.isTomorrow && TodayCourseWidgetLogic.phase(it, full) == null })
        }
    }

    private fun schedule() = ScheduleSnapshot(
        termID = "fixture-term",
        termStartDate = "2026-03-02",
        fetchedAt = "2026-03-01T12:00:00+08:00",
        courses = listOf(
            course("later", "神经网络", startSlot = 8, timeRange = "15:40-16:25"),
            course("early", "数据挖掘", startSlot = 2, timeRange = "09:50-10:35"),
        ),
    )

    private fun course(id: String, name: String, startSlot: Int, timeRange: String) = Course(
        id = id,
        name = name,
        teacher = "测试教师",
        room = "教二楼-335",
        weekText = "1周",
        weekNumbers = listOf(1),
        examWeekNumbers = emptyList(),
        weekday = 1,
        startSlot = startSlot,
        endSlot = startSlot,
        sectionText = "第 ${startSlot + 1} 节",
        timeRange = timeRange,
    )

    private val mondayMorning = millis(2026, 3, 2, 8, 0)
    private val tuesdayMorning = millis(2026, 3, 3, 8, 0)

    private fun millis(year: Int, month: Int, day: Int, hour: Int, minute: Int): Long =
        Calendar.getInstance(TimeZone.getTimeZone("Asia/Shanghai")).run {
            clear()
            set(year, month - 1, day, hour, minute, 0)
            timeInMillis
        }
}
