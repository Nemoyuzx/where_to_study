package com.nemoyu.wheretostudy.nativeapp

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class PersonalActivityTest {
    @Test fun validatesCalendarDaysAndChineseLocalClock() {
        assertTrue(PersonalActivityLogic.validDate("2000-02-29"))
        assertTrue(PersonalActivityLogic.validDate("2099-12-31"))
        listOf("1999-12-31", "2100-01-01", "2026-02-29", "2024-2-29", "2024-04-31").forEach {
            assertFalse(it, PersonalActivityLogic.validDate(it))
        }
        assertEquals("00:00", PersonalActivityLogic.clock(0))
        assertEquals("23:59", PersonalActivityLogic.clock(1439))
        assertEquals(PersonalActivityValidation.NAME, PersonalActivityLogic.validate(
            "   ", "2026-12-31", true, null, null, "", "",
        ))
        assertEquals(PersonalActivityValidation.DATE, PersonalActivityLogic.validate(
            "Planning", "2026-02-30", true, null, null, "", "",
        ))
        assertEquals(PersonalActivityValidation.TIME, PersonalActivityLogic.validate(
            "Planning", "2026-12-31", false, 0, 1440, "", "",
        ))
        listOf(23 * 60, 30).forEach { end ->
            assertEquals(PersonalActivityValidation.ORDER, PersonalActivityLogic.validate(
                "Planning", "2026-12-31", false, 23 * 60, end, "", "",
            ))
        }
        assertEquals(0..24, CalendarTimelineLogic.hourBounds(emptyList(), activityMinutes = listOf(0, 1439)))
    }

    @Test fun countsUnicodeCodePointsAndRoundTripsAcrossMonths() {
        val title = "🎾".repeat(80)
        val location = "𠮷".repeat(120)
        val notes = "📘".repeat(500)
        val timed = PersonalActivityLogic.make("  $title ", "2027-01-01", false, 0, 1439, location, notes)
        val allDay = PersonalActivityLogic.make("Planning", "2026-12-31", true, 123, 678, "", "first\nsecond")
        assertEquals(title, timed.title)
        assertEquals("00:00–23:59", timed.timeRange)
        assertNull(allDay.startMinute)
        assertNull(allDay.endMinute)
        assertEquals(listOf(allDay, timed), PersonalActivityCodec.decode(PersonalActivityCodec.encode(listOf(timed, allDay))))
        assertThrows(IllegalArgumentException::class.java) {
            PersonalActivityCodec.decode(PersonalActivityCodec.encode(listOf(timed, timed)))
        }
        listOf(Triple(title + "a", location, notes), Triple(title, location + "a", notes), Triple(title, location, notes + "a"))
            .forEach { (name, place, note) ->
                assertEquals(PersonalActivityValidation.LENGTH, PersonalActivityLogic.validate(
                    name, "2027-01-01", true, null, null, place, note,
                ))
            }
    }

    @Test fun personalItemsSelectByIdentityAndTextShareContainsOnlyTitleDateAndTime() {
        val first = PersonalActivityLogic.make("Project meeting", "2026-12-31", false, 540, 600, "Studio", "Private notes")
        val second = PersonalActivityLogic.make("Project meeting", "2027-01-01", true, null, null, "Home office", "Private notes")
        val selection = CalendarEventSelection()
        selection.toggle(selection.personalActivity(first))
        selection.toggle(selection.personalActivity(second))
        selection.toggle(selection.assignment(TimelineDeadline("assignment-id", "Homework", "Subject", "2027-01-01", 720, null)))
        assertEquals(3, selection.count)
        assertNull(selection.courseTimetable())
        val text = selection.text { it }
        assertTrue(text.contains("2026-12-31 · 09:00–10:00\nProject meeting"))
        assertTrue(text.contains("2027-01-01 · 全天\nProject meeting"))
        assertTrue(text.contains("2027-01-01 · 12:00 · 作业 DDL\nHomework"))
        listOf("个人活动", "Studio", "Home office", "Private notes", first.id, second.id).forEach {
            assertFalse("Unexpected shared field $it", text.contains(it))
        }
        val moved = first.copy(date = "2027-01-02")
        selection.revalidate { item -> if (item.key.identity == listOf(first.id)) selection.personalActivity(moved) else item }
        assertFalse(selection.contains(selection.personalActivity(first)))
        assertTrue(selection.contains(selection.personalActivity(moved)))
    }
}
