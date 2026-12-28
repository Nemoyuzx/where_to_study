package com.nemoyu.wheretostudy.nativeapp

import android.Manifest
import android.content.ContentUris
import android.content.Context
import android.content.pm.PackageManager
import android.provider.CalendarContract
import java.text.Normalizer
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Locale
import java.util.TimeZone

internal data class DeviceHolidayEvent(val title: String, val begin: Long, val end: Long, val allDay: Boolean)

internal object DeviceCalendarHolidayLogic {
    private const val ENGLISH_REST = "(?:public\\s+holiday|statutory\\s+holiday|day\\s+off)"
    private const val ENGLISH_WORK = "(?:(?:make[\\p{Pd}\\s]?up\\s+)?workday|working\\s+day)"
    private const val ENGLISH_STATE = "(?:$ENGLISH_REST|$ENGLISH_WORK)"
    private const val ENGLISH_UNCERTAIN = "(?:cancell?ed|tentative|proposed|provisional|unconfirmed|pending(?:\\s+confirmation)?|" +
        "not\\s+(?:yet\\s+)?confirmed|(?:subject\\s+to\\s+confirmation|to\\s+be\\s+confirmed)|tbc|tbd)"
    private const val CHINESE_STATE_SUFFIX = "[\\s(\\[【:：·\\p{Pd}]*(?:取消|撤销|撤銷|待定|待确认|待確認|未定|未确认|未確認)"
    private val utc = TimeZone.getTimeZone("UTC")
    private val shanghai = TimeZone.getTimeZone("Asia/Shanghai")
    private val calendarNames = setOf(
        "中国大陆节假日", "中国节假日", "中国法定节假日", "中国大陆法定节假日",
        "中國大陸節假日", "中國節假日", "中國法定節假日", "中國大陸法定節假日",
        "chinese holidays", "china holidays", "holidays in china", "holidays in mainland china",
        "中国(大陆)节假日", "中國(大陸)節假日", "中国(大陆)法定节假日", "中國(大陸)法定節假日",
        "holidays in china(mainland)", "holidays in(mainland)china", "china(mainland)holidays", "chinese(mainland)holidays",
        "china holidays(mainland)", "chinese holidays(mainland)", "holidays(mainland china)",
    )
    private val calendarWhitespace = Regex("\\s+")
    private val paddedOpenParen = Regex("\\s*\\(\\s*")
    private val paddedCloseParen = Regex("\\s*\\)\\s*")
    private val googleCalendarID = Regex("(?:[a-z]{2,3}(?:[._-][a-z]{2,4})?\\.)?china#holiday@group\\.v\\.calendar\\.google\\.com")
    private val restMarker = Regex("(?:^|[\\s(【\\[:：·-])休(?:[\\s)】\\]:：·-]|$)")
    private val workMarker = Regex("(?:^|[\\s(【\\[:：·-])班(?:[\\s)】\\]:：·-]|$)")
    private val englishRest = Regex("\\b$ENGLISH_REST\\b")
    private val englishWork = Regex("\\b$ENGLISH_WORK\\b")
    private val englishExcluded = Regex(
        "\\b(?:(?:not(?:\\s+an?)?|no)\\s+(?:(?:official|regular)\\s+)?|$ENGLISH_UNCERTAIN\\s+|non[\\p{Pd}\\s]+)$ENGLISH_STATE\\b" +
            "|\\b$ENGLISH_STATE\\b[\\s(\\p{Pd}:]*$ENGLISH_UNCERTAIN\\b" +
            "|\\bday\\s+off\\s+for\\b[^,;，；.]*",
    )
    private val restSuffix = Regex("(?:放假|休假|补休|補休)$CHINESE_STATE_SUFFIX")
    private val workSuffix = Regex("(?:补班|補班|上班|工作日)$CHINESE_STATE_SUFFIX")
    private val restTerms = listOf("放假", "休息日", "休假", "公休", "补休", "補休", "不上班", "不用上班", "非工作日")
    private val negatedWork = listOf("不上班", "不用上班", "不需要上班", "非工作日", "不补班", "不補班",
        "不用补班", "不用補班", "无需补班", "無需補班", "无须补班", "無須補班",
        "取消补班", "取消補班", "取消上班", "补班待定", "補班待定", "补班待确认", "補班待確認", "拟补班", "擬補班")
    private val negatedRest = listOf("不放假", "不休息", "不休假", "不补休", "不補休",
        "取消放假", "取消休假", "取消补休", "取消補休", "放假待定", "放假待确认", "放假待確認", "拟放假", "擬放假")
    private val workTerms = listOf("补班", "補班", "上班", "工作日")

    fun isTrustedCalendar(displayName: String?, accountType: String?, owner: String?, access: Int): Boolean {
        val name = normalize(displayName.orEmpty()).replace(calendarWhitespace, " ")
            .replace(paddedOpenParen, "(").replace(paddedCloseParen, ")")
        if (name !in calendarNames) return false
        return access == CalendarContract.Calendars.CAL_ACCESS_READ ||
            (accountType == "com.google" && googleCalendarID.matches(normalize(owner.orEmpty())))
    }

    fun explicitType(title: String): String? {
        val value = englishExcluded.replace(normalize(title), " ")
        // Remove phrases that negate a marker before matching its positive form.
        val restText = restSuffix.replace(negatedRest.fold(value) { text, phrase -> text.replace(phrase, " ") }, " ")
        val workText = workSuffix.replace(negatedWork.fold(value) { text, phrase -> text.replace(phrase, " ") }, " ")
        val rest = restTerms.any(restText::contains) || restMarker.containsMatchIn(restText) || englishRest.containsMatchIn(restText)
        val work = workTerms.any(workText::contains) || workMarker.containsMatchIn(workText) || englishWork.containsMatchIn(workText)
        return when {
            rest && !work -> "holiday"
            work && !rest -> "workday"
            else -> null
        }
    }

