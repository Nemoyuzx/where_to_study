package com.nemoyu.wheretostudy.nativeapp

import java.io.IOException
import java.net.URI
import java.util.Locale
import java.util.TimeZone
import java.util.concurrent.AbstractExecutorService
import java.util.concurrent.TimeUnit
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class CampusPublicQueriesTest {
    private val now = QmplusSnapshotCodec.parseUTCDate("2026-12-13T23:30:00Z")!!.time
    private val today = "2026-12-14"

    private fun dining(): JSONObject = JSONObject("""
        {
          "schema_version":"1.0","timeZone":"Asia/Shanghai","status":"healthy",
          "serverTime":"2026-12-13T23:30:00Z","checkedAt":"2026-12-13T23:00:00Z",
          "published":"2026-08-19","source":"https://hq.bupt.edu.cn/info/1006/1096.htm",
          "notices":"https://hq.bupt.edu.cn/tzgg.htm","noticeReview":{"candidates":[]},
          "campuses":[
            {"campus":"西土城","rows":[{"hall":"学生食堂","room":"一层学一","weekdaysOnly":true,"periods":[
               {"meal":"早餐","start":"07:00","end":"09:00"},{"meal":"午餐","start":"11:00","end":"13:00"}
            ]}],"services":[
               {"category":"生活场馆","place":"澡堂","name":"澡堂二楼","aliases":"浴室 上层","location":"综合服务楼",
                "hours":[{"start":"16:30","end":"23:30"}],"source":{"label":"校内实测","url":null}},
               {"category":"商铺","place":"物美超市","selfService":true,"hours":[{"start":"07:00","end":"23:30"}]},
               {"category":"商铺","place":"瑞幸咖啡","hours":[
                  {"start":"07:00","end":"20:00","days":[1,2,3,4,5]},{"start":"07:00","end":"21:00","days":[0,6]}
               ]}
            ]},
            {"campus":"沙河","rows":[],"services":[{"category":"商铺","place":"自邮制造","reference":true,"hours":[]}]}
          ]
        }
    """.trimIndent())

    @Test fun serviceFiltersAndOpeningEstimatesFollowShanghaiTimeAndWeekdayRules() {
        val snapshot = CampusServiceSnapshot.parse(dining())
        fun select(category: String, search: String, minute: Int, date: String = today, onlyOpen: Boolean = false) =
            CampusServiceHours.select(snapshot, "西土城", category, search, onlyOpen, date, minute, now)
        assertEquals("澡堂二楼", select("生活场馆", "浴室 ２F", 17 * 60, onlyOpen = true).single().service.name)
        assertEquals(ServiceState.OPEN, select("食堂", "西土城 1楼", CampusPublicDay.clockMinutes(now)).single().state)
        val lunchtime = select("食堂", "", 9 * 60).single()
        assertEquals(ServiceState.CLOSED, lunchtime.state)
        assertEquals(ServiceChange(today, 11 * 60, true), lunchtime.next)
        assertEquals(ServiceState.CLOSED, select("食堂", "", 7 * 60, "2026-12-19").single().state)
        val self = select("商铺", "物美", 0, onlyOpen = true).single()
        assertEquals(ServiceState.OPEN, self.state)
        assertEquals(ServiceChange(today, 7 * 60, true), self.next)
        assertEquals(21 * 60, select("商铺", "瑞幸", 20 * 60, "2026-12-19").single().periods.single().end)
        assertEquals(ServiceState.UNKNOWN,
            CampusServiceHours.select(snapshot, "沙河", "全部", "", false, today, 12 * 60, now).single().state)
    }

    @Test fun uncertainHoursKeepNominalTimesAndDoNotAdvertiseOpenings() {
        val root = dining()
        val notice = JSONObject().put("title", "Fixture notice").put("published", today)
            .put("campus", "西土城").put("end", today)
        root.getJSONObject("noticeReview").getJSONArray("candidates").put(notice)
        fun forecast(snapshot: CampusServiceSnapshot, time: Long = now, date: String = today) =
            CampusServiceHours.select(snapshot, "西土城", "食堂", "", false, date, 7 * 60, time).single()
        val notified = forecast(CampusServiceSnapshot.parse(root))
        assertEquals(ServiceState.UNKNOWN, notified.state)
        assertEquals(2, notified.periods.size)
        assertNull(notified.next)
        assertEquals(ServiceState.UNKNOWN, forecast(CampusServiceSnapshot.parse(dining()), now + 4 * 60 * 60_000L).state)
        assertEquals(ServiceState.UNKNOWN, forecast(CampusServiceSnapshot.parse(dining()), date = "2027-02-01").state)
        assertEquals(ServiceState.UNKNOWN, forecast(CampusServiceSnapshot.parse(dining()), date = "2026-10-01").state)
        val unconfirmedCalendar = CampusServiceHours.select(CampusServiceSnapshot.parse(dining()),
            "西土城", "食堂", "", false, today, 7 * 60, now) { HolidayDayStatus.UNKNOWN }.single()
        assertEquals(ServiceState.UNKNOWN, unconfirmedCalendar.state)
        assertEquals(2, unconfirmedCalendar.periods.size)
        assertNull(unconfirmedCalendar.next)
    }

    @Test fun onlyOpenTemporarilyRetainsUnknownMatchesWhenNoStateCanBeDetermined() {
        val root = dining()
        root.getJSONObject("noticeReview").getJSONArray("candidates").put(JSONObject()
            .put("title", "Fixture notice").put("published", today).put("campus", "西土城").put("end", today))
        val snapshot = CampusServiceSnapshot.parse(root)
        fun select(category: String, onlyOpen: Boolean) = CampusServiceHours.select(snapshot, "西土城", category,
            "", onlyOpen, today, 7 * 60, now)
        val unknown = select("食堂", false)
        assertFalse(CampusServiceHours.canFilterOpen(unknown))
        assertEquals(unknown, select("食堂", true))
        assertEquals(2, select("食堂", true).single().periods.size)
        assertTrue(CampusServiceHours.canFilterOpen(select("全部", false)))
        assertTrue(select("全部", true).isNotEmpty())
        assertTrue(select("全部", true).all { it.state == ServiceState.OPEN })
        assertFalse(CampusServiceHours.canFilterOpen(emptyList()))
    }

    @Test fun serviceDateWindowIncludesTodayAndSixFutureDays() {
        val state = CampusServiceQueryState().apply { chosenDate = "2026-12-21" }
        val dates = state.dates(now)
        assertEquals(7, dates.size)
        assertEquals(today, dates.first())
        assertEquals("2026-12-20", dates.last())
        assertEquals(today, state.date(dates))
        assertNull(state.chosenDate)
    }

    @Test fun failedServiceRefreshMakesCachedDiningUnconfirmedUntilSuccessfulRetry() {
        val serviceWork = TestExecutor()
        var offline = false
        val repo = CampusPublicQueryRepository(
            client = CampusPublicQueries { if (offline) throw IOException("Fixture offline") else dining() },
            elapsedRealtime = { 1_000L },
            date = { today },
            dispatch = { it() },
            serviceWorker = serviceWork,
            forecastWorker = TestExecutor(),
        )
        fun select(category: String) = CampusServiceHours.select(requireNotNull(repo.serviceSnapshotForEstimation()),
            "西土城", category, "", true, today, 7 * 60, repo.serviceTime())
        try {
            repo.loadServices()
            serviceWork.runPending()
            assertEquals(ServiceState.OPEN, select("食堂").single().state)
            offline = true
            repo.loadServices(force = true)
            serviceWork.runPending()
            assertTrue(repo.services.failed)
            assertTrue(requireNotNull(repo.services.data).healthy)
            assertFalse(requireNotNull(repo.serviceSnapshotForEstimation()).healthy)
            assertEquals(ServiceState.UNKNOWN, select("食堂").single().state)
            assertTrue(select("商铺").all { it.state == ServiceState.OPEN })
            offline = false
            repo.loadServices(force = true)
            assertTrue(repo.services.loading)
            assertTrue(repo.services.failed)
            assertEquals(ServiceState.UNKNOWN, select("食堂").single().state)
            serviceWork.runPending()
            assertFalse(repo.services.failed)
            assertEquals(ServiceState.OPEN, select("食堂").single().state)
        } finally { repo.close() }
    }

    @Test fun serviceCampusChangesRetainSearchAndDateAndResetUnavailableCategory() {
        val state = CampusServiceQueryState().apply {
            campus = "西土城"
            category = "生活场馆"
            search = "自邮制造"
            chosenDate = "2026-12-15"
            onlyOpen = true
        }
        assertEquals("生活场馆", state.availableCategory(listOf("全部", "商铺", "生活场馆")))
        state.campus = "沙河"
        assertEquals("全部", state.availableCategory(listOf("全部", "商铺")))
        assertEquals("自邮制造", state.search)
        assertEquals("2026-12-15", state.chosenDate)
        assertTrue(state.onlyOpen)
    }

    @Test fun serviceStatusUsesTheCurrentBeijingMinuteOnTheSelectedDate() {
        val selectedDate = "2026-12-15"
        val snapshot = CampusServiceSnapshot.parse(dining())
        val state = CampusServiceQueryState().apply { chosenDate = selectedDate }
        val justBeforeClose = QmplusSnapshotCodec.parseUTCDate("2026-12-14T00:59:59Z")!!.time
        fun cafeteriaAt(now: Long) = CampusServiceHours.select(snapshot, "西土城", "食堂", "", false,
            state.date(listOf(today, selectedDate)), CampusPublicDay.clockMinutes(now), now).single()
        assertEquals(ServiceState.OPEN, cafeteriaAt(justBeforeClose).state)
        assertEquals(ServiceState.CLOSED, cafeteriaAt(justBeforeClose + 1_000).state)
        assertEquals(selectedDate, state.chosenDate)
    }

    @Test fun forecastRequestLimitsDatesAndMatchesReturnedCampusAndDay() {
        val seventh = ClassroomForecastRequest.create("01", "2026-12-21", today)!!
        assertEquals("where-to-study.cn", URI(seventh.url).host)
        assertEquals("/api/classrooms/forecast", URI(seventh.url).path)
        assertEquals("campus=西土城&date=2026-12-21", URI(seventh.url).query)
        listOf(today, "2026-12-13", "2026-12-22", "2026-02-30", "2026-12-15&token=ignored").forEach {
            assertNull(ClassroomForecastRequest.create("01", it, today))
        }
        assertNull(ClassroomForecastRequest.create("unknown", "2026-12-15", today))
        val request = ClassroomForecastRequest.create("04", "2026-12-15", today)!!
        assertTrue(runCatching { ClassroomForecast.parse(forecastPayload(), request) }.isFailure)
    }

    @Test fun teachingWeekChoicesMoveForwardFromTodayWithEachWeekdayOnce() {
        val dates = ClassroomForecastCalendar.forecastDays(today)
        assertEquals(listOf("周二", "周三", "周四", "周五", "周六", "周日", "周一"), dates.map(CampusPublicDay::weekdayLabel))
        assertEquals("2026-12-21", dates.last())
        val saturday = ClassroomForecastCalendar.forecastDays("2026-12-19")
        assertEquals(listOf("周日", "周一", "周二", "周三", "周四", "周五", "周六"), saturday.map(CampusPublicDay::weekdayLabel))
    }

    @Test fun forecastRequiresBothDatesInTheSamePublishedTeachingWindowAndExcludesHolidays() {
        assertNull(ClassroomForecastRequest.create("01", "2026-09-21", "2026-09-20"))
        assertNull(ClassroomForecastRequest.create("01", "2027-01-04", "2026-12-30"))
        assertNull(ClassroomForecastRequest.create("01", "2027-03-01", "2027-02-28"))
        assertNotNull(ClassroomForecastRequest.create("01", "2027-06-20", "2027-06-19"))
        assertNull(ClassroomForecastRequest.create("01", "2027-06-21", "2027-06-20"))
        assertNull(ClassroomForecastRequest.create("01", "2027-09-23", "2027-09-22"))
        assertEquals(listOf("2026-09-28", "2026-09-29", "2026-09-30"),
            ClassroomForecastCalendar.forecastDays("2026-09-24"))
        assertEquals(emptyList<String>(), ClassroomForecastCalendar.forecastDays("2027-01-02"))
        assertEquals(emptyList<String>(), ClassroomForecastCalendar.forecastDays("2027-04-04"))
        assertEquals(listOf("2027-04-06", "2027-04-07", "2027-04-08", "2027-04-09"),
            ClassroomForecastCalendar.forecastDays("2027-04-02"))
        assertEquals(listOf("2027-04-30", "2027-05-06"), ClassroomForecastCalendar.forecastDays("2027-04-29"))
        assertNull(ClassroomForecastRequest.create("01", "2027-06-09", "2027-06-08"))

        val state = PlannerQueryState("01").apply { forecastDate = "2026-12-15" }
        assertNull(state.forecastFor(today) { it == "2026-12-15" })
        assertNull(state.forecastDate)
        assertEquals(emptyList<String>(), ClassroomForecastCalendar.forecastDays(today) { it == today })
    }

    @Test fun forecastKeepsTiesUnknownAndRejectsInvalidObservationsWhilePreservingEmptyResponses() {
        val request = ClassroomForecastRequest.create("01", "2026-12-15", today)!!
        val fixture = forecastPayload()
        val room = JSONObject().put("building", "教1").put("room", "101").put("size", 80)
            .put("available_slots", JSONArray(listOf(0, 1))).put("unavailable_slots", JSONArray(listOf(2)))
            .put("predicted_slots", JSONArray(AppMetadata.slots.indices.toList()))
            .put("sample_count_by_slot", JSONArray(List(14) { if (it < 3) 2 else 0 }))
            .put("free_count_by_slot", JSONArray(List(14) {  if (it == 0) 2 else if (it == 1) 1 else 0 }))
        fixture.put("rooms", JSONArray().put(room))
        fixture.put("sample_dates", JSONArray(listOf("2026-12-08", "2026-12-01")))
        val data = ClassroomForecast.parse(fixture, request)
        assertTrue(data.hasData)
        val parsed = data.rooms.single()
        assertEquals(listOf(0), parsed.availableSlots)
        assertEquals("forecast", parsed.source)
        assertFalse(ClassroomForecast.parse(forecastPayload(), request).hasData)
        assertTrue(ClassroomForecast.parse(forecastPayload().put("is_holiday", true), request).holiday)
        fixture.put("observed_slots", JSONArray(listOf(0)))
        assertTrue(runCatching { ClassroomForecast.parse(fixture, request) }.isFailure)
        val holiday = ClassroomForecast.parse(fixture.put("is_holiday", true), request)
        assertTrue(holiday.holiday)
        assertFalse(holiday.hasData)
        assertTrue(holiday.rooms.isEmpty())
    }

    @Test fun publicClientUsesOnlyConfiguredUrlsAndDaysDoNotFollowTheDeviceTimezone() {
        val original = TimeZone.getDefault()
        val locale = Locale.getDefault()
        try {
            TimeZone.setDefault(TimeZone.getTimeZone("America/Los_Angeles"))
            Locale.setDefault(Locale.forLanguageTag("ar"))
            assertEquals(today, CampusPublicDay.date(now))
            assertEquals(listOf("2027-01-01", "2027-01-02"), CampusPublicDay.nextDays("2026-12-31", 2))
            val urls = mutableListOf<String>()
            val client = CampusPublicQueries { url ->
                urls += url
                if (url == CampusPublicQueries.SERVICES_URL) dining() else forecastPayload()
            }
            val request = ClassroomForecastRequest.create("01", "2026-12-15", today)!!
            assertTrue(client.services().healthy)
            assertFalse(client.forecast(request).hasData)
            assertEquals(listOf("https://where-to-study.cn/api/dining-hours", request.url), urls)
        } finally {
            Locale.setDefault(locale)
            TimeZone.setDefault(original)
        }
    }

    @Test fun forecastsMergeMatchingFlightsAndCacheOnlyTheMatchingDateAndCampus() {
        val forecastWork = TestExecutor()
        val serviceWork = TestExecutor()
        val publications = ArrayDeque<() -> Unit>()
        val urls = mutableListOf<String>()
        val first = ClassroomForecastRequest.create("01", "2026-12-15", today)!!
        val otherCampus = ClassroomForecastRequest.create("04", "2026-12-16", today)!!
        var elapsed = 10L
        val repo = CampusPublicQueryRepository(
            client = CampusPublicQueries { url ->
                urls += url
                when (url) {
                    CampusPublicQueries.SERVICES_URL -> dining()
                    otherCampus.url -> forecastPayload().put("date", otherCampus.date).put("campus_name", otherCampus.campus.name)
                    else -> forecastPayload()
                }
            },
            elapsedRealtime = { elapsed },
            date = { today },
            dispatch = { publications.addLast(it) },
            serviceWorker = serviceWork,
            forecastWorker = forecastWork,
        )
        try {
            repo.loadForecast(first)
            forecastWork.runPending()
            repo.loadForecast(otherCampus)
            repo.loadForecast(first)
            repo.loadForecast(null)
            repo.loadForecast(first)
            repo.loadServices()
            serviceWork.runPending()
            assertEquals(1, forecastWork.pending.size)
            assertTrue(repo.forecast(first).loading)
            assertNull(repo.forecast(first).data)
            assertTrue(repo.forecast(otherCampus).loading)
            forecastWork.runPending()
            publications.removeLast().invoke()
            assertNotNull(repo.forecast(otherCampus).data)
            assertTrue(repo.forecast(first).loading)
            publications.removeFirst().invoke()
            assertFalse(repo.forecast(first).loading)
            assertNotNull(repo.forecast(first).data)
            assertNotSame(repo.forecast(first).data, repo.forecast(otherCampus).data)
            assertFalse(repo.forecast(otherCampus).loading)
            publications.removeFirst().invoke()
            assertNotNull(repo.services.data)
            assertEquals(listOf(first.url, CampusPublicQueries.SERVICES_URL, otherCampus.url), urls)
            repo.loadForecast(otherCampus)
            repo.loadForecast(first)
            assertTrue(forecastWork.pending.isEmpty())
            elapsed += 5 * 60_000L
            repo.loadForecast(first)
            repo.loadForecast(first, force = true)
            assertEquals(1, forecastWork.pending.size)
            forecastWork.runPending()
            publications.removeFirst().invoke()
            repo.loadForecast(first, force = true)
            assertEquals(1, forecastWork.pending.size)
            forecastWork.runPending()
            publications.removeFirst().invoke()
            assertEquals(3, urls.count { it == first.url })
            assertEquals(1, urls.count { it == otherCampus.url })
        } finally {
            repo.close()
        }
    }

    @Test fun forecastCrossingMidnightCannotRemainLoadingOrBecomeTodaysResult() {
        val forecastWork = TestExecutor()
        val publications = ArrayDeque<() -> Unit>()
        var day = today
        val request = ClassroomForecastRequest.create("01", "2026-12-15", day)!!
        val repo = CampusPublicQueryRepository(client = CampusPublicQueries { forecastPayload() },
            elapsedRealtime = { 20 }, date = { day }, dispatch = { publications.addLast(it) },
            serviceWorker = TestExecutor(), forecastWorker = forecastWork)
        try {
            val planner = PlannerQueryState("01").apply { forecastDate = request.date }
            val refreshGate = PlannerClassroomRefreshGate(day)
            assertEquals(request, planner.forecastFor(day))
            repo.loadForecast(request)
            forecastWork.runPending()
            assertTrue(repo.forecast(request).loading)
            day = "2026-12-15"
            assertNull(planner.forecastFor(day))
            assertNull(planner.forecastDate)
            assertTrue(refreshGate.claim(day, campusID = planner.campusID, showsToday = planner.forecastDate == null, allowsAutomaticRefresh = true,
                usesSampleData = false, cachedDay = today, generation = 0L))
            assertFalse(refreshGate.claim(day, campusID = planner.campusID, showsToday = true, allowsAutomaticRefresh = true,
                usesSampleData = false, cachedDay = today, generation = 0L))
            publications.removeFirst().invoke()
            assertFalse(repo.forecast(request).loading)
            assertNull(repo.forecast(request).data)
            repo.loadForecast(request)
            assertTrue(forecastWork.pending.isEmpty())
        } finally {
            repo.close()
        }
    }

    @Test fun slowOrFailedServiceRefreshPreservesMonotonicBeijingTimeAndDropsExpiredDate() {
        val serviceWork = TestExecutor()
        var elapsed = 1_000L
        var serverTime: String? = "2026-12-14T15:59:59Z"
        val repo = CampusPublicQueryRepository(
            client = CampusPublicQueries { dining().put("serverTime", serverTime ?: throw IOException("Fixture offline")) },
            elapsedRealtime = { elapsed },
            date = { today },
            dispatch = { it() },
            serviceWorker = serviceWork,
            forecastWorker = TestExecutor(),
        )
        val filters = CampusServiceQueryState().apply {
            chosenDate = today
        }
        try {
            repo.loadServices()
            serviceWork.runPending()
            assertEquals(1_000L, CampusPublicDay.untilNextDay(repo.serviceTime()))
            assertEquals(today, CampusPublicDay.date(repo.serviceTime()))
            elapsed = 2_000L
            val midnight = repo.serviceTime()
            assertEquals("2026-12-15", CampusPublicDay.date(midnight))
            val dates = listOf("2026-12-15", "2026-12-16")
            assertEquals("2026-12-15", filters.date(dates))
            assertNull(filters.chosenDate)
            assertEquals(0, CampusPublicDay.clockMinutes(midnight))
            serverTime = "2026-12-14T15:59:57Z"
            repo.loadServices(force = true)
            serviceWork.runPending()
            assertEquals(midnight, repo.serviceTime())
            serverTime = null
            elapsed += 60_000
            repo.loadServices(force = true)
            serviceWork.runPending()
            assertTrue(repo.services.failed)
            assertNotNull(repo.services.data)
            assertEquals(midnight + 60_000, repo.serviceTime())
            assertEquals(1, CampusPublicDay.clockMinutes(repo.serviceTime()))
        } finally {
            repo.close()
        }
    }

    @Test fun forecastRefreshFailureRetainsOnlyTheMatchingSuccessfulResult() {
        val forecastWork = TestExecutor()
        var offline = false
        val repo = CampusPublicQueryRepository(
            client = CampusPublicQueries { if (offline) throw IOException("Fixture offline") else forecastPayload() },
            elapsedRealtime = { 50 },
            date = { today },
            dispatch = { it() },
            forecastWorker = forecastWork,
            serviceWorker = TestExecutor(),
        )
        try {
            val original = ClassroomForecastRequest.create("01", "2026-12-15", today)!!
            val another = ClassroomForecastRequest.create("04", "2026-12-15", today)!!
            repo.loadForecast(original)
            forecastWork.runPending()
            val successful = repo.forecast(original).data
            offline = true
            repo.loadForecast(another)
            forecastWork.runPending()
            assertTrue(repo.forecast(another).failed)
            assertNull(repo.forecast(another).data)
            repo.loadForecast(original, force = true)
            forecastWork.runPending()
            assertTrue(repo.forecast(original).failed)
            assertSame(successful, repo.forecast(original).data)
        } finally {
            repo.close()
        }
    }

    @Test fun serverHolidaySuppressesForecastForThatDateEvenAfterSwitchingCampus() {
        val forecastWork = TestExecutor()
        var requests = 0
        val repo = CampusPublicQueryRepository(
            client = CampusPublicQueries { requests++; forecastPayload().put("is_holiday", true) },
            elapsedRealtime = { 50 },
            date = { today },
            dispatch = { it() },
            forecastWorker = forecastWork,
            serviceWorker = TestExecutor(),
        )
        try {
            val original = ClassroomForecastRequest.create("01", "2026-12-15", today)!!
            val another = ClassroomForecastRequest.create("04", "2026-12-15", today)!!
            repo.loadForecast(original)
            forecastWork.runPending()
            assertTrue(repo.forecastReportedHoliday(today, original.date))
            repo.loadForecast(null)
            repo.loadForecast(another, force = true)
            forecastWork.runPending()
            assertEquals(1, requests)
            assertNull(repo.forecast(another).data)
            val planner = PlannerQueryState("04").apply { forecastDate = another.date }
            assertNull(planner.forecastFor(today) { repo.forecastReportedHoliday(today, it) })
            assertNull(planner.forecastDate)
        } finally {
            repo.close()
        }
    }

    @Test fun serverHolidayDiscardsAPreviouslyCompletedOrInFlightOtherCampusResult() {
        val work = TestExecutor()
        val publications = ArrayDeque<() -> Unit>()
        val first = ClassroomForecastRequest.create("01", "2026-12-15", today)!!
        val another = ClassroomForecastRequest.create("04", first.date, today)!!
        val repo = CampusPublicQueryRepository(client = CampusPublicQueries { url ->
            if (url == first.url) forecastPayload().put("is_holiday", true)
            else forecastPayload().put("campus_name", another.campus.name)
        }, elapsedRealtime = { 1 }, date = { today }, dispatch = { publications.addLast(it) },
            forecastWorker = work, serviceWorker = TestExecutor())
        try {
            repo.loadForecast(first)
            repo.loadForecast(another)
            work.runPending()
            publications.removeLast().invoke()
            assertNotNull(repo.forecast(another).data)
            publications.removeFirst().invoke()
            assertTrue(repo.forecastReportedHoliday(today, first.date))
            assertNull(repo.forecast(another).data)
            repo.loadForecast(another, force = true)
            assertTrue(work.pending.isEmpty())
        } finally { repo.close() }
    }

    private class TestExecutor : AbstractExecutorService() {
        val pending = ArrayDeque<Runnable>()
        private var stopped = false
        override fun execute(command: Runnable) { pending.addLast(command) }
        override fun shutdown() { stopped = true }
        override fun shutdownNow(): List<Runnable> = pending.toList().also { shutdown(); pending.clear() }
        override fun isShutdown(): Boolean = stopped
        override fun isTerminated(): Boolean = stopped
        override fun awaitTermination(timeout: Long, unit: TimeUnit): Boolean = stopped
        fun runPending() { while (pending.isNotEmpty()) pending.removeFirst().run() }
    }

    private fun forecastPayload() = JSONObject("""
        {"today":"2026-12-14","date":"2026-12-15","campus_name":"西土城",
        "is_holiday":false,"observed_at":null,"observed_slots":[],"sample_dates":[],"lookback_weeks":8,"rooms":[]}
    """.trimIndent())
}
