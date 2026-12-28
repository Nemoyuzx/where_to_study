package com.nemoyu.wheretostudy.nativeapp

import android.provider.CalendarContract
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class DeviceCalendarHolidayLogicTest {
    @Test
    fun calendarMustBeADedicatedReadOnlySubscriptionOrTheKnownChinaFeed() {
        val read = CalendarContract.Calendars.CAL_ACCESS_READ
        val owner = CalendarContract.Calendars.CAL_ACCESS_OWNER
        assertTrue(DeviceCalendarHolidayLogic.isTrustedCalendar("中国大陆节假日", "LOCAL", "fixture", read))
        assertTrue(DeviceCalendarHolidayLogic.isTrustedCalendar("Holidays in China", "com.google",
            "en.china#holiday@group.v.calendar.google.com", owner))
        assertFalse(DeviceCalendarHolidayLogic.isTrustedCalendar("中国节假日和部门个人安排", "LOCAL", "fixture", read))
        assertFalse(DeviceCalendarHolidayLogic.isTrustedCalendar("中国大陆节假日", "LOCAL", "fixture", owner))
        assertFalse(DeviceCalendarHolidayLogic.isTrustedCalendar("Holidays in China", "com.google",
            "en.taiwan#holiday@group.v.calendar.google.com", owner))
    }

    @Test
    fun parenthesizedNamesRemainExactAndSubjectToTheTrustCheck() {
        val read = CalendarContract.Calendars.CAL_ACCESS_READ
        val owner = CalendarContract.Calendars.CAL_ACCESS_OWNER
        listOf("中国（大陆）节假日", "中国 ( 大陆 ) 节假日", "中國（大陸）節假日", "中國 ( 大陸 ) 節假日",
            "Holidays in China (Mainland)", "China（ Mainland ）Holidays", "Holidays in (Mainland) China").forEach { name ->
            assertTrue(name, DeviceCalendarHolidayLogic.isTrustedCalendar(name, "LOCAL", "fixture", read))
            assertFalse(name, DeviceCalendarHolidayLogic.isTrustedCalendar(name, "LOCAL", "fixture", owner))
        }
        assertTrue(DeviceCalendarHolidayLogic.isTrustedCalendar("Holidays in China (Mainland)", "com.google",
            "en.china#holiday@group.v.calendar.google.com", owner))
        assertFalse(DeviceCalendarHolidayLogic.isTrustedCalendar("我的中国（大陆）节假日", "LOCAL", "fixture", read))
        assertFalse(DeviceCalendarHolidayLogic.isTrustedCalendar("Holidays in China (Mainland) & Personal", "LOCAL", "fixture", read))
    }

    @Test
    fun onlyExplicitHolidayOrWorkdayTitlesAreUsed() {
        assertEquals("holiday", DeviceCalendarHolidayLogic.explicitType("国庆节调休放假"))
        assertEquals("holiday", DeviceCalendarHolidayLogic.explicitType("【休】春节"))
        assertEquals("workday", DeviceCalendarHolidayLogic.explicitType("清明节（补班）"))
        assertEquals("workday", DeviceCalendarHolidayLogic.explicitType("不放假，照常上班"))
        assertEquals("holiday", DeviceCalendarHolidayLogic.explicitType("法定放假，不用补班"))
        assertEquals("workday", DeviceCalendarHolidayLogic.explicitType("取消放假，照常上班"))
        listOf("元宵节", "清明节调休", "周末", "不用补班", "放假及补班安排", "取消补班", "放假待定").forEach {
            assertNull(it, DeviceCalendarHolidayLogic.explicitType(it))
        }
    }

    @Test
    fun negatedUnconfirmedAndGenericLeaveTitlesDoNotSetTheDayType() {
        listOf("Not a public holiday", "non-working day", "non‑working day", "Day off for personal reasons",
            "Day off for a public holiday", "Public holiday (not yet confirmed)", "Tentative working day", "Workday (cancelled)",
            "补班取消", "補班（取消）", "放假取消", "放假（待確認）").forEach { title ->
            assertNull(title, DeviceCalendarHolidayLogic.explicitType(title))
        }
        assertEquals("holiday", DeviceCalendarHolidayLogic.explicitType("Public holiday"))
        assertEquals("workday", DeviceCalendarHolidayLogic.explicitType("Not a public holiday, working day"))
        assertEquals("holiday", DeviceCalendarHolidayLogic.explicitType("放假，补班取消"))
        assertEquals("workday", DeviceCalendarHolidayLogic.explicitType("放假（取消），照常上班"))
    }

    @Test
    fun expandsHalfOpenIncidencesInUtcOrShanghaiAndClipsAtYearBoundary() {
        val events = listOf(
            event("系统放假", "2027-12-31T00:00:00Z", "2028-01-03T00:00:00Z", allDay = true),
            event("系统补班", "2028-01-05T15:30:00Z", "2028-01-06T16:00:00Z", allDay = false),
            event("空时段放假", "2028-01-08T00:00:00Z", "2028-01-08T00:00:00Z", allDay = true),
        )
        assertEquals(setOf("2027-12-31"), DeviceCalendarHolidayLogic.explicitDays(2027, events).keys)
        val days = DeviceCalendarHolidayLogic.explicitDays(2028, events)
        assertEquals(mapOf("2028-01-01" to "holiday", "2028-01-02" to "holiday",
            "2028-01-05" to "workday", "2028-01-06" to "workday"), days.mapValues { it.value.type })
    }

    @Test
    fun conflictingExplicitEventsLeaveTheDayForAnnualData() {
        val first = "2028-02-01T00:00:00Z"
        val second = "2028-02-02T00:00:00Z"
        val holiday = event("明确放假", first, second, allDay = true)
        val work = event("明确补班", first, second, allDay = true)
        val festival = event("普通节日", first, second, allDay = true)
        assertEquals("holiday", DeviceCalendarHolidayLogic.explicitDays(2028, listOf(holiday, holiday, festival))
            .getValue("2028-02-01").type)
        assertTrue(DeviceCalendarHolidayLogic.explicitDays(2028, listOf(holiday, work, festival)).isEmpty())
    }

    private fun event(title: String, begin: String, end: String, allDay: Boolean) =
        DeviceHolidayEvent(title, Instant.parse(begin).toEpochMilli(), Instant.parse(end).toEpochMilli(), allDay)
}