    private fun normalize(value: String): String = Normalizer.normalize(value, Normalizer.Form.NFKC)
        .trim().lowercase(Locale.ROOT)

    fun providerRange(year: Int): Pair<Long, Long> =
        minOf(yearStart(year, utc), yearStart(year, shanghai)) to
            maxOf(yearStart(year + 1, utc), yearStart(year + 1, shanghai))

    /** Only unambiguous dates are returned, so absence never claims an ordinary day. */
    fun explicitDays(year: Int, events: Iterable<DeviceHolidayEvent>): Map<String, HolidayItem> {
        data class Selection(val item: HolidayItem, val conflict: Boolean)
        val days = mutableMapOf<String, Selection>()
        for (event in events) {
            val type = explicitType(event.title) ?: continue
            val title = event.title.trim()
            val name = title.substring(0, title.offsetByCodePoints(0, title.codePointCount(0, title.length)
                .coerceAtMost(HolidayInputLimits.maxNameLength)))
            val zone = if (event.allDay) utc else shanghai
            val start = maxOf(event.begin, yearStart(year, zone))
            val end = minOf(event.end, yearStart(year + 1, zone))
            if (start >= end) continue
            val format = SimpleDateFormat("yyyy-MM-dd", Locale.ROOT).apply { timeZone = zone }
            val day = Calendar.getInstance(zone).apply {
                timeInMillis = start
                set(Calendar.HOUR_OF_DAY, 0)
                set(Calendar.MINUTE, 0)
                set(Calendar.SECOND, 0)
                set(Calendar.MILLISECOND, 0)
            }
            while (day.timeInMillis < end) {
                val date = format.format(day.time)
                val candidate = HolidayItem(date, name, type)
                val prior = days[date]
                days[date] = when {
                    prior == null -> Selection(candidate, false)
                    prior.conflict || prior.item.type != type -> prior.copy(conflict = true)
                    prior.item.name > name -> Selection(candidate, false)
                    else -> prior
                }
                day.add(Calendar.DAY_OF_MONTH, 1)
            }
        }
        return days.filterValues { !it.conflict }.mapValues { it.value.item }
    }

    private fun yearStart(year: Int, zone: TimeZone): Long = Calendar.getInstance(zone).apply {
        clear()
        set(year, Calendar.JANUARY, 1)
    }.timeInMillis
}

internal class DeviceCalendarHolidaySource(private val context: Context) {
    val hasPermission: Boolean get() =
        context.checkSelfPermission(Manifest.permission.READ_CALENDAR) == PackageManager.PERMISSION_GRANTED

    fun read(year: Int): Map<String, HolidayItem> {
        if (!hasPermission || year !in HolidayMetadata.minimumYear..HolidayMetadata.maximumYear) return emptyMap()
        val calendars = trustedCalendarIDs()
        if (calendars.isEmpty()) return emptyMap()
        val (begin, end) = DeviceCalendarHolidayLogic.providerRange(year)
        val uri = CalendarContract.Instances.CONTENT_URI.buildUpon().apply {
            ContentUris.appendId(this, begin)
            ContentUris.appendId(this, end)
        }.build()
        val projection = arrayOf(CalendarContract.Instances.TITLE, CalendarContract.Instances.BEGIN,
            CalendarContract.Instances.END, CalendarContract.Instances.ALL_DAY)
        val statusColumn = CalendarContract.Events.STATUS
        val selection = CalendarContract.Instances.CALENDAR_ID + " IN (" + calendars.joinToString(",") { "?" } +
            ") AND ($statusColumn IS NULL OR $statusColumn != ?)"
        val selectionArguments = (calendars.map(Long::toString) + CalendarContract.Events.STATUS_CANCELED.toString()).toTypedArray()
        val events = mutableListOf<DeviceHolidayEvent>()
        context.contentResolver.query(uri, projection, selection, selectionArguments, null)?.use { cursor ->
            while (cursor.moveToNext()) {
                if (events.size >= HolidayInputLimits.maxExpandedItems) return emptyMap()
                val title = cursor.getString(0) ?: continue
                if (cursor.isNull(1) || cursor.isNull(2)) continue
                events.add(DeviceHolidayEvent(title, cursor.getLong(1), cursor.getLong(2), cursor.getInt(3) == 1))
            }
        }
        return if (hasPermission) DeviceCalendarHolidayLogic.explicitDays(year, events) else emptyMap()
    }

    private fun trustedCalendarIDs(): List<Long> {
        val projection = arrayOf(CalendarContract.Calendars._ID, CalendarContract.Calendars.CALENDAR_DISPLAY_NAME,
            CalendarContract.Calendars.ACCOUNT_TYPE, CalendarContract.Calendars.OWNER_ACCOUNT,
            CalendarContract.Calendars.CALENDAR_ACCESS_LEVEL)
        val result = mutableListOf<Long>()
        context.contentResolver.query(CalendarContract.Calendars.CONTENT_URI, projection,
            CalendarContract.Calendars.VISIBLE + " = ?", arrayOf("1"), null)?.use { cursor ->
            while (cursor.moveToNext()) {
                if (DeviceCalendarHolidayLogic.isTrustedCalendar(cursor.getString(1), cursor.getString(2), cursor.getString(3), cursor.getInt(4))) {
                    if (result.size >= 32) return emptyList()
                    result.add(cursor.getLong(0))
                }
            }
        }
        return result
    }
}
