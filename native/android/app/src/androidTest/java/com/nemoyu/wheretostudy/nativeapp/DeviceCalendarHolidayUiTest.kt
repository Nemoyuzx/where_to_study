package com.nemoyu.wheretostudy.nativeapp

import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.net.Uri
import android.os.SystemClock
import android.provider.CalendarContract
import android.util.Log
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.UiDevice
import java.io.File
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class DeviceCalendarHolidayUiTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext
    private val arguments get() = InstrumentationRegistry.getArguments()

    @Test
    fun authorizedProviderWinsOnlyForExplicitDatesAndRefreshesEdits() {
        assertIsolatedProfile()
        assertTrue(DeviceCalendarHolidaySource(context).hasPermission)
        val fixture = Fixture(context)
        val directory = File(context.cacheDir, "device-holiday-provider-${System.nanoTime()}")
        val repository = repository(directory)
        try {
            val readOnly = fixture.calendar("中国大陆节假日", CalendarContract.Calendars.CAL_ACCESS_READ)
            val editable = fixture.calendar("中国大陆节假日", CalendarContract.Calendars.CAL_ACCESS_OWNER)
            fixture.event(readOnly, "【班】设备明确工作日", "2027-01-01T00:00:00Z", "2027-01-02T00:00:00Z")
            fixture.event(readOnly, "设备明确放假", "2027-01-02T00:00:00Z", "2027-01-03T00:00:00Z")
            fixture.event(readOnly, "设备明确补班", "2027-01-02T00:00:00Z", "2027-01-03T00:00:00Z")
            val changedDate = fixture.event(readOnly, "设备明确补班", "2027-01-03T00:00:00Z", "2027-01-04T00:00:00Z")
            fixture.event(readOnly, "跨年调休放假", "2027-12-31T00:00:00Z", "2028-01-02T00:00:00Z")
            val timedEvent = fixture.event(readOnly, "设备明确补班", "2028-01-05T15:30:00Z", "2028-01-06T16:00:00Z", allDay = false)
            fixture.event(readOnly, "普通节日", "2028-02-20T00:00:00Z", "2028-02-21T00:00:00Z")
            fixture.event(editable, "可编辑日历的放假记录", "2028-02-21T00:00:00Z", "2028-02-22T00:00:00Z")
            repository.ensure(2027)
            repository.ensure(2028)
            await("device overrides the 2027 annual holiday") { repository.dayStatus("2027-01-01") == HolidayDayStatus.WORKDAY }
            await("future year contains an explicit local holiday") { repository.dayStatus("2028-01-01") == HolidayDayStatus.HOLIDAY }
            assertEquals("workday", repository.items(2027).single { it.date == "2027-01-01" }.type)
            assertEquals("元旦", repository.items(2027).single { it.date == "2027-01-02" }.name)
            assertEquals(HolidayDayStatus.HOLIDAY, repository.dayStatus("2027-12-31"))
            assertEquals(HolidayDayStatus.UNKNOWN, repository.dayStatus("2028-01-02"))
            assertEquals(HolidayDayStatus.WORKDAY, repository.dayStatus("2028-01-05"))
            assertEquals(HolidayDayStatus.WORKDAY, repository.dayStatus("2028-01-06"))
            assertEquals(HolidayDayStatus.UNKNOWN, repository.dayStatus("2028-01-07"))
            assertEquals(HolidayDayStatus.UNKNOWN, repository.dayStatus("2028-02-20"))
            assertEquals(HolidayDayStatus.UNKNOWN, repository.dayStatus("2028-02-21"))
            assertEquals(HolidayMetadata.fallbackSource2027, repository.authoritativeSnapshot(2027)?.source)
            assertEquals(HolidayDayStatus.WORKDAY, repository.dayStatus("2027-01-03"))
            fixture.title(changedDate, "设备明确放假")
            await("same-day provider edit is visible without reopening") {
                repository.items(2027).single { it.date == "2027-01-03" }.name == "设备明确放假"
            }
            fixture.deleteEvent(timedEvent)
            await("removal of a cached local event returns an uncovered date to unknown") {
                repository.dayStatus("2028-01-06") == HolidayDayStatus.UNKNOWN
            }
            Log.i("DeviceHolidayQA", "Verified priority, conflicts, cross-year dates, UTC all-day intervals, Beijing timed intervals, ordinary/missing days, editable-calendar exclusion and same-day edits")
            repository.clearLocalData()
            assertEquals(HolidayDayStatus.HOLIDAY, repository.dayStatus("2027-01-01"))
            assertEquals(HolidayDayStatus.UNKNOWN, repository.dayStatus("2028-01-01"))
            Log.i("DeviceHolidayQA", "Clearing local data also cleared the runtime overlay")
        } finally {
            repository.close()
            directory.deleteRecursively()
            if (arguments.getString("holidayKeepFixture") != "true") fixture.clear()
        }
    }

    @Test
    fun deniedOrRevokedPermissionReturnsTheAnnualFallback() {
        assertIsolatedProfile()
        assertFalse("Revoke the isolated app's calendar read grant before running this check",
            DeviceCalendarHolidaySource(context).hasPermission)
        val directory = File(context.cacheDir, "device-holiday-denied-${System.nanoTime()}")
        val repository = repository(directory)
        try {
            repository.ensure(2027)
            repository.ensure(2028)
            assertEquals(HolidayDayStatus.HOLIDAY, repository.dayStatus("2027-01-01"))
            assertEquals("元旦", repository.items(2027).single { it.date == "2027-01-01" }.name)
            assertEquals(HolidayDayStatus.UNKNOWN, repository.dayStatus("2028-01-01"))
            Log.i("DeviceHolidayQA", "Without READ_CALENDAR the unchanged provider fixture has no effect")
        } finally {
            repository.clearLocalData()
            repository.close()
            directory.deleteRecursively()
        }
    }

    private fun repository(directory: File): HolidayRepository = HolidayRepository(context,
        store = HolidayStore(File(directory, "legacy")),
        authoritativeStore = HolidayStore(File(directory, "annual")),
        fetchAuthoritative = { throw HolidayClientException("离线测试") })

    private fun assertIsolatedProfile() {
        val profile = arguments.getString("deviceHolidayProfile")
        assumeTrue("Requires an explicitly named dedicated offline emulator", !profile.isNullOrBlank())
        val device = UiDevice.getInstance(instrumentation)
        assertEquals("1", device.executeShellCommand("getprop ro.kernel.qemu").trim())
        assertEquals(profile, device.executeShellCommand("getprop ro.boot.qemu.avd_name").trim())
        assertEquals("1", device.executeShellCommand("settings get global airplane_mode_on").trim())
        assertEquals(null, SecureCredentialStore(context).load())
    }

    private fun await(label: String, condition: () -> Boolean) {
        val deadline = SystemClock.elapsedRealtime() + 7_000L
        while (!condition() && SystemClock.elapsedRealtime() < deadline) SystemClock.sleep(40)
        assertTrue(label, condition())
    }

    private class Fixture(context: Context) {
        private val resolver = context.contentResolver
        private val account = "where-to-study-calendar-fixture-${System.nanoTime()}"
        private val calendarUri = adapter(CalendarContract.Calendars.CONTENT_URI)
        private val eventUri = adapter(CalendarContract.Events.CONTENT_URI)

        fun calendar(label: String, access: Int): Long = ContentUris.parseId(checkNotNull(resolver.insert(calendarUri, ContentValues().apply {
            put(CalendarContract.Calendars.ACCOUNT_NAME, account)
            put(CalendarContract.Calendars.ACCOUNT_TYPE, CalendarContract.ACCOUNT_TYPE_LOCAL)
            put(CalendarContract.Calendars.OWNER_ACCOUNT, account)
            put(CalendarContract.Calendars.NAME, "fixture-$access")
            put(CalendarContract.Calendars.CALENDAR_DISPLAY_NAME, label)
            put(CalendarContract.Calendars.CALENDAR_COLOR, 0xff228855.toInt())
            put(CalendarContract.Calendars.CALENDAR_ACCESS_LEVEL, access)
            put(CalendarContract.Calendars.CALENDAR_TIME_ZONE, "Asia/Shanghai")
            put(CalendarContract.Calendars.VISIBLE, 1)
            put(CalendarContract.Calendars.SYNC_EVENTS, 1)
        })))

        fun event(calendar: Long, title: String, begin: String, end: String, allDay: Boolean = true): Long =
            ContentUris.parseId(checkNotNull(resolver.insert(eventUri, ContentValues().apply {
                put(CalendarContract.Events.CALENDAR_ID, calendar)
                put(CalendarContract.Events.TITLE, title)
                put(CalendarContract.Events.DTSTART, Instant.parse(begin).toEpochMilli())
                put(CalendarContract.Events.DTEND, Instant.parse(end).toEpochMilli())
                put(CalendarContract.Events.EVENT_TIMEZONE, if (allDay) "UTC" else "Asia/Shanghai")
                put(CalendarContract.Events.ALL_DAY, if (allDay) 1 else 0)
                put(CalendarContract.Events.STATUS, CalendarContract.Events.STATUS_CONFIRMED)
            })))

        fun title(id: Long, title: String) {
            val uri = adapter(ContentUris.withAppendedId(CalendarContract.Events.CONTENT_URI, id))
            assertEquals(1, resolver.update(uri, ContentValues().apply { put(CalendarContract.Events.TITLE, title) }, null, null))
        }

        fun deleteEvent(id: Long) {
            val uri = adapter(ContentUris.withAppendedId(CalendarContract.Events.CONTENT_URI, id))
            assertEquals(1, resolver.delete(uri, null, null))
        }

        fun clear() {
            resolver.delete(calendarUri, CalendarContract.Calendars.ACCOUNT_NAME + " = ?", arrayOf(account))
        }

        private fun adapter(uri: Uri): Uri = uri.buildUpon()
            .appendQueryParameter(CalendarContract.CALLER_IS_SYNCADAPTER, "true")
            .appendQueryParameter(CalendarContract.Calendars.ACCOUNT_NAME, account)
            .appendQueryParameter(CalendarContract.Calendars.ACCOUNT_TYPE, CalendarContract.ACCOUNT_TYPE_LOCAL)
            .build()
    }
}
