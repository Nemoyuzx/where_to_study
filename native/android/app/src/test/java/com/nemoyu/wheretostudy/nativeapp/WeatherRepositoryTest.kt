package com.nemoyu.wheretostudy.nativeapp

import org.junit.Assert.*
import org.junit.Test
import java.io.IOException
import java.time.Instant
import java.util.concurrent.CountDownLatch
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong

class WeatherRepositoryTest {
    private val midnight = Instant.parse("2026-12-20T16:00:00Z").toEpochMilli()
    private val yesterday = "2026-12-20"
    private val today = "2026-12-21"

    @Test fun weatherCachesEachCampusOnlyUntilBeijingMidnightAndSupportsForceRefresh() {
        val now = AtomicLong(midnight - 1)
        val publications = LinkedBlockingQueue<() -> Unit>()
        val requests = mutableListOf<Pair<String, String>>()
        val repo = WeatherRepository(usesSampleData = false, nowMillis = now::get, dispatch = { publications.add(it) },
            fetchOverride = { campus ->
                val date = CampusPublicDay.date(now.get())
                requests += campus to date
                weather(campus, date)
            })
        try {
            repo.load("01", onComplete = {})
            publication(publications).invoke()
            assertEquals(yesterday, repo.weather("01")?.days?.first()?.date)
            repo.load("01", onComplete = { fail("Same-day cache should be reused") })
            repo.load("04", onComplete = {})
            publication(publications).invoke()
            assertEquals(yesterday, repo.weather("04")?.days?.first()?.date)
            assertEquals(listOf("01" to yesterday, "04" to yesterday), requests)

            now.set(midnight)
            assertNull(repo.weather("01"))
            assertNull(repo.weather("04"))
            repo.load("01", onComplete = {})
            publication(publications).invoke()
            assertEquals(listOf(today, "2026-12-22"), repo.weather("01")?.days?.map(CampusWeatherDay::date))
            repo.load("01", force = true, onComplete = {})
            publication(publications).invoke()
            assertEquals(listOf("01" to yesterday, "04" to yesterday, "01" to today, "01" to today), requests)
        } finally {
            repo.close()
        }
    }

    @Test fun delayedPreviousDaySuccessOrFailureCannotAffectTheNewDay() {
        for (fails in listOf(false, true)) {
            val now = AtomicLong(midnight - 1)
            val publications = LinkedBlockingQueue<() -> Unit>()
            val oldStarted = CountDownLatch(1)
            val finishOld = CountDownLatch(1)
            val newStarted = CountDownLatch(1)
            val finishNew = CountDownLatch(1)
            val requests = AtomicInteger()
            val repo = WeatherRepository(usesSampleData = false, nowMillis = now::get, dispatch = { publications.add(it) },
                fetchOverride = { campus ->
                    if (requests.incrementAndGet() == 1) {
                        oldStarted.countDown()
                        check(finishOld.await(5, TimeUnit.SECONDS))
                        if (fails) throw IOException("Yesterday's network failure")
                        weather(campus, yesterday)
                    } else {
                        newStarted.countDown()
                        check(finishNew.await(5, TimeUnit.SECONDS))
                        weather(campus, today)
                    }
                })
            try {
                repo.load("01", onComplete = { fail("Yesterday's response must not publish") })
                assertTrue(oldStarted.await(5, TimeUnit.SECONDS))
                repo.load("01", force = true, onComplete = { fail("Same in-flight query must be reused") })
                repo.load("04", onComplete = { fail("Queued previous-day query must not publish") })
                assertTrue(repo.isLoading("01"))
                now.set(midnight)
                assertFalse(repo.isLoading("01"))
                assertFalse(repo.isLoading("04"))
                assertNull(repo.weather("01"))
                assertNull(repo.error("01"))
                repo.load("01", onComplete = {})
                assertTrue(repo.isLoading("01"))
                finishOld.countDown()
                assertTrue(newStarted.await(5, TimeUnit.SECONDS))
                assertTrue(publications.isEmpty())
                assertTrue(repo.isLoading("01"))
                assertNull(repo.weather("01"))
                assertNull(repo.error("01"))
                finishNew.countDown()
                publication(publications).invoke()
                assertFalse(repo.isLoading("01"))
                assertEquals(today, repo.weather("01")?.days?.first()?.date)
                assertEquals(2, requests.get())
            } finally {
                finishOld.countDown()
                finishNew.countDown()
                repo.close()
            }
        }
    }

    @Test fun yesterdayErrorAndQueuedCallbackExpireAndStaleProviderDatesCanBeRetried() {
        val now = AtomicLong(midnight - 1)
        val requests = AtomicInteger()
        val publications = LinkedBlockingQueue<() -> Unit>()
        val repo = WeatherRepository(usesSampleData = false, nowMillis = now::get, dispatch = { publications.add(it) },
            fetchOverride = { campus ->
                when (requests.incrementAndGet()) {
                    1 -> throw IOException("Yesterday's error")
                    2 -> weather(campus, yesterday)
                    else -> weather(campus, today)
                }
            })
        try {
            repo.load("01", onComplete = { fail("Previous-day callback must expire") })
            val yesterdayPublication = publication(publications)
            assertEquals("Yesterday's error", repo.error("01"))
            now.set(midnight)
            assertNull(repo.error("01"))
            yesterdayPublication.invoke()
            repo.load("01", onComplete = {})
            publication(publications).invoke()
            assertNull(repo.weather("01"))
            assertEquals("天气数据缺少今日或明日信息。", repo.error("01"))
            repo.load("01", force = true, onComplete = {})
            publication(publications).invoke()
            assertEquals(today, repo.weather("01")?.days?.first()?.date)
            assertNull(repo.error("01"))
        } finally {
            repo.close()
        }
    }

    private fun publication(queue: LinkedBlockingQueue<() -> Unit>): () -> Unit =
        requireNotNull(queue.poll(5, TimeUnit.SECONDS)) { "Weather request did not publish" }

    private fun weather(campus: String, date: String): CampusWeather = CampusWeather(
        campus, "fixture", "fixture", "晴", 20, "fixture",
        (listOf(date) + CampusPublicDay.nextDays(date, 1)).map {
            CampusWeatherDay(it, "", "晴", "晴", 25, 15, 0)
        },
    )
}
