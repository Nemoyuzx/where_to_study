package com.nemoyu.wheretostudy.nativeapp

import java.io.IOException
import java.util.Calendar
import java.util.TimeZone

enum class ClassroomRefreshDecision {
    FETCH,
    SKIP_MISSING_CREDENTIALS,
}

internal enum class DailyClassroomScheduleAction {
    CANCEL,
    KEEP,
    SCHEDULE,
}

/** Prevents repeated automatic requests while allowing each missing campus to retry. */
internal class PlannerClassroomRefreshGate(initialDay: String) {
    private var activeDay = initialDay
    private var activeGeneration: Long? = null
    // A null value means the request is in progress; otherwise it is the retry time.
    private val attempts = mutableMapOf<String, Long?>()

    fun claim(day: String, campusID: String, showsToday: Boolean, allowsAutomaticRefresh: Boolean,
        usesSampleData: Boolean, cachedDay: String?, generation: Long, nowMillis: Long = System.currentTimeMillis()): Boolean {
        if (day < activeDay || !showsToday || !allowsAutomaticRefresh || usesSampleData || cachedDay == day) return false
        if (day != activeDay || generation != activeGeneration) {
            activeDay = day
            activeGeneration = generation
            attempts.clear()
        }
        if (attempts.containsKey(campusID)) {
            val retryAt = attempts[campusID] ?: return false
            if (nowMillis < retryAt) return false
        }
        attempts[campusID] = null
        return true
    }

    fun complete(day: String, campusID: String, generation: Long, succeeded: Boolean,
        nowMillis: Long = System.currentTimeMillis()) {
        if (day != activeDay || generation != activeGeneration || !attempts.containsKey(campusID)) return
        if (succeeded) attempts.remove(campusID)
        else attempts[campusID] = nowMillis + retryDelayMillis
    }

    companion object {
        const val retryDelayMillis = 30_000L
    }
}

internal object DailyClassroomRefreshSchedulingLogic {
    fun action(
        account: String?,
        password: String?,
        hasPendingJob: Boolean,
        forceReschedule: Boolean,
    ): DailyClassroomScheduleAction {
        val refreshDecision = DailyClassroomRefreshLogic.refreshDecision(account, password)
        if (refreshDecision == ClassroomRefreshDecision.SKIP_MISSING_CREDENTIALS) {
            return DailyClassroomScheduleAction.CANCEL
        }
        return if (hasPendingJob && !forceReschedule) {
            DailyClassroomScheduleAction.KEEP
        } else {
            DailyClassroomScheduleAction.SCHEDULE
        }
    }

    fun cancellationSucceeded(
        managedJobsCancelled: Boolean,
        retryStateCleared: Boolean,
    ): Boolean = managedJobsCancelled && retryStateCleared
}

object DailyClassroomRefreshLogic {
    const val timeZoneID = "Asia/Shanghai"
    const val runWindowMillis = 60L * 60L * 1_000L
    const val retryBackoffMillis = 15L * 60L * 1_000L

    private val shanghai = TimeZone.getTimeZone(timeZoneID)

    fun nextRunAt(nowMillis: Long): Long {
        val next = Calendar.getInstance(shanghai).apply {
            timeInMillis = nowMillis
            set(Calendar.HOUR_OF_DAY, REFRESH_HOUR)
            set(Calendar.MINUTE, 0)
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
        }
        if (next.timeInMillis <= nowMillis) {
            next.add(Calendar.DAY_OF_MONTH, 1)
        }
        return next.timeInMillis
    }

    fun refreshDecision(account: String?, password: String?): ClassroomRefreshDecision =
        if (!account.isNullOrBlank() && !password.isNullOrEmpty()) {
            ClassroomRefreshDecision.FETCH
        } else {
            ClassroomRefreshDecision.SKIP_MISSING_CREDENTIALS
        }

    fun shouldRetry(error: Throwable?): Boolean = when (error) {
        null -> false
        is ClassroomClientException -> error.retryable
        is ScheduleClientException -> error.retryable
        is IOException -> true
        else -> false
    }

    fun canRequestRetry(previousAttempts: Int): Boolean =
        previousAttempts in 0 until maximumRetryAttempts

    private const val REFRESH_HOUR = 7
    const val maximumRetryAttempts = 2
}
