package com.nemoyu.wheretostudy.nativeapp

import java.text.SimpleDateFormat
import java.util.Locale

internal object ClassroomCacheMergeLogic {
    fun hasCachedCoverage(cache: ClassroomsCache?, today: String, campusID: String?): Boolean {
        if (cache?.targetDate != today) return false
        fun present(id: String) = cache.campuses.any { it.campusID == id && it.targetDate == today }
        return if (campusID == null) AppMetadata.campuses.all { present(it.id) }
        else AppMetadata.campuses.any { it.id == campusID } && present(campusID)
    }

    // Disk, the UI and the morning job can receive snapshots in different orders.
    // Keep the newest observation of each campus, irrespective of the envelope time.
    fun merge(existing: ClassroomsCache?, fetched: ClassroomsCache): ClassroomsCache {
        if (existing == null || existing.targetDate < fetched.targetDate) return fetched
        if (existing.targetDate > fetched.targetDate) return existing
        val day = fetched.targetDate
        val campuses = AppMetadata.campuses.mapNotNull { campus ->
            val previous = existing.campuses.firstOrNull { it.campusID == campus.id && it.targetDate == day }
            val next = fetched.campuses.firstOrNull { it.campusID == campus.id && it.targetDate == day }
            when {
                previous == null -> next
                next == null || isLater(previous.fetchedAt, next.fetchedAt) -> previous
                else -> next
            }
        }
        val latest = if (isLater(existing.fetchedAt, fetched.fetchedAt)) existing else fetched
        return latest.copy(campuses = campuses)
    }

    private fun isLater(left: String, right: String): Boolean {
        if (left == right) return false
        // Both current clients write second-precision Beijing timestamps.
        if (left.length == 25 && right.length == 25 && left.endsWith("+08:00") && right.endsWith("+08:00")) {
            return left > right
        }
        fun instant(value: String): Long = runCatching {
            val pattern = if ('.' in value) "yyyy-MM-dd'T'HH:mm:ss.SSSXXX" else "yyyy-MM-dd'T'HH:mm:ssXXX"
            SimpleDateFormat(pattern, Locale.ROOT).apply { isLenient = false }.parse(value)?.time
        }.getOrNull() ?: Long.MIN_VALUE
        return instant(left) > instant(right)
    }
}

internal data class CampusRefreshResult(val snapshot: ClassroomsCache, val fromDisk: Boolean) {
    // A manual refresh can join a queued cache lookup. Only a network result
    // can satisfy that subscriber, even if the disk lookup completed today.
    fun needsFetch(day: String, force: Boolean): Boolean =
        snapshot.targetDate < day || (force && fromDisk)
}

// An all-campus refresh subscribes to the same two flights as the foreground.
// The owning repository's serial worker executes its requests in order.
internal class ClassroomFlights {
    private val flights = AppMetadata.campuses.associate { campus ->
        campus.id to GenerationSingleFlight<CampusRefreshResult> { LocalDataInvalidatedException() }
    }

    fun forCampus(campusID: String) = flights.getValue(campusID)

    fun invalidate() = flights.values.forEach { it.invalidate() }
}
