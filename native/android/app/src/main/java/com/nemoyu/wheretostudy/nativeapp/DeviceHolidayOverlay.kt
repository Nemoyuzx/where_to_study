package com.nemoyu.wheretostudy.nativeapp

import android.content.Context
import android.database.ContentObserver
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.provider.CalendarContract
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException

/** Runtime-only data from the authorized Android calendar provider. */
internal class DeviceHolidayOverlay(
    context: Context,
    private val onChanged: () -> Unit,
) {
    private data class Entry(val days: Map<String, HolidayItem>, val readAt: Long)
    private data class Request(val generation: Long, val revision: Long)

    private val resolver = context.contentResolver
    private val source = DeviceCalendarHolidaySource(context)
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private val lock = Any()
    private val requestedYears = linkedSetOf<Int>()
    private val entries = mutableMapOf<Int, Entry>()
    private val pending = mutableMapOf<Int, Request>()
    private var revision = 0L
    private var observing = false
    private var closed = false
    private val reload = Runnable { refreshRequested() }
    private val observer = object : ContentObserver(main) {
        override fun onChange(selfChange: Boolean) {
            synchronized(lock) {
                if (closed || !observing) return
                invalidate()
            }
            main.removeCallbacks(reload)
            main.postDelayed(reload, PROVIDER_CHANGE_DEBOUNCE_MILLIS)
        }
    }

    fun items(year: Int): Map<String, HolidayItem> {
        if (!source.hasPermission) {
            forgetUnauthorized()
            return emptyMap()
        }
        return synchronized(lock) { entries[year]?.days.orEmpty() }
    }

    fun request(year: Int, force: Boolean = false, generation: Long = LocalDataCoordinator.snapshot()) {
        if (year !in HolidayMetadata.minimumYear..HolidayMetadata.maximumYear || !LocalDataCoordinator.isCurrent(generation)) return
        if (!source.hasPermission) {
            synchronized(lock) { if (!closed && LocalDataCoordinator.isCurrent(generation)) retainYear(year) }
            forgetUnauthorized()
            return
        }
        val token = synchronized(lock) {
            if (closed || !LocalDataCoordinator.isCurrent(generation)) return
            startObserving()
            retainYear(year)
            if (!force && entries[year]?.let { SystemClock.elapsedRealtime() - it.readAt < CACHE_MILLIS } == true) return
            if (pending.containsKey(year)) return
            Request(generation, revision).also { pending[year] = it }
        }
        try {
            worker.execute {
                val days = runCatching { source.read(year) }.getOrDefault(emptyMap())
                main.post {
                    if (!source.hasPermission) {
                        forgetUnauthorized()
                        return@post
                    }
                    val changed = runCatching { LocalDataCoordinator.withCurrent(token.generation) {
                        synchronized(lock) {
                            if (closed || pending[year] != token || revision != token.revision) return@synchronized false
                            pending.remove(year)
                            val previous = entries.put(year, Entry(days, SystemClock.elapsedRealtime()))
                            previous?.days != days
                        }
                    } }.getOrDefault(false)
                    synchronized(lock) { if (pending[year] == token) pending.remove(year) }
                    if (changed) onChanged()
                }
            }
        } catch (_: RejectedExecutionException) {
            synchronized(lock) { if (pending[year] == token) pending.remove(year) }
        }
    }

    fun refreshRequested() {
        if (!source.hasPermission) {
            forgetUnauthorized()
            return
        }
        val years = synchronized(lock) { requestedYears.toList() }
        years.forEach { request(it, force = true) }
    }

    fun clear() {
        synchronized(lock) {
            invalidate()
            requestedYears.clear()
            stopObserving()
        }
        main.removeCallbacks(reload)
    }

    fun close() {
        synchronized(lock) { closed = true }
        clear()
        worker.shutdownNow()
        main.removeCallbacksAndMessages(null)
    }

    private fun forgetUnauthorized() {
        val changed = synchronized(lock) {
            val hadDays = entries.values.any { it.days.isNotEmpty() }
            if (entries.isNotEmpty() || pending.isNotEmpty() || observing) invalidate()
            stopObserving()
            hadDays
        }
        main.removeCallbacks(reload)
        if (changed) main.post(onChanged)
    }

    private fun invalidate() {
        revision++
        entries.clear()
        pending.clear()
    }

    private fun retainYear(year: Int) {
        requestedYears.remove(year)
        requestedYears.add(year)
        if (requestedYears.size > MAX_CACHED_YEARS) {
            val oldest = requestedYears.first()
            requestedYears.remove(oldest)
            entries.remove(oldest)
            pending.remove(oldest)
        }
    }

    private fun startObserving() {
        if (observing) return
        observing = runCatching {
            resolver.registerContentObserver(CalendarContract.CONTENT_URI, true, observer)
        }.isSuccess
    }

    private fun stopObserving() {
        if (!observing) return
        observing = false
        runCatching { resolver.unregisterContentObserver(observer) }
    }

    private companion object {
        const val MAX_CACHED_YEARS = 6
        const val CACHE_MILLIS = 5 * 60_000L
        const val PROVIDER_CHANGE_DEBOUNCE_MILLIS = 150L
    }
}
