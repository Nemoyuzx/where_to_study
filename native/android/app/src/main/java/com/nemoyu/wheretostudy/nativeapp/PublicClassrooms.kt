package com.nemoyu.wheretostudy.nativeapp

import java.io.InterruptedIOException
import java.net.SocketTimeoutException
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.concurrent.CancellationException
import org.json.JSONArray
import org.json.JSONObject

internal fun readClassroomCredentials(load: () -> Credentials?): Credentials? =
    try {
        load()
    } catch (error: Exception) {
        if (error is CancellationException || error is InterruptedException || error is LocalDataInvalidatedException ||
            Thread.currentThread().isInterrupted) throw error
        null
    }

internal fun fetchClassrooms(
    credentials: Credentials?,
    ensureCurrent: () -> Unit,
    fetchSchool: (Credentials) -> ClassroomsCache,
    fetchPublic: () -> ClassroomsCache,
    requiresSavedCredentials: Boolean = false,
): ClassroomsCache {
    ensureCurrent()
    if (credentials != null && DailyClassroomRefreshLogic.refreshDecision(credentials.account, credentials.password) ==
        ClassroomRefreshDecision.FETCH
    ) {
        try {
            return fetchSchool(credentials)
        } catch (error: Exception) {
            // Account changes and cancellation end this request before it can reach the public endpoint.
            if (error is CancellationException || error is InterruptedException || error is LocalDataInvalidatedException ||
                error is InterruptedIOException && error !is SocketTimeoutException) throw error
        }
        ensureCurrent()
    } else if (requiresSavedCredentials) {
        throw CancellationException()
    }
    return fetchPublic()
}

internal object PublicClassrooms {
    const val URL = "https://where-to-study.cn/api/classrooms"
    private val shanghai = TimeZone.getTimeZone("Asia/Shanghai")
    private val serverTimestamp = Regex("[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(?:\\.[0-9]{3})?(?:Z|\\+08:00)")

    fun parse(root: JSONObject, day: String, now: Date): ClassroomsCache {
        require(root.get("cache_version") == AppMetadata.classroomsCacheVersion)
        require(root.get("target_date") == day && root.get("realtime") == true && root.get("provider") == "sjd")
        val observedAt = parseTimestamp(root.text("fetched_at"), day, now)
        val fetched = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ssXXX", Locale.ROOT)
            .apply { timeZone = shanghai }.format(observedAt)
        val rows = root.getJSONArray("campuses")
        require(rows.length() == AppMetadata.campuses.size)
        val byCampus = rows.mapEntries { array, index -> array.getJSONObject(index) }.associateBy { it.text("campus_id") }
        val campuses = AppMetadata.campuses.map { campus ->
            val value = requireNotNull(byCampus[campus.id])
            require(value.get("campus_name") == campus.name && value.get("target_date") == day &&
                value.get("realtime") == true && value.get("provider") == "sjd")
            require(parseTimestamp(value.text("fetched_at"), day, now) == observedAt)
            val observedSlots = slots(value.getJSONArray("observed_slots")).toSet()
            val rooms = value.getJSONArray("rooms").mapEntries { array, index -> room(array.getJSONObject(index)) }
            require(rooms.isNotEmpty() && rooms.map(Classroom::id).toSet().size == rooms.size)
            require(rooms.all { room -> room.availableSlots.all { it in observedSlots } })
            CampusClassrooms(campus.id, campus.name, day, fetched, true, "sjd", rooms)
        }
        return ClassroomsCache(AppMetadata.classroomsCacheVersion, day, fetched, true, "sjd", campuses)
    }

    private fun room(value: JSONObject): Classroom {
        val size = if (value.isNull("size")) null else (value.get("size") as Int).also { require(it >= 0) }
        val type = if (value.has("type")) value.text("type", allowEmpty = true) else ""
        require(value.get("source") == "sjd")
        return Classroom(value.text("id"), value.text("building"), value.text("room"), value.text("name"), size, type,
            slots(value.getJSONArray("available_slots")), "sjd")
    }

    private fun slots(value: JSONArray): List<Int> {
        require(value.length() in 1..AppMetadata.slots.size)
        val slots = value.mapEntries { array, index -> (array.get(index) as Int).also { require(it in AppMetadata.slots.indices) } }
        require(slots.toSet().size == slots.size)
        return slots.sorted()
    }

    private fun parseTimestamp(value: String, day: String, now: Date): Date {
        require(serverTimestamp.matches(value))
        val pattern = if ('.' in value) "yyyy-MM-dd'T'HH:mm:ss.SSSXXX" else "yyyy-MM-dd'T'HH:mm:ssXXX"
        val date = requireNotNull(SimpleDateFormat(pattern, Locale.ROOT).apply { isLenient = false }.parse(value))
        require(date <= now && CampusPublicDay.date(date.time) == day)
        return date
    }

    private fun JSONObject.text(key: String, allowEmpty: Boolean = false): String = (get(key) as String).also {
        require(it.length <= 256 && (allowEmpty || it.isNotBlank()) && it.none(Char::isISOControl))
    }
}
