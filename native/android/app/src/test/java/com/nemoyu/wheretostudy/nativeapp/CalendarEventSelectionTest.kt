package com.nemoyu.wheretostudy.nativeapp

import org.junit.Assert.*
import org.junit.Test

class CalendarEventSelectionTest {
    private val course = Course("private-course-id", "Synthetic course", "Teacher", "Room", "1,2,3",
        listOf(1, 2, 3), emptyList(), 1, 0, 1, "1–2", "08:00–09:35", sourceCourseID = "private-source")
    private val snapshot = ScheduleSnapshot("term", "2026-09-07", "fixture", listOf(course))

    @Test fun concreteOccurrencesAcrossWeeksAndIdenticalTitlesAreIndependentlySelectable() {
        val second = course.copy(id = "second-private-id", startSlot = 2, endSlot = 3, timeRange = "09:50–11:25")
        val selection = CalendarEventSelection()
        selection.synchronize(snapshot.copy(courses = listOf(course, second)), "credential", 0, 0, false)
        val firstDay = requireNotNull(CampusPublicDay.calendar("2026-09-07"))
        val thirdDay = requireNotNull(CampusPublicDay.calendar("2026-09-21"))
        val first = requireNotNull(selection.course(firstDay, course))
        val third = requireNotNull(selection.course(thirdDay, course))
        val otherSlot = requireNotNull(selection.course(firstDay, second))
        selection.toggle(first)
        selection.toggle(third)
        selection.toggle(otherSlot)
        assertEquals(3, selection.count)
        assertTrue(selection.active)
        val payload = SharedTimetableCodec.encode(requireNotNull(selection.courseTimetable()))
        assertFalse(payload.contains("private"))
        assertEquals(setOf(0 to listOf(1), 0 to listOf(3), 2 to listOf(1)),
            SharedTimetableCodec.decode(payload).courses.map { it.firstSlot to it.weeks }.toSet())
        selection.toggle(first)
        assertFalse(selection.contains(first))
        assertTrue(selection.contains(third))
        selection.synchronize(snapshot.copy(courses = listOf(course.copy(weekNumbers = listOf(1, 2)), second)),
            "credential", 0, 0, false)
        assertEquals(1, selection.count)
        assertFalse(selection.contains(third))
        selection.synchronize(snapshot, "different-credential", 0, 0, false)
        assertFalse(selection.active)
        assertEquals(0, selection.count)
    }

    @Test fun mixedEventsPreviewExportsOnlySpecifiedReadableFieldsAndNeverFriendsCourses() {
        val selection = CalendarEventSelection()
        val day = requireNotNull(CampusPublicDay.calendar("2026-09-07"))
        selection.synchronize(snapshot, null, 0, 0, false)
        selection.toggle(requireNotNull(selection.course(day, course)))
        val exam = course.copy(id = "private-exam-id", name = "Synthetic exam", eventKind = "exam",
            eventDate = "2026-09-07", startTime = "10:00", endTime = "11:00", timeRange = "10:00–11:00")
        selection.toggle(requireNotNull(selection.course(day, exam)))
        selection.toggle(selection.assignment(TimelineDeadline("private-assignment-id", "Homework https://example.invalid/private\u0001", "Subject",
            "2026-09-08", 720, "private-course-detail-link", clearlyPending = true)))
        val custom = PublicDeadlineItem("private-custom-id", "Custom event www.example.invalid\n", PublicDeadlineKind.CUSTOM,
            PublicDeadlineSource.CUSTOM, "2026-09-09 17:00", "Private organizer", "https://example.invalid/private")
        selection.toggle(requireNotNull(selection.custom(custom)))
        assertNull(selection.course(day, course.copy(eventKind = sharedTimetableCourseKind)))
        assertNull(selection.courseTimetable())
        val text = selection.text { it }
        listOf("已选日程", "2026-09-07", "Synthetic course", "Synthetic exam",
            "10:00–11:00", "Homework", "2026-09-08", "12:00", "Custom event", "17:00").forEach {
            assertTrue("Expected visible field $it", text.contains(it))
        }
        listOf("private", "https://", "www.", "\u0001", "未提交", "Private organizer", "WTS1:", "Subject", "Teacher", "Room").forEach {
            assertFalse("Private or internal field $it must stay local", text.contains(it))
        }
        selection.synchronize(snapshot, null, 1, 0, false)
        assertFalse(selection.active)
        assertEquals(0, selection.count)
    }
}
