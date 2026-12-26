package com.nemoyu.wheretostudy.nativeapp

import java.util.Locale
import java.util.UUID
import org.json.JSONArray
import org.json.JSONObject

data class PersonalActivity internal constructor(
    val id: String,
    val title: String,
    val date: String,
    val startMinute: Int?,
    val endMinute: Int?,
    val location: String,
    val notes: String,
) {
    val timeRange: String?
        get() = startMinute?.let { start -> "${PersonalActivityLogic.clock(start)}–${PersonalActivityLogic.clock(requireNotNull(endMinute))}" }
}

internal enum class PersonalActivityValidation(val message: String) {
    NAME("请输入活动名称"),
    DATE("请选择有效日期"),
    TIME("请检查活动时间"),
    ORDER("结束时间须晚于开始时间"),
    LENGTH("活动内容过长"),
}

internal object PersonalActivityLogic {
    const val firstDate = "2000-01-01"
    const val lastDate = "2099-12-31"
    const val defaultStart = 9 * 60
    const val defaultEnd = 10 * 60

    fun validDate(date: String): Boolean = date in firstDate..lastDate && CampusPublicDay.calendar(date) != null

    fun clock(minute: Int): String = "%02d:%02d".format(Locale.ROOT, minute / 60, minute % 60)

    fun validate(
        title: String, date: String, allDay: Boolean, start: Int?, end: Int?, location: String, notes: String,
    ): PersonalActivityValidation? = when {
        title.isBlank() -> PersonalActivityValidation.NAME
        title.trim().points() > 80 || location.trim().points() > 120 || notes.trim().points() > 500 ->
            PersonalActivityValidation.LENGTH
        !validDate(date) -> PersonalActivityValidation.DATE
        allDay -> null
        start == null || end == null || start !in 0..1439 || end !in 0..1439 -> PersonalActivityValidation.TIME
        end <= start -> PersonalActivityValidation.ORDER
        else -> null
    }

    fun make(
        title: String, date: String, allDay: Boolean, start: Int?, end: Int?, location: String, notes: String,
        id: String = UUID.randomUUID().toString(),
    ): PersonalActivity {
        require(validate(title, date, allDay, start, end, location, notes) == null)
        return PersonalActivity(id, title.trim(), date, start.takeUnless { allDay }, end.takeUnless { allDay },
            location.trim(), notes.trim())
    }

    val order = compareBy<PersonalActivity>({ it.date }, { it.startMinute ?: -1 }, { it.title }, { it.id })

    private fun String.points(): Int = codePointCount(0, length)
}

internal object PersonalActivityCodec {
    fun encode(records: List<PersonalActivity>): String = JSONArray(records.map { item ->
        JSONObject().put("id", item.id).put("title", item.title).put("date", item.date)
            .put("startMinute", item.startMinute ?: JSONObject.NULL).put("endMinute", item.endMinute ?: JSONObject.NULL)
            .put("location", item.location).put("notes", item.notes)
    }).toString()

    fun decode(payload: String): List<PersonalActivity> {
        val rows = JSONArray(payload)
        return List(rows.length()) { index ->
            val row = rows.getJSONObject(index)
            val id = UUID.fromString(row.getString("id")).toString()
            val start = row.get("startMinute").takeUnless { it == JSONObject.NULL }?.let { it as Int }
            val end = row.get("endMinute").takeUnless { it == JSONObject.NULL }?.let { it as Int }
            require((start == null) == (end == null))
            PersonalActivityLogic.make(row.getString("title"), row.getString("date"), start == null, start, end,
                row.getString("location"), row.getString("notes"), id)
        }.also { records ->
            require(records.map(PersonalActivity::id).toSet().size == records.size)
        }.sortedWith(PersonalActivityLogic.order)
    }
}
