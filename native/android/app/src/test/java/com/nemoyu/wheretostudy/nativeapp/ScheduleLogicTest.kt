package com.nemoyu.wheretostudy.nativeapp

import java.io.ByteArrayInputStream
import java.net.HttpURLConnection
import java.net.URI
import java.util.Calendar
import java.util.TimeZone
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ScheduleLogicTest {
    @Test fun mixedParityUsesEachPartAndExplicitWeeksTakePrecedence() {
        fun weeks(text: String, details: String = ""): List<Int> {
            val course = JSONObject().put("courseName", "Demo").put("classWeek", text)
                .put("classWeekDetails", details).put("classTime", "1030405").put("weekDay", "1")
            val curriculum = JSONObject().put("code", 1).put("data",
                org.json.JSONArray().put(JSONObject().put("item", org.json.JSONArray().put(course))))
            return SjdScheduleParser.parse(JSONObject("""{"code":1,"data":[{}]}"""), curriculum,
                "2026-2027-1", "2026-09-07", "2026-08-24T12:00:00+08:00").courses.first().weekNumbers
        }
        assertEquals((1..6).toList(), weeks("1-5(单),2-6(双)"))
        assertEquals(listOf(1, 3, 5, 6), weeks("1-5（单），6周，5"))
        assertEquals(listOf(2, 4, 6), weeks("2-6双"))
        assertEquals(listOf(5, 7), weeks("1-5(单),2-6(双)", "7,5,7"))
        assertEquals((1..6).toList(), weeks("", "1-5(单),2-6(双)"))
        assertEquals((1..17 step 2).toList(), weeks("", "1-17单"))
        assertEquals(listOf(1, 3), weeks("2–6", "[第1周、 第3周， 第1周]"))
        assertEquals(listOf(2, 3, 4), weeks("2-4", "5,54"))
        assertEquals(listOf(2, 3, 4), weeks("", "1-999999999999999999,2-4"))
        assertEquals(listOf(9, 10), weeks("9-10", "2-6"))
    }

    @Test
    fun appLanguagePreferenceOffersSystemAndAllThirteenSupportedLanguages() {
        assertEquals(
            listOf("system", "zh-Hans", "zh-Hant", "en", "ja", "es", "pt", "ar", "ru", "tr", "th", "ms", "vi", "id"),
            AppLanguage.entries.map(AppLanguage::code),
        )
    }

    @Test
    fun applicationTypographyMovesEverySpSizeDownOneScaleStep() {
        assertEquals(0.92f, AppTypography.adjustedFontScale(1f), 0.0001f)
        assertEquals(1.84f, AppTypography.adjustedFontScale(2f), 0.0001f)
        assertEquals(0.736f, AppTypography.adjustedFontScale(0.8f), 0.0001f)
    }

    @Test
    fun teachingCalendarSessionStateKeepsDateModeAndExpansionAcrossPageRebuilds() {
        val date = Calendar.getInstance(TimeZone.getTimeZone("Asia/Shanghai")).apply {
            set(2026, Calendar.SEPTEMBER, 18, 12, 0, 0)
            set(Calendar.MILLISECOND, 0)
        }
        val state = TeachingCalendarSessionState(
            selectedDateMillis = date.timeInMillis,
            selectedModeName = TeachingCalendarMode.MONTH.name,
            monthExpanded = false,
            initialDayWeekAgendaExpanded = false,
        )

        assertEquals(date.timeInMillis, state.selectedDate.timeInMillis)
        assertEquals(TeachingCalendarMode.MONTH, state.selectedMode)
        assertFalse(state.monthExpanded)
        assertFalse(state.dayWeekAgendaExpanded)
        state.dayWeekAgendaExpanded = true
        assertTrue(state.dayWeekAgendaExpanded)
        state.updateAllDayScrollX("2026-09-18", 156)
        assertEquals(156, state.savedAllDayScrollX("2026-09-18"))
        assertEquals(0, state.savedAllDayScrollX("2026-09-19"))
        state.updateAllDayScrollX("2026-09-19", -15)
        assertEquals(0, state.savedAllDayScrollX("2026-09-19"))
        state.updateMonthDetailsScroll("2026-09-18", 320)
        assertEquals(320, state.savedMonthDetailsScrollY("2026-09-18"))
        assertEquals(0, state.savedMonthDetailsScrollY("2026-09-19"))
        assertEquals(
            TeachingCalendarMode.WEEK,
            TeachingCalendarSessionState(selectedModeName = "unknown").selectedMode,
        )
    }

    @Test
    fun campusBuildingCatalogKeepsEveryOriginalBuildingVisible() {
        assertEquals(listOf("教1", "教2", "教3", "教4", "主楼"), AppMetadata.buildings("01"))
        assertEquals(
            listOf(
                "综合教学楼N",
                "综合教学楼S",
                "教学实验综合楼N",
                "教学实验综合楼S",
                "智慧教学楼",
            ),
            AppMetadata.buildings("04"),
        )
        assertTrue(AppMetadata.buildings("unknown").isEmpty())
    }

    @Test
    fun sjdTransportUsesHttps() {
        assertEquals("https://jwglweixin.bupt.edu.cn", SjdApiClient.ORIGIN)
        assertTrue(SjdApiClient.ORIGIN.startsWith("https://"))
    }

    @Test
    fun sjdRedirectPolicyAllowsOnlySameHttpsOriginAndPort() {
        val current = URI.create("${SjdApiClient.ORIGIN}/bjyddx/login")

        assertEquals(
            URI.create("${SjdApiClient.ORIGIN}/bjyddx/student/curriculum?week=all"),
            SjdRedirectPolicy.resolve(
                current,
                "/bjyddx/student/curriculum?week=all",
                redirectsFollowed = 0,
            ),
        )
        assertEquals(
            URI.create("https://JWGLWEIXIN.BUPT.EDU.CN:443/bjyddx/todayClassrooms?campusId=01"),
            SjdRedirectPolicy.resolve(
                current,
                "https://JWGLWEIXIN.BUPT.EDU.CN:443/bjyddx/todayClassrooms?campusId=01",
                redirectsFollowed = 1,
            ),
        )
    }

    @Test
    fun sjdRedirectPolicyRejectsCrossOriginAndUnsafeTargets() {
        val current = URI.create("${SjdApiClient.ORIGIN}/bjyddx/login")
        listOf(
            "http://jwglweixin.bupt.edu.cn/bjyddx/login",
            "https://example.com/bjyddx/login",
            "https://jwglweixin.bupt.edu.cn.example.com/bjyddx/login",
            "https://jwglweixin.bupt.edu.cn:/bjyddx/login",
            "https://jwglweixin.bupt.edu.cn:444/bjyddx/login",
            "https://user@jwglweixin.bupt.edu.cn/bjyddx/login",
        ).forEach { location ->
            assertSjdError("移动教务拒绝了不安全的重定向。") {
                SjdRedirectPolicy.resolve(current, location, redirectsFollowed = 0)
            }
        }
    }

    @Test
    fun sjdRedirectPolicyRejectsInvalidAndExcessiveRedirects() {
        val current = URI.create("${SjdApiClient.ORIGIN}/bjyddx/login")

        listOf<String?>(null, "", "http://[").forEach { location ->
            assertSjdError("移动教务返回了无效的重定向地址。") {
                SjdRedirectPolicy.resolve(current, location, redirectsFollowed = 0)
            }
        }
        assertSjdError("移动教务重定向次数过多。") {
            SjdRedirectPolicy.resolve(
                current,
                "/bjyddx/login",
                redirectsFollowed = SjdRedirectPolicy.maxRedirects,
            )
        }
    }

    @Test
    fun sjdRedirectPolicyConvertsPostForLegacyAndSeeOtherRedirects() {
        listOf(
            HttpURLConnection.HTTP_MOVED_PERM,
            HttpURLConnection.HTTP_MOVED_TEMP,
            HttpURLConnection.HTTP_SEE_OTHER,
        ).forEach { status ->
            assertEquals(
                SjdRedirectRequest("GET", preserveBody = false),
                SjdRedirectPolicy.followUp(status, "POST"),
            )
        }
    }

    @Test
    fun sjdRedirectPolicyPreservesMethodAndBodyForTemporaryAndPermanentRedirects() {
        listOf(307, 308).forEach { status ->
            assertEquals(
                SjdRedirectRequest("POST", preserveBody = true),
                SjdRedirectPolicy.followUp(status, "POST"),
            )
        }
        assertEquals(
            SjdRedirectRequest("HEAD", preserveBody = true),
            SjdRedirectPolicy.followUp(HttpURLConnection.HTTP_SEE_OTHER, "HEAD"),
        )
        assertEquals(
            SjdRedirectRequest("GET", preserveBody = true),
            SjdRedirectPolicy.followUp(HttpURLConnection.HTTP_MOVED_TEMP, "GET"),
        )
    }

    @Test
    fun sjdResponseReaderAcceptsNormalPayload() {
        val payload = "{\"code\":1,\"message\":\"正常\"}"
        val bytes = payload.toByteArray(Charsets.UTF_8)

        assertEquals(
            payload,
            SjdResponseReader.read(ByteArrayInputStream(bytes), bytes.size.toLong()),
        )
    }

    @Test
    fun sjdResponseReaderRejectsActualBytesBeyondLimit() {
        assertSjdError("移动教务返回的数据超过大小限制。") {
            SjdResponseReader.read(
                ByteArrayInputStream(ByteArray(SjdInputLimits.maxResponseBytes + 1)),
                declaredLength = -1L,
            )
        }
    }

    @Test
    fun sjdResponseReaderRejectsDeclaredLengthBeyondLimit() {
        assertSjdError("移动教务返回的数据超过大小限制。") {
            SjdResponseReader.read(
                ByteArrayInputStream(byteArrayOf()),
                declaredLength = SjdInputLimits.maxResponseBytes + 1L,
            )
        }
    }

    @Test
    fun weekNumberUsesTermStartDate() {
        val zone = TimeZone.getTimeZone("Asia/Shanghai")
        val start = Calendar.getInstance(zone).apply { set(2026, Calendar.MARCH, 2, 0, 0, 0) }
        val target = Calendar.getInstance(zone).apply { set(2026, Calendar.MARCH, 16, 0, 0, 0) }

        assertEquals(3, ScheduleLogic.weekNumber(start, target))
    }

    @Test
    fun weekNumberBeforeTermIsZero() {
        val zone = TimeZone.getTimeZone("Asia/Shanghai")
        val start = Calendar.getInstance(zone).apply { set(2026, Calendar.MARCH, 2, 0, 0, 0) }
        val target = Calendar.getInstance(zone).apply { set(2026, Calendar.MARCH, 1, 0, 0, 0) }

        assertEquals(0, ScheduleLogic.weekNumber(start, target))
    }

    @Test
    fun sharedSjdFixturesMatchScheduleContract() {
        val expected = ScheduleJsonCodec.decode(fixture("schedule.json"))
        val actual = SjdScheduleParser.parse(
            current = JSONObject(fixture("sjd-current-week.json")),
            curriculum = JSONObject(fixture("sjd-curriculum.json")),
            fallbackTermID = "unused-term",
            fallbackTermStartDate = "2000-01-03",
            fetchedAt = expected.fetchedAt,
        )

        assertEquals(expected, actual)
        assertTrue(actual.courses.all { it.examWeekNumbers.isEmpty() })
    }

    @Test
    fun scheduleParserUsesAutomaticFallbackOnlyWhenResponseMetadataIsMissing() {
        val actual = SjdScheduleParser.parse(
            current = JSONObject("""{"code":1,"data":[{}]}"""),
            curriculum = JSONObject(fixture("sjd-curriculum.json")),
            fallbackTermID = "2026-2027-1",
            fallbackTermStartDate = "2026-08-31",
            fetchedAt = "2026-08-24T12:00:00+08:00",
        )

        assertEquals("2026-2027-1", actual.termID)
        assertEquals("2026-08-31", actual.termStartDate)
    }

    @Test
    fun scheduleParserReadsTopInfoAndInfersStartFromWeekZero() {
        val actual = SjdScheduleParser.parse(
            current = JSONObject(fixture("sjd-before-first-week.json")),
            curriculum = JSONObject(fixture("sjd-curriculum.json")),
            fallbackTermID = "fallback-term",
            fallbackTermStartDate = "2000-01-03",
            fetchedAt = "2026-08-24T12:00:00+08:00",
        )

        assertEquals("2026-2027-1", actual.termID)
        assertEquals("2026-08-31", actual.termStartDate)
    }

    @Test
    fun scheduleParserPrefersDateWeekAndNormalizesSundayZero() {
        val current = JSONObject(
            """{
                "code": 1,
                "data": [{
                    "week": "9",
                    "topInfo": [{"semesterId":"2026-2027-1","week":"9"}],
                    "date": [{"mxrq":"2026-08-30","xqid":"0","zc":"0"}]
                }]
            }""".trimIndent(),
        )
        val actual = SjdScheduleParser.parse(
            current = current,
            curriculum = JSONObject(fixture("sjd-curriculum.json")),
            fallbackTermID = "fallback-term",
            fallbackTermStartDate = "2000-01-03",
            fetchedAt = "2026-08-24T12:00:00+08:00",
        )

        assertEquals("2026-2027-1", actual.termID)
        assertEquals("2026-08-31", actual.termStartDate)
    }

    @Test
    fun scheduleRoomNormalizationKeepsThreeDigitAndDualDoorRooms() {
        assertEquals("335", SjdScheduleParser.normalizeCourseRoom("3-335"))
        assertEquals("101", SjdScheduleParser.normalizeCourseRoom("教1-101"))
        assertEquals("202-203", SjdScheduleParser.normalizeCourseRoom("202-203"))
        assertEquals("217-218", SjdScheduleParser.normalizeCourseRoom("217-218"))
    }

    @Test
    fun scheduleCodecRoundTripsSharedFixture() {
        val expected = ScheduleJsonCodec.decode(fixture("schedule.json"))

        assertEquals(expected, ScheduleJsonCodec.decode(ScheduleJsonCodec.encode(expected)))
    }

    @Test
    fun sharedClassroomFixturesMatchCacheContract() {
        val expected = ClassroomsJsonCodec.decode(fixture("classrooms.json"))
        val actual = SjdClassroomParser.parse(
            payloads = mapOf(
                "01" to JSONObject(fixture("sjd-classrooms-xitucheng.json")),
                "04" to JSONObject(fixture("sjd-classrooms-shahe.json")),
            ),
            targetDate = expected.targetDate,
            fetchedAt = expected.fetchedAt,
        )

        assertEquals(expected, actual)
    }

    @Test
    fun classroomCodecRoundTripsSharedFixture() {
        val expected = ClassroomsJsonCodec.decode(fixture("classrooms.json"))

        assertEquals(expected, ClassroomsJsonCodec.decode(ClassroomsJsonCodec.encode(expected)))
    }

    @Test
    fun sharedHolidayFixtureMatchesContract() {
        val expected = HolidaysJsonCodec.decode(fixture("holidays.json"))
        val actual = HolidaySourceParser.parse(
            payload = JSONObject(fixture("holiday-source.json")),
            year = expected.year,
            source = expected.source,
            fetchedAt = expected.fetchedAt,
        )

        assertEquals(expected, actual)
    }

    @Test
    fun holidayCodecRoundTripsSharedFixture() {
        val expected = HolidaysJsonCodec.decode(fixture("holidays.json"))

        assertEquals(expected, HolidaysJsonCodec.decode(HolidaysJsonCodec.encode(expected)))
    }

    @Test
    fun holidayResponseReaderEnforcesDeclaredAndActualByteLimits() {
        val limit = HolidayInputLimits.maxResponseBytes
        val exactLimit = ByteArray(limit) { 'a'.code.toByte() }

        assertEquals(
            limit,
            HolidayResponseReader.read(ByteArrayInputStream(exactLimit), limit.toLong()).length,
        )
        assertHolidayError("节假日服务返回的数据超过大小限制。") {
            HolidayResponseReader.read(ByteArrayInputStream(byteArrayOf()), (limit + 1L))
        }
        assertHolidayError("节假日服务返回的数据超过大小限制。") {
            HolidayResponseReader.read(ByteArrayInputStream(ByteArray(limit + 1)), -1L)
        }
    }

    @Test
    fun holidayResponseReaderRejectsInvalidUtf8WithLocalizedMessage() {
        assertHolidayError("节假日服务返回的数据编码不正确。") {
            HolidayResponseReader.read(
                ByteArrayInputStream(byteArrayOf(0xC3.toByte(), 0x28)),
                declaredLength = 2L,
            )
        }
    }

    @Test
    fun holidayParserRejectsTooManyRecords() {
        val payload = JSONArray().apply {
            repeat(HolidayInputLimits.maxRecords + 1) { index ->
                put(holidayRecord("假期$index", "2026-01-01"))
            }
        }

        assertHolidayError("节假日服务返回的记录数量超过限制。") {
            parseHolidays(payload)
        }
    }

    @Test
    fun holidayParserRejectsOverlongNames() {
        val overlongName = holidayRecord(
            name = "假".repeat(HolidayInputLimits.maxNameLength + 1),
            date = "2026-01-01",
        )
        assertHolidayError("节假日服务返回的名称超过长度限制。") {
            parseHolidays(JSONArray().put(overlongName))
        }
    }

    @Test
    fun holidayParserRequiresStrictContractDates() {
        listOf("2026-1-01", "2026-02-30").forEach { invalidDate ->
            assertHolidayError("节假日服务返回的日期格式不正确。") {
                parseHolidays(JSONArray().put(holidayRecord("假期", invalidDate)))
            }
        }

    }

    @Test
    fun holidayParserRejectsMismatchedPayloadYearAndRegion() {
        assertHolidayError("节假日数据年份与请求不一致。") {
            parseHolidays(JSONArray(), payloadYear = 2025)
        }
        assertHolidayError("节假日数据区域不正确。") {
            parseHolidays(JSONArray(), region = "JP")
        }
    }

    @Test
    fun holidayParserRejectsItemOutsideRequestedYear() {
        assertHolidayError("节假日数据包含其他年份的日期。") {
            parseHolidays(
            JSONArray().put(
                holidayRecord(
                    name = "跨年假期",
                    date = "2025-12-31",
                ),
            ),
            )
        }
    }

    @Test
    fun holidayFailureCooldownBlocksRetryButAllowsForceAndClearsOnSuccess() {
        var now = 1_000L
        val cooldown = HolidayFailureCooldown(cooldownMillis = 100L) { now }

        assertTrue(cooldown.shouldAttempt(2026, force = false))
        cooldown.recordFailure(2026)
        assertFalse(cooldown.shouldAttempt(2026, force = false))
        assertTrue(cooldown.shouldAttempt(2026, force = true))
        assertTrue(cooldown.shouldAttempt(2027, force = false))

        now += 99L
        assertFalse(cooldown.shouldAttempt(2026, force = false))
        now += 1L
        assertTrue(cooldown.shouldAttempt(2026, force = false))

        cooldown.recordFailure(2026)
        cooldown.recordSuccess(2026)
        assertTrue(cooldown.shouldAttempt(2026, force = false))

        cooldown.recordFailure(2026)
        cooldown.clear()
        assertTrue(cooldown.shouldAttempt(2026, force = false))

        cooldown.recordFailure(2028, unpublished = true)
        assertFalse(cooldown.shouldAttempt(2028, force = true))
        now += HolidayFailureCooldown.UNPUBLISHED_COOLDOWN_MILLIS - 1L
        assertFalse(cooldown.shouldAttempt(2028, force = false))
        now += 1L
        assertTrue(cooldown.shouldAttempt(2028, force = false))

        cooldown.recordFailure(2028, unpublished = true)
        now -= 1L
        assertTrue(cooldown.shouldAttempt(2028, force = false))
    }

    @Test
    fun holidayObserversOnlyNotifyRegisteredPages() {
        val observers = HolidayObserverRegistry()
        val firstOwner = Any()
        val secondOwner = Any()
        var firstCalls = 0
        var secondCalls = 0
        observers.add(firstOwner) { firstCalls += 1 }
        observers.add(secondOwner) { secondCalls += 1 }

        observers.snapshot().forEach { it() }
        observers.remove(firstOwner)
        observers.snapshot().forEach { it() }
        observers.clear()
        observers.snapshot().forEach { it() }

        assertEquals(1, firstCalls)
        assertEquals(2, secondCalls)
    }

    @Test
    fun timelineKeepsHourAndCourseSlotCoordinatesIndependent() {
        assertEquals(0f, CalendarTimelineLogic.position(8 * 60))
        assertEquals(0.5f, CalendarTimelineLogic.position(15 * 60))
        assertEquals(1f, CalendarTimelineLogic.position(22 * 60))
        assertEquals(9 * 60 + 50, CalendarTimelineLogic.minuteOfDay("09:50"))
        assertTrue(CalendarTimelineLogic.hourLabelIsObscured(72f, 61f, 5f, 9f))
        assertFalse(CalendarTimelineLogic.hourLabelIsObscured(72f, 56f, 5f, 9f))
        assertTrue(CalendarTimelineLogic.hourLabelIsObscured(72f, 56f, 10f, 13f))
        assertFalse(CalendarTimelineLogic.hourLabelIsObscured(72f, 95f, 10f, 13f))
        assertEquals(312f to 468f, CalendarTimelineLogic.dayColumnBounds(2, 156f, 1_092f))
        assertEquals(132, CalendarTimelineLogic.dayWidthDp(compact = true))
        assertEquals(156, CalendarTimelineLogic.dayWidthDp(compact = false))
        assertEquals(28, CalendarTimelineLogic.courseSlotBoundaryMinutes().size)
        assertTrue(8 * 60 in CalendarTimelineLogic.courseSlotBoundaryMinutes())
        assertTrue(20 * 60 + 55 in CalendarTimelineLogic.courseSlotBoundaryMinutes())
        assertEquals(1_010, CalendarTimelineLogic.totalHeightDp(compact = true, showDayHeader = false))
        assertEquals(1_026, CalendarTimelineLogic.totalHeightDp(compact = false, showDayHeader = true))
        assertEquals(0.10f, CalendarTimelineLogic.selectedColumnOpacity, 0.0001f)
        assertEquals(3, CalendarTimelineLogic.courseAccentWidthDp)
        assertEquals(38, CalendarTimelineLogic.courseMinimumHeightDp)
    }

    @Test
    fun timelineAxisMeasuresTheClockWithoutASecondUnusedGutter() {
        assertEquals(36, CalendarTimelineLogic.hourColumnPx(true, 1f, 22f))
        assertEquals(48, CalendarTimelineLogic.hourColumnPx(false, 1f, 22f))
        assertEquals(95, CalendarTimelineLogic.hourColumnPx(true, 2.625f, 62f))
        assertEquals(125, CalendarTimelineLogic.hourColumnPx(true, 3f, 88.1f))
        assertEquals(182, CalendarTimelineLogic.hourColumnPx(true, 3f, 146f))
    }

    @Test
    fun timelineShortCourseReservesBothTimeLinesBeforeWrappingTheTitle() {
        val shortWeekCard = CalendarTimelineLogic.courseMinimumHeightDp - 12f - 2f
        assertEquals(
            1,
            CalendarTimelineLogic.courseTitleLineLimit(shortWeekCard, 11.5f, 11f, timeLineCount = 2),
        )
        assertEquals(
            2,
            CalendarTimelineLogic.courseTitleLineLimit(shortWeekCard, 11.5f, 11f, timeLineCount = 1),
        )
        assertEquals(
            3,
            CalendarTimelineLogic.courseTitleLineLimit(68f - 12f - 2f, 11.5f, 11f, timeLineCount = 2),
        )
        assertEquals(
            0,
            CalendarTimelineLogic.courseTitleLineLimit(38f - 17f - 2f, 13.8f, 16f, timeLineCount = 2),
        )
        assertEquals(
            3,
            CalendarTimelineLogic.courseTitleLineLimit(shortWeekCard, 11.5f, 11f, timeLineCount = 0),
        )
    }

    @Test
    fun timelineBreaksFollowVisibleDaysAndDeduplicateSharedAndOverlappingCourses() {
        val course = Course(
            id = "breaks", name = "Course", teacher = "", room = "", weekText = "",
            weekNumbers = listOf(1), examWeekNumbers = emptyList(), weekday = 1,
            startSlot = 0, endSlot = 3, sectionText = "1-4", timeRange = "08:00-11:25",
        )
        val monday = TimelineDay(Calendar.getInstance(), listOf(course, course.copy(id = "overlap")), emptyList())
        val tuesday = TimelineDay(
            Calendar.getInstance().apply { add(Calendar.DATE, 1) },
            listOf(course.copy(weekday = 2, startSlot = 2, endSlot = 4, eventKind = sharedTimetableCourseKind)),
            emptyList(),
        )
        val morning = listOf(8 * 60 + 45, 9 * 60 + 35, 10 * 60 + 35)
        assertEquals(morning, CalendarTimelineLogic.axisBreakMinutes(listOf(monday)))
        assertEquals(morning + (11 * 60 + 25), CalendarTimelineLogic.axisBreakMinutes(listOf(tuesday, monday)))
        val noBreaks = listOf(
            course.copy(endSlot = 0), course.copy(eventKind = "exam"),
            course.copy(startSlot = -1), course.copy(endSlot = AppMetadata.slots.size),
        )
        assertTrue(CalendarTimelineLogic.axisBreakMinutes(listOf(monday.copy(courses = noBreaks))).isEmpty())
        assertTrue(CalendarTimelineLogic.axisBreakMinutes(emptyList()).isEmpty())
    }

    @Test
    fun timelineSharesAnExactClockAndOffsetsOnlyNearbyBreaksInChronologicalOrder() {
        val end = 9 * 60 + 35
        fun center(now: Int?, clockY: Float?, clearance: Float = 15f) =
            CalendarTimelineLogic.breakLabelCenter(end, 114f, now, clockY, clearance)
        assertEquals(114f, center(null, null))
        assertEquals(114f, center(end + 30, 150f))
        assertEquals(null, center(end, 114f))
        assertEquals(101f, center(end + 2, 116f))
        assertEquals(127f, center(end - 2, 112f))
        assertEquals(91f, center(end + 2, 116f, clearance = 25f))
    }

    @Test
    fun timelinePeriodMarkersFindTrailingSpaceOutsideTheTitleAndTime() {
        val spans = listOf(
            TimelineCourseTextSpan(top = 12f, bottom = 23f, right = 56f),
            TimelineCourseTextSpan(top = 24f, bottom = 33f, right = 74f),
        )
        assertEquals(56f, CalendarTimelineLogic.courseTextRight(spans, 6f, 19f, 20f), 0f)
        assertEquals(74f, CalendarTimelineLogic.courseTextRight(spans, 6f, 22f, 26f), 0f)
        assertEquals(6f, CalendarTimelineLogic.courseTextRight(spans, 6f, 34f, 44f), 0f)
    }

    @Test
    fun timelineTimeRangeWrapsAfterHyphenAtMostTwice() {
        val measure: (String) -> Float = { it.length.toFloat() }

        assertEquals(
            listOf("09:00-", "12:00"),
            CalendarTimelineLogic.timeRangeLines(
                timeRange = "09:00-12:00",
                prefix = "",
                availableWidth = 7f,
                measure = measure,
            ),
        )
        // The exam prefix is kept while the first line still ends with the hyphen.
        assertEquals(
            listOf("考试 · 09:00-", "12:00"),
            CalendarTimelineLogic.timeRangeLines("09:00-12:00", "考试 · ", 11f, measure),
        )
        // If the prefix would push the start time off the first line, it is dropped so
        // the time range itself can still split across two lines.
        assertEquals(
            listOf("09:00-", "12:00"),
            CalendarTimelineLogic.timeRangeLines("09:00-12:00", "考试 · ", 10f, measure),
        )
        // Fitting labels stay on one line and unknown ranges are never ellipsized.
        assertEquals(
            listOf("09:00-12:00"),
            CalendarTimelineLogic.timeRangeLines("09:00-12:00", "", 11f, measure),
        )
        assertEquals(
            listOf("无时间"),
            CalendarTimelineLogic.timeRangeLines("无时间", "", 1f, measure),
        )
        assertEquals(
            emptyList<String>(),
            CalendarTimelineLogic.timeRangeLines("", "", 11f, measure),
        )
        // A second range separator cannot produce a third line.
        assertEquals(
            listOf("09:00-", "12:00-13:00"),
            CalendarTimelineLogic.timeRangeLines("09:00-12:00-13:00", "", 7f, measure),
        )
    }

    @Test
    fun yearCourseDensityContinuesIncreasingPastFourCourses() {
        val opacities = listOf(1, 4, 5, 8, 12).map(TeachingCalendarLogic::yearCourseOpacity)

        assertEquals(0f, TeachingCalendarLogic.yearCourseOpacity(0))
        assertTrue(opacities.zipWithNext().all { (left, right) -> right > left })
        assertTrue(opacities.all { it in 0f..1f })
    }

    @Test
    fun expandedMonthRowsFitTheAvailablePhoneViewport() {
        val weekdayReservedHeightDp = TeachingCalendarLogic.monthWeekdayHeaderHeightDp +
            TeachingCalendarLogic.monthWeekdayHeaderBottomMarginDp
        fun resolvedHeight(monthViewHeightDp: Int) =
            TeachingCalendarLogic.expandedMonthCellHeightDp(
                monthViewHeightDp = monthViewHeightDp,
                verticalPaddingDp = 8,
                weekdayReservedHeightDp = weekdayReservedHeightDp,
                dragHandleReservedHeightDp = TeachingCalendarLogic.monthDragHandleHeightDp,
            )

        assertEquals(48, resolvedHeight(360))
        assertEquals(64, resolvedHeight(456))
        assertEquals(108, resolvedHeight(720))
        assertEquals(158, resolvedHeight(1_020))
        assertEquals(28, resolvedHeight(240))
        assertEquals(8, resolvedHeight(120))
        listOf(120, 240, 360, 456, 720, 1_020).forEach { monthViewHeightDp ->
            val rowsHeightDp = resolvedHeight(monthViewHeightDp) * 6
            val unusedHeightDp = monthViewHeightDp - rowsHeightDp - 8 -
                weekdayReservedHeightDp - TeachingCalendarLogic.monthDragHandleHeightDp
            assertTrue(unusedHeightDp in 0..5)
        }
    }

    @Test
    fun foldedMonthCellsUseMeasuredWidthsAndOnlyShrinkWhenTheViewportCannotFit() {
        fun height(width: Int, available: Int, rows: Int = 6, columns: Int = 7) =
            TeachingCalendarLogic.collapsedMonthRowHeightPx(width, 2 * columns, 2, available, rows, columns)
        // Every cell has a trailing 2 px margin and a 2 px bottom margin.
        assertEquals(60, height(420, 600))
        assertEquals(100, height(700, 900))
        assertEquals(60, height(420, 360))
        assertEquals(59, height(420, 359))
        assertEquals(40, height(700, 240))
        assertEquals(60, height(420, 300, rows = 5))
        assertEquals(60, height(420, 240, rows = 4))
        assertEquals(60, height(423, 600)) // Weighted columns differ by at most one pixel.
        assertEquals(0, height(420, 0))
        assertEquals(0, height(420, -1))
        assertEquals(0, height(420, 600, rows = 0))
        assertEquals(0, height(420, 600, columns = 0))
        assertEquals(2, height(0, 600))
        assertEquals(2, height(-1, 600))
    }

    @Test
    fun foldedMonthLeavesRoomForDetailsInBothNearSquareOrientations() {
        val density = 3
        val detailsHeight = TeachingCalendarLogic.preferredMonthDetailsViewportHeightDp * density
        val minimumRowHeight = TeachingCalendarLogic.monthCellHeightDp(false) * density
        // Measured widths exclude the calendar padding and the expanded or collapsed rail.
        for ((contentWidthDp, monthViewHeightDp) in listOf(482 to 690, 620 to 690, 542 to 630, 680 to 630)) {
            val expanded = TeachingCalendarLogic.expandedMonthCellHeightDp(monthViewHeightDp, 8, 34, 28) * density
            val budget = expanded * 6
            val folded = TeachingCalendarLogic.collapsedMonthRowHeightPx(
                contentWidthPx = contentWidthDp * density,
                horizontalCellMarginsPx = 14 * density,
                cellBottomMarginPx = 2 * density,
                availableGridHeightPx = budget,
                rowCount = 6,
                preferredDetailsHeightPx = detailsHeight,
                minimumRowHeightPx = minimumRowHeight,
            )
            assertTrue(folded in minimumRowHeight until expanded)
            assertTrue(budget - TeachingCalendarLogic.monthGridViewportHeight(1f, 6, folded) >= detailsHeight)
            assertEquals(folded, TeachingCalendarLogic.monthGridViewportHeight(2f, 6, folded))
        }
    }

    @Test
    fun reservingMonthDetailsKeepsSquareRowsWithSpaceAndReadableRowsInShortWindows() {
        fun height(width: Int, available: Int): Int = TeachingCalendarLogic.collapsedMonthRowHeightPx(
            contentWidthPx = width,
            horizontalCellMarginsPx = 14,
            cellBottomMarginPx = 2,
            availableGridHeightPx = available,
            rowCount = 6,
            preferredDetailsHeightPx = TeachingCalendarLogic.preferredMonthDetailsViewportHeightDp,
            minimumRowHeightPx = TeachingCalendarLogic.monthCellHeightDp(false),
        )

        assertEquals(60, height(420, 600))
        assertEquals(46, height(700, 330))
        assertEquals(40, height(700, 240))
        assertEquals(0, height(700, 0))
    }

    @Test
    fun measuredFoldedRowsRemainStableWhileClippingToTheSelectedWeek() {
        for (width in listOf(280, 420, 700)) {
            for (budget in listOf(0, 48, 240, 360, 720)) {
                val expanded = budget / 6
                val folded = TeachingCalendarLogic.collapsedMonthRowHeightPx(width, 14, 2, budget, 6)
                for (position in listOf(0f, 0.5f, 1f, 1.5f, 2f)) {
                    val row = TeachingCalendarLogic.monthRowHeightPx(position, folded, expanded)
                    assertTrue(row in folded..expanded)
                    assertTrue(TeachingCalendarLogic.monthGridViewportHeight(position, 6, row) <= budget)
                }
                assertEquals(expanded, TeachingCalendarLogic.monthRowHeightPx(0f, folded, expanded))
                assertEquals(folded, TeachingCalendarLogic.monthRowHeightPx(1f, folded, expanded))
                assertEquals(folded, TeachingCalendarLogic.monthRowHeightPx(2f, folded, expanded))
                assertEquals(-3 * folded, TeachingCalendarLogic.monthGridTranslationY(2f, 3, folded))
            }
        }
    }

    @Test
    fun measuredExpandedMonthHeightDoesNotAlterDetailsOrSelectedWeekAnchors() {
        val expandedHeightDp = TeachingCalendarLogic.expandedMonthCellHeightDp(
            monthViewHeightDp = 1_020,
            verticalPaddingDp = 8,
            weekdayReservedHeightDp = 34,
            dragHandleReservedHeightDp = 28,
        )
        assertEquals(158, TeachingCalendarLogic.monthRowHeightDp(0f, 0, 3, expandedHeightDp))
        assertEquals(102, TeachingCalendarLogic.monthRowHeightDp(0.5f, 0, 3, expandedHeightDp))
        listOf(1f, 1.5f, 2f).forEach { position ->
            assertEquals(46, TeachingCalendarLogic.monthRowHeightDp(position, 0, 3, expandedHeightDp))
        }
        assertEquals(948, TeachingCalendarLogic.monthGridViewportHeight(0f, 6, expandedHeightDp))
        assertEquals(276, TeachingCalendarLogic.monthGridViewportHeight(1f, 6, 46))
        assertEquals(46, TeachingCalendarLogic.monthGridViewportHeight(2f, 6, 46))
        assertEquals(-138, TeachingCalendarLogic.monthGridTranslationY(2f, 3, 46))
        assertEquals(0, TeachingCalendarLogic.expandedMonthCellHeightDp(60, 8, 34, 28))
    }

    @Test
    fun monthNavigationInsetUsesMeasuredOverlapAfterStartupAndClampsShortWindows() {
        val gapPx = PhoneNavigationLayoutLogic.CONTENT_GAP_DP
        val fallbackPx = PhoneNavigationLayoutLogic.CONTENT_INSET_DP
        fun inset(height: Int, overlap: Int?) = TeachingCalendarLogic.monthNavigationBottomInsetPx(
            height, overlap, gapPx, fallbackPx,
        )
        assertEquals(74, inset(720, null))
        assertEquals(91, inset(720, 83))
        assertEquals(0, inset(720, 0)) // Measured hidden or non-overlapping navigation.
        assertEquals(0, inset(720, -12))
        assertEquals(48, inset(320, 40)) // Re-layout / rotated navigation geometry.
        assertEquals(36, inset(36, 83))
        assertEquals(36, inset(36, null))
        assertEquals(0, inset(0, 83))
        assertEquals(0, inset(-1, null))
        assertEquals(66, TeachingCalendarLogic.monthNavigationBottomInsetPx(720, 66, -8, 74))
    }

    @Test
    fun shortMonthRowsNeverGrowBeyondMeasuredCapacityWhenCollapsingToDetailsOrWeek() {
        for (expandedHeight in listOf(0, 8, 28, 45, 46, 108)) {
            val compactHeight = minOf(expandedHeight, 46)
            for (position in listOf(0f, 0.5f, 1f, 1.5f, 2f)) {
                val rowHeight = TeachingCalendarLogic.monthRowHeightDp(position, 0, 3, expandedHeight)
                assertTrue(rowHeight in compactHeight..expandedHeight)
                assertEquals(rowHeight, TeachingCalendarLogic.monthRowHeightDp(position, 5, 3, expandedHeight))
                assertTrue(TeachingCalendarLogic.monthGridViewportHeight(position, 6, rowHeight) <= expandedHeight * 6)
            }
            assertEquals(expandedHeight, TeachingCalendarLogic.monthRowHeightDp(0f, 0, 3, expandedHeight))
            assertEquals(compactHeight, TeachingCalendarLogic.monthRowHeightDp(1f, 0, 3, expandedHeight))
            assertEquals(compactHeight, TeachingCalendarLogic.monthRowHeightDp(2f, 3, 3, expandedHeight))
            assertEquals(compactHeight, TeachingCalendarLogic.monthGridViewportHeight(2f, 6, compactHeight))
            assertEquals(-3 * compactHeight, TeachingCalendarLogic.monthGridTranslationY(2f, 3, compactHeight))
        }
    }

    @Test
    fun monthDragMapsEachMeasuredPhysicalSegmentContinuously() {
        fun position(delta: Float, start: Float) = TeachingCalendarLogic.monthSheetDragPosition(delta, start, 323f, 230f)
        assertEquals(0.5f, position(-161.5f, 0f), 0.001f)
        assertEquals(1f, position(-323f, 0f), 0.001f)
        assertEquals(1.5f, position(-438f, 0f), 0.001f)
        assertEquals(2f, position(-553f, 0f), 0.001f)
        assertEquals(1f, position(115f, 1.5f), 0.001f)
        assertEquals(0.5f, position(276.5f, 1.5f), 0.001f)
        assertEquals(1.5f, position(-276.5f, 0.5f), 0.001f)
        assertEquals(0f, position(553f, 2f), 0.001f)
        fun distance(p: Float) = p.coerceIn(0f, 1f) * 323f + (p - 1f).coerceIn(0f, 1f) * 230f
        for (start in listOf(0f, 0.25f, 0.75f, 1f, 1.25f, 1.75f, 2f)) {
            for (delta in listOf(-600f, -300f, -25f, 0f, 25f, 300f, 600f)) {
                assertEquals((distance(start) - delta).coerceIn(0f, 553f), distance(position(delta, start)), 0.001f)
            }
        }
    }

    @Test
    fun monthPhysicalOverflowUsesTheSameTwoSegmentMappingWithoutResettingSelectedWeek() {
        assertEquals(0f, TeachingCalendarLogic.monthDetailsDragOverflowDp(-553f, 0f, 323f, 230f), 0.001f)
        assertEquals(20f, TeachingCalendarLogic.monthDetailsDragOverflowDp(-573f, 0f, 323f, 230f), 0.001f)
        assertEquals(20f, TeachingCalendarLogic.monthDetailsDragOverflowDp(-411.5f, 0.5f, 323f, 230f), 0.001f)
        assertEquals(20f, TeachingCalendarLogic.monthDetailsDragOverflowDp(-250f, 1f, 323f, 230f), 0.001f)
        assertEquals(20f, TeachingCalendarLogic.monthDetailsDragOverflowDp(-20f, 2f, 323f, 230f), 0.001f)
        assertEquals(0f, TeachingCalendarLogic.monthDetailsDragOverflowDp(20f, 2f, 323f, 230f), 0.001f)
        for (week in listOf(0, 1, 3, 5)) {
            val p = TeachingCalendarLogic.monthSheetDragPosition(-553f, 0f, 323f, 230f)
            assertEquals(-week * 46, TeachingCalendarLogic.monthGridTranslationY(p, week, 46))
        }
    }

    @Test
    fun monthPhysicalDragHandlesUnmeasuredZeroAndNonFiniteSegmentsWithoutNaN() {
        assertEquals(0.5f, TeachingCalendarLogic.monthSheetDragPosition(-100f, 0.5f, 0f, 0f), 0.001f)
        assertEquals(0f, TeachingCalendarLogic.monthDetailsDragOverflowDp(-100f, 0.5f, 0f, 0f), 0.001f)
        assertEquals(1.5f, TeachingCalendarLogic.monthSheetDragPosition(-115f, 0f, 0f, 230f), 0.001f)
        assertEquals(2f, TeachingCalendarLogic.monthSheetDragPosition(-1f, 1f, 323f, 0f), 0.001f)
        assertEquals(0f, TeachingCalendarLogic.monthSheetDragPosition(1f, 1f, 0f, 230f), 0.001f)
        assertEquals(1f, TeachingCalendarLogic.monthSheetDragPosition(Float.NaN, 1f, 323f, 230f), 0.001f)
        assertEquals(0f, TeachingCalendarLogic.monthSheetDragPosition(-1f, Float.NaN, Float.NaN, 0f), 0.001f)
        assertEquals(0f, TeachingCalendarLogic.monthDetailsDragOverflowDp(Float.NEGATIVE_INFINITY, 0f, 323f, 230f), 0.001f)
    }

    @Test
    fun courseDetailContainsEveryUserVisibleField() {
        val detail = TeachingCalendarLogic.courseDetailLines(
            Course(
                id = "course-detail",
                name = "数据挖掘",
                teacher = "徐思雅",
                room = "教二楼-335",
                weekText = "1-3周",
                weekNumbers = listOf(1, 2),
                examWeekNumbers = emptyList(),
                weekday = 1,
                startSlot = 0,
                endSlot = 1,
                sectionText = "1-2节",
                timeRange = "08:00-09:35",
            ),
        ).joinToString("\n")

        assertTrue(detail.contains("08:00-09:35"))
        assertTrue(detail.contains("1-2节"))
        assertTrue(detail.contains("教二楼-335"))
        assertTrue(detail.contains("徐思雅"))
        assertTrue(detail.contains("1-3周"))
        assertTrue(detail.contains("每节下课时间\n第 1 节：08:45 · 课间 5 分钟\n第 2 节：09:35"))
    }

    @Test
    fun coursePeriodEndRowsUseTheOriginalSchoolSlotsForLocalAndSharedCourses() {
        val course = Course(
            id = "period-ends", name = "Synthetic course", teacher = "", room = "",
            weekText = "", weekNumbers = listOf(1), examWeekNumbers = emptyList(), weekday = 1,
            startSlot = 9, endSlot = 12, sectionText = "10-13", timeRange = "16:35-20:05",
        )
        val rows = listOf(
            TeachingCalendarLogic.PeriodEndRow("10", "17:20", 5),
            TeachingCalendarLogic.PeriodEndRow("11", "18:10", 20),
            TeachingCalendarLogic.PeriodEndRow("12", "19:15", 5),
            TeachingCalendarLogic.PeriodEndRow("13", "20:05", null),
        )
        assertEquals(rows, TeachingCalendarLogic.coursePeriodEndRows(course))
        assertEquals(rows, TeachingCalendarLogic.coursePeriodEndRows(course.copy(eventKind = sharedTimetableCourseKind)))
        val single = course.copy(endSlot = course.startSlot)
        assertEquals(listOf(TeachingCalendarLogic.PeriodEndRow("10", "17:20", null)),
            TeachingCalendarLogic.coursePeriodEndRows(single))
        assertTrue(AcademicScheduleLogic.multiPeriodCourseSlots(single).isEmpty())
        listOf(
            course.copy(startSlot = -1),
            course.copy(endSlot = 14),
            course.copy(startSlot = 11, endSlot = 10),
            course.copy(eventKind = "exam"),
        ).forEach { invalid -> assertTrue(TeachingCalendarLogic.coursePeriodEndRows(invalid).isEmpty()) }
    }

    @Test
    fun courseDetailShowsTheActualGapToTheNextPeriodWithinThisCourse() {
        val morning = Course(
            id = "morning", name = "Course", teacher = "", room = "", weekText = "",
            weekNumbers = listOf(1), examWeekNumbers = emptyList(), weekday = 1,
            startSlot = 0, endSlot = 3, sectionText = "1-4", timeRange = "08:00-11:25",
        )
        val rows = TeachingCalendarLogic.coursePeriodEndRows(morning)
        assertEquals(listOf("08:45", "09:35", "10:35", "11:25"), rows.map { it.end })
        assertEquals(listOf(5, 15, 5, null), rows.map { it.breakMinutes })
        val noon = morning.copy(startSlot = 4, endSlot = 5, sectionText = "5-6", timeRange = "11:30-13:45")
        assertEquals(listOf("第 5 节：12:15 · 课间 45 分钟", "第 6 节：13:45"),
            TeachingCalendarLogic.courseDetailLines(noon).takeLast(2))
        val single = noon.copy(startSlot = 5, sectionText = "6", timeRange = "13:00-13:45")
        assertEquals("第 6 节：13:45", TeachingCalendarLogic.courseDetailLines(single).last())
        assertTrue(TeachingCalendarLogic.courseDetailLines(morning.copy(eventKind = "exam"))
            .none { it.contains("下课") || it.contains("课间") })
    }

    @Test
    fun yearCalendarMapsAdaptiveColumnsAndJuneGridDates() {
        assertEquals(2, YearCalendarLogic.columns(390))
        assertEquals(2, YearCalendarLogic.columns(480))
        assertEquals(3, YearCalendarLogic.columns(700))
        assertEquals(4, YearCalendarLogic.columns(1100))
        assertEquals(1, YearCalendarLogic.dayNumber(2026, 6, 0, 0))
        assertEquals(30, YearCalendarLogic.dayNumber(2026, 6, 4, 1))
        assertEquals(null, YearCalendarLogic.dayNumber(2026, 6, 4, 2))
    }

    @Test
    fun yearDeadlineBorderPriorityIsAssignmentThenSchoolThenTypedPublicEvent() {
        fun deadline(
            id: String,
            kind: PublicDeadlineKind,
            source: PublicDeadlineSource = PublicDeadlineSource.CONTEST_DDL,
        ) = PublicDeadlineItem(
            id = id,
            name = id,
            kind = kind,
            source = source,
            deadline = "2035-01-01T12:00:00+08:00",
            organizer = null,
            officialURL = null,
        )
        val school = deadline(
            "school",
            PublicDeadlineKind.COMPETITION,
            PublicDeadlineSource.SCHOOL_NOTICE,
        )
        val competition = deadline("competition", PublicDeadlineKind.COMPETITION)
        val conference = deadline("conference", PublicDeadlineKind.CONFERENCE)
        val allKinds = YearCalendarLogic.supplementaryKinds(
            assignmentCount = 1,
            deadlineItems = listOf(conference, competition, school),
        )
        assertEquals(
            listOf(
                DeadlineVisualKind.ASSIGNMENT,
                DeadlineVisualKind.SCHOOL_NOTICE,
                DeadlineVisualKind.COMPETITION,
                DeadlineVisualKind.CONFERENCE_OR_JOURNAL,
            ),
            allKinds,
        )
        assertEquals(emptyList<DeadlineVisualKind>(), YearCalendarLogic.supplementaryKinds(0, emptyList()))
        assertEquals(
            listOf(
                DeadlineVisualKind.ASSIGNMENT,
                DeadlineVisualKind.SCHOOL_NOTICE,
            ),
            YearCalendarLogic.borderKinds(
                listOf(
                    DeadlineVisualKind.CONFERENCE_OR_JOURNAL,
                    DeadlineVisualKind.COMPETITION,
                    DeadlineVisualKind.SCHOOL_NOTICE,
                    DeadlineVisualKind.ASSIGNMENT,
                ),
            ),
        )
        assertEquals(1.2f, YearCalendarLogic.supplementaryOuterBorderWidthDp(), 0f)
        assertEquals(0.8f, YearCalendarLogic.supplementaryInnerBorderWidthDp(), 0f)
        assertEquals(2.6f, YearCalendarLogic.supplementaryInnerBorderInsetDp(), 0f)
        assertEquals(1.2f, YearCalendarLogic.todayBorderWidthDp(), 0f)
    }

    @Test
    fun phoneCalendarDateCellsStayReadableAcrossSupportedWidths() {
        assertEquals(40, TeachingCalendarLogic.phoneDateCellWidth(320))
        assertEquals(50, TeachingCalendarLogic.phoneDateCellWidth(390))
        assertEquals(63, TeachingCalendarLogic.phoneDateCellWidth(480))
        assertEquals(35, TeachingCalendarLogic.phoneDateCellWidth(320, leadingWidthDp = 36))
        assertEquals(45, TeachingCalendarLogic.phoneDateCellWidth(390, leadingWidthDp = 36))
        assertEquals(58, TeachingCalendarLogic.phoneDateCellWidth(480, leadingWidthDp = 36))
    }

    @Test
    fun calendarSwipeRequiresACommittedHorizontalGesture() {
        assertEquals(1, TeachingCalendarLogic.swipePageDirection(-96f, 12f))
        assertEquals(-1, TeachingCalendarLogic.swipePageDirection(96f, -12f))
        assertEquals(0, TeachingCalendarLogic.swipePageDirection(-60f, 2f))
        assertEquals(0, TeachingCalendarLogic.swipePageDirection(-96f, 80f))
        assertEquals(0, TeachingCalendarLogic.swipePageDirection(0f, 120f))
    }

    @Test
    fun monthExpansionUsesDistinctReadableCellHeights() {
        assertEquals(46, TeachingCalendarLogic.monthCellHeightDp(expanded = false))
        assertEquals(82, TeachingCalendarLogic.monthCellHeightDp(expanded = true))
        assertEquals(38, TeachingCalendarLogic.phoneModeSwitchHeightDp)
        assertEquals(32, TeachingCalendarLogic.phoneModeTabHeightDp)
        assertEquals(36, TeachingCalendarLogic.phoneNavigationHeightDp)
        assertEquals(56, TeachingCalendarLogic.phoneDateStripHeightDp)
        assertEquals(6, TeachingCalendarLogic.phoneDateStripGapDp)
        assertEquals(
            TeachingCalendarLogic.collapsedMonthDayTopPaddingDp,
            TeachingCalendarLogic.expandedMonthDayTopPaddingDp,
        )
        assertEquals(5, TeachingCalendarLogic.collapsedMonthDayTopPaddingDp)
        assertEquals(3, TeachingCalendarLogic.monthEntrySlotCapacity(51))
        assertEquals(2, TeachingCalendarLogic.monthEntrySlotCapacity(32))
        assertEquals(1, TeachingCalendarLogic.monthEntrySlotCapacity(16))
        assertEquals(2, TeachingCalendarLogic.visibleMonthEntryCount(2, slotCapacity = 3))
        assertEquals(2, TeachingCalendarLogic.visibleMonthEntryCount(5, slotCapacity = 3))
        assertEquals(3, TeachingCalendarLogic.hiddenMonthEntryCount(5, slotCapacity = 3))
        assertEquals(0, TeachingCalendarLogic.visibleMonthEntryCount(5, slotCapacity = 1))
        assertEquals(5, TeachingCalendarLogic.hiddenMonthEntryCount(5, slotCapacity = 1))
    }

    @Test
    fun calendarModeTransitionsFollowCanonicalForwardThenBackwardGeometry() {
        val modes = TeachingCalendarMode.entries
        val forwardDirections = modes.zipWithNext { from, to ->
            TeachingCalendarLogic.modeTransitionDirection(from.ordinal, to.ordinal)
        }
        val backwardDirections = modes.reversed().zipWithNext { from, to ->
            TeachingCalendarLogic.modeTransitionDirection(from.ordinal, to.ordinal)
        }
        assertEquals(listOf(1, 1, 1), forwardDirections)
        assertEquals(listOf(-1, -1, -1), backwardDirections)
        assertEquals(
            CalendarPageTransitionOffsets(incomingStartX = 320f, outgoingEndX = -320f),
            TeachingCalendarLogic.pageTransitionOffsets(forwardDirections.first(), 320f),
        )
        assertEquals(
            CalendarPageTransitionOffsets(incomingStartX = -320f, outgoingEndX = 320f),
            TeachingCalendarLogic.pageTransitionOffsets(backwardDirections.first(), 320f),
        )
        assertEquals(
            CalendarPageTransitionOffsets(incomingStartX = 0f, outgoingEndX = 0f),
            TeachingCalendarLogic.pageTransitionOffsets(0, 320f),
        )
        assertEquals(300L, TeachingCalendarLogic.pageAnimationDurationMillis)
    }

    @Test
    fun monthSelectionTransitionsTowardTheTappedAdjacentMonth() {
        assertEquals(
            -1,
            TeachingCalendarLogic.monthSelectionTransitionDirection(2026, 5, 2026, 4),
        )
        assertEquals(
            1,
            TeachingCalendarLogic.monthSelectionTransitionDirection(2026, 11, 2027, 0),
        )
        assertEquals(
            0,
            TeachingCalendarLogic.monthSelectionTransitionDirection(2026, 5, 2026, 5),
        )
    }

    @Test
    fun monthAndYearPagingPreserveThePreferredDayAcrossClampedDates() {
        val zone = TimeZone.getTimeZone("Asia/Shanghai")
        val january31 = Calendar.getInstance(zone).apply {
            clear()
            set(2026, Calendar.JANUARY, 31, 12, 0, 0)
        }
        val february = TeachingCalendarLogic.movedMonth(january31, 1, preferredDayOfMonth = 31)
        val march = TeachingCalendarLogic.movedMonth(february, 1, preferredDayOfMonth = 31)
        assertEquals(28, february.get(Calendar.DAY_OF_MONTH))
        assertEquals(Calendar.MARCH, march.get(Calendar.MONTH))
        assertEquals(31, march.get(Calendar.DAY_OF_MONTH))

        val leapDay = Calendar.getInstance(zone).apply {
            clear()
            set(2028, Calendar.FEBRUARY, 29, 12, 0, 0)
        }
        val nextYear = TeachingCalendarLogic.movedYear(leapDay, 1, preferredDayOfMonth = 29)
        val leapYearAgain = TeachingCalendarLogic.movedYear(nextYear, -1, preferredDayOfMonth = 29)
        assertEquals(28, nextYear.get(Calendar.DAY_OF_MONTH))
        assertEquals(29, leapYearAgain.get(Calendar.DAY_OF_MONTH))
    }

    @Test
    fun emptyCourseSummaryNeverAddsExpandableHeight() {
        assertFalse(TeachingCalendarLogic.shouldShowDayWeekCourseContent(0, expanded = false))
        assertFalse(TeachingCalendarLogic.shouldShowDayWeekCourseContent(0, expanded = true))
        assertFalse(TeachingCalendarLogic.shouldShowDayWeekCourseContent(3, expanded = false))
        assertTrue(TeachingCalendarLogic.shouldShowDayWeekCourseContent(3, expanded = true))
        assertEquals(34, TeachingCalendarLogic.compactAgendaHeaderHeightDp)
        assertEquals(36, TeachingCalendarLogic.expandedAgendaHeaderHeightDp)
    }

    @Test
    fun monthSheetPositionTracksTheFingerAcrossThreeContinuousAnchors() {
        assertEquals(0f, TeachingCalendarLogic.monthSheetDragPosition(40f, 0f), 0.001f)
        assertEquals(0.5f, TeachingCalendarLogic.monthSheetDragPosition(-108f, 0f), 0.001f)
        assertEquals(1f, TeachingCalendarLogic.monthSheetDragPosition(-216f, 0f), 0.001f)
        assertEquals(1.5f, TeachingCalendarLogic.monthSheetDragPosition(-108f, 1f), 0.001f)
        assertEquals(2f, TeachingCalendarLogic.monthSheetDragPosition(-216f, 1f), 0.001f)
        assertEquals(1f, TeachingCalendarLogic.monthSheetDragPosition(216f, 2f), 0.001f)
        assertEquals(
            84f,
            TeachingCalendarLogic.monthDetailsDragOverflowDp(-300f, 1f),
            0.001f,
        )
        assertEquals(
            0f,
            TeachingCalendarLogic.monthDetailsDragOverflowDp(-180f, 1f),
            0.001f,
        )
        assertEquals(
            64,
            TeachingCalendarLogic.interpolateMonthMetric(46, 82, progress = 0.5f),
        )
        assertEquals(82, TeachingCalendarLogic.monthRowHeightDp(0f, 0, 3))
        assertEquals(46, TeachingCalendarLogic.monthRowHeightDp(1f, 0, 3))
        assertEquals(46, TeachingCalendarLogic.monthRowHeightDp(2f, 3, 3))
        assertEquals(46, TeachingCalendarLogic.monthRowHeightDp(2f, 2, 3))
        assertEquals(276, TeachingCalendarLogic.monthGridViewportHeight(1f, 6, 46))
        assertEquals(161, TeachingCalendarLogic.monthGridViewportHeight(1.5f, 6, 46))
        assertEquals(46, TeachingCalendarLogic.monthGridViewportHeight(2f, 6, 46))
        assertEquals(276, TeachingCalendarLogic.monthGridContentHeight(6, 46))
        assertEquals(0, TeachingCalendarLogic.monthGridContentHeight(-1, 46))
        listOf(1, 2, 4, 5).forEach { selectedWeekIndex ->
            assertEquals(
                -selectedWeekIndex * 46,
                TeachingCalendarLogic.monthGridTranslationY(2f, selectedWeekIndex, 46),
            )
        }
        assertEquals(0, TeachingCalendarLogic.monthGridTranslationY(1f, 3, 46))
        assertEquals(-69, TeachingCalendarLogic.monthGridTranslationY(1.5f, 3, 46))
    }

    @Test
    fun monthSheetSettlesByVelocityThenNearestOfThreeAnchors() {
        assertEquals(1, TeachingCalendarLogic.settledMonthSheetPosition(0.2f, -900f))
        assertEquals(0, TeachingCalendarLogic.settledMonthSheetPosition(0.8f, 900f))
        assertEquals(2, TeachingCalendarLogic.settledMonthSheetPosition(1.2f, -900f))
        assertEquals(1, TeachingCalendarLogic.settledMonthSheetPosition(1.8f, 900f))
        assertEquals(1, TeachingCalendarLogic.settledMonthSheetPosition(0.51f, 0f))
        assertEquals(2, TeachingCalendarLogic.settledMonthSheetPosition(1.51f, 0f))
    }

    @Test
    fun monthSheetClaimsDominantVerticalGesturesOnlyWhenAnotherAnchorExists() {
        assertTrue(TeachingCalendarLogic.canMoveMonthSheet(8f, -72f, 0f, 8))
        assertTrue(TeachingCalendarLogic.canMoveMonthSheet(8f, -72f, 1f, 8))
        assertTrue(TeachingCalendarLogic.canMoveMonthSheet(8f, 72f, 2f, 8))
        assertFalse(TeachingCalendarLogic.canMoveMonthSheet(8f, 72f, 0f, 8))
        assertFalse(TeachingCalendarLogic.canMoveMonthSheet(8f, -72f, 2f, 8))
        assertFalse(TeachingCalendarLogic.canMoveMonthSheet(64f, -72f, 1f, 8))
        assertFalse(TeachingCalendarLogic.canMoveMonthSheet(8f, -4f, 1f, 8))
        assertTrue(TeachingCalendarLogic.routesMonthDragToDetails(2f, -72f))
        assertFalse(TeachingCalendarLogic.routesMonthDragToDetails(2f, 72f))
        assertTrue(
            TeachingCalendarLogic.routesMonthDragToDetails(
                currentPosition = 2f,
                deltaYDp = 72f,
                detailsCanScrollBackward = true,
            ),
        )
        assertFalse(
            TeachingCalendarLogic.canMoveMonthSheet(
                deltaXDp = 8f,
                deltaYDp = 72f,
                currentPosition = 2f,
                thresholdDp = 8,
                detailsCanScrollBackward = true,
            ),
        )
        assertFalse(TeachingCalendarLogic.routesMonthDragToDetails(1f, -72f))
    }

    @Test
    fun monthPhoneWidthSelectedColorsAndBorderFollowNativeContract() {
        assertEquals(0, TeachingCalendarLogic.monthHorizontalPaddingDp(true))
        assertEquals(16, TeachingCalendarLogic.monthHorizontalPaddingDp(false))
        assertEquals(0f, TeachingCalendarLogic.monthDetailsBorderWidthDp(), 0f)
        assertEquals(
            1.2f,
            TeachingCalendarLogic.monthCellBorderWidthDp(
                DeadlineVisualKind.ASSIGNMENT,
                today = false,
            ),
            0f,
        )
        assertEquals(
            1.2f,
            TeachingCalendarLogic.monthCellBorderWidthDp(null, today = true),
            0f,
        )
        assertEquals(0.8f, TeachingCalendarLogic.monthCellInnerBorderWidthDp(), 0f)
        assertEquals(2.6f, TeachingCalendarLogic.monthCellInnerBorderInsetDp(), 0f)
        assertEquals(
            ThemePalettes.light.onPrimary,
            TeachingCalendarLogic.monthEntryTextColor(
                selected = true,
                textColor = ThemePalettes.light.text,
                onPrimaryColor = ThemePalettes.light.onPrimary,
            ),
        )
        assertEquals(
            ThemePalettes.light.selectedDate,
            TeachingCalendarLogic.monthEntryBackgroundColor(
                selected = true,
                surfaceVariantColor = ThemePalettes.light.surfaceVariant,
                selectedDateColor = ThemePalettes.light.selectedDate,
            ),
        )
    }

    @Test
    fun selectingAnyMonthDayOpensTheMiddleDetailsAnchor() {
        assertEquals(
            TeachingCalendarLogic.monthSheetDetailsPosition,
            TeachingCalendarLogic.monthDaySelectionTargetPosition(),
            0f,
        )
    }

    @Test
    fun compactAgendaUsesBoundedItemsAndReportsOverflow() {
        assertEquals(2, TeachingCalendarLogic.agendaVisibleItemCount(5, compactWeek = true))
        assertEquals(3, TeachingCalendarLogic.agendaHiddenItemCount(5, compactWeek = true))
        assertEquals(3, TeachingCalendarLogic.agendaVisibleItemCount(3, compactWeek = true))
        assertEquals(0, TeachingCalendarLogic.agendaHiddenItemCount(3, compactWeek = true))
        assertEquals(0, TeachingCalendarLogic.agendaVisibleItemCount(-1, compactWeek = true))
        assertEquals(3, TeachingCalendarLogic.agendaVisibleItemCount(5, compactWeek = false))
        assertEquals(2, TeachingCalendarLogic.agendaHiddenItemCount(5, compactWeek = false))
        assertEquals(8, TeachingCalendarLogic.dayWeekVisibleCourseCount(8))
    }

    @Test
    fun weekAllDayLabelsFitTheMeasuredColumnWithoutShrinkingShortTitles() {
        assertEquals(10f, TeachingCalendarLogic.allDayLabelSizePx(10f, 28f, 44), 0.001f)
        assertEquals(8f, TeachingCalendarLogic.allDayLabelSizePx(10f, 50f, 40), 0.001f)
        assertEquals(7.2f, TeachingCalendarLogic.allDayLabelSizePx(10f, 100f, 40), 0.001f)
        assertEquals(14.4f, TeachingCalendarLogic.allDayLabelSizePx(20f, 84f, 0), 0.001f)
        assertEquals(20f, TeachingCalendarLogic.allDayLabelSizePx(20f, 0f, 0), 0.001f)
    }

    @Test
    fun supplementaryCalendarKindsHaveDistinctAccessibleAccents() {
        assertEquals(
            listOf(
                0xFF9A6500.toInt(),
                0xFF006B75.toInt(),
                0xFF6D3CC3.toInt(),
                0xFFB42368.toInt(),
                0xFF2E7D46.toInt(),
                0xFFC4511C.toInt(),
                0xFF51697F.toInt(),
            ),
            listOf(
                ThemePalettes.light.assignment,
                ThemePalettes.light.publicDeadline,
                ThemePalettes.light.conferenceDeadline,
                ThemePalettes.light.schoolNotice,
                ThemePalettes.light.summerCampDeadline,
                ThemePalettes.light.hackathonDeadline,
                ThemePalettes.light.customDeadline,
            ),
        )
        assertEquals(
            listOf(
                0xFFFFC14D.toInt(),
                0xFF68D5E5.toInt(),
                0xFFC4A7F5.toInt(),
                0xFFF28AB8.toInt(),
                0xFF72D68C.toInt(),
                0xFFFF9B64.toInt(),
                0xFF9CB0C4.toInt(),
            ),
            listOf(
                ThemePalettes.dark.assignment,
                ThemePalettes.dark.publicDeadline,
                ThemePalettes.dark.conferenceDeadline,
                ThemePalettes.dark.schoolNotice,
                ThemePalettes.dark.summerCampDeadline,
                ThemePalettes.dark.hackathonDeadline,
                ThemePalettes.dark.customDeadline,
            ),
        )
        assertTrue(ThemePalettes.light.primary != ThemePalettes.light.assignment)
        assertTrue(ThemePalettes.light.primary != ThemePalettes.light.schoolNotice)
        assertTrue(ThemePalettes.light.holiday != ThemePalettes.light.assignment)
        assertTrue(ThemePalettes.light.holiday != ThemePalettes.light.schoolNotice)
        assertTrue(ThemePalettes.light.assignment != ThemePalettes.light.schoolNotice)
        assertTrue(ThemePalettes.dark.assignment != ThemePalettes.dark.schoolNotice)
        assertEquals(
            7,
            listOf(
                ThemePalettes.light.assignment,
                ThemePalettes.light.schoolNotice,
                ThemePalettes.light.publicDeadline,
                ThemePalettes.light.conferenceDeadline,
                ThemePalettes.light.summerCampDeadline,
                ThemePalettes.light.hackathonDeadline,
                ThemePalettes.light.customDeadline,
            ).toSet().size,
        )
        assertEquals(
            7,
            listOf(
                ThemePalettes.dark.assignment,
                ThemePalettes.dark.schoolNotice,
                ThemePalettes.dark.publicDeadline,
                ThemePalettes.dark.conferenceDeadline,
                ThemePalettes.dark.summerCampDeadline,
                ThemePalettes.dark.hackathonDeadline,
                ThemePalettes.dark.customDeadline,
            ).toSet().size,
        )
    }

    @Test
    fun timelineDrawsSelectedDateBehindSolidHoursAndNonHourlyDashedSlots() {
        assertEquals(
            listOf(
                CalendarTimelineGridLayer.SELECTED_DATE_BACKGROUND,
                CalendarTimelineGridLayer.HOUR_LINES,
                CalendarTimelineGridLayer.COURSE_SLOT_LINES,
            ),
            CalendarTimelineLogic.gridLayerOrder(),
        )
        val boundaries = CalendarTimelineLogic.nonHourlyCourseSlotBoundaryMinutes()
        assertTrue(boundaries.isNotEmpty())
        assertTrue(boundaries.all { minute -> minute % 60 != 0 })
        assertFalse(8 * 60 in boundaries)
        assertTrue(8 * 60 + 45 in boundaries)
        assertEquals(0.44f, CalendarTimelineLogic.courseSlotLineAlpha, 0.0001f)
        assertEquals(
            (0x70 shl 24) or (ThemePalettes.light.muted and 0x00FFFFFF),
            CalendarTimelineLogic.courseSlotLineColor(ThemePalettes.light.muted),
        )
        assertEquals(
            (0x70 shl 24) or (ThemePalettes.dark.muted and 0x00FFFFFF),
            CalendarTimelineLogic.courseSlotLineColor(ThemePalettes.dark.muted),
        )
        assertEquals(
            ThemePalettes.light.selectedDate,
            CalendarTimelineLogic.dayHeaderBackgroundColor(
                selected = true,
                selectedDateColor = ThemePalettes.light.selectedDate,
                surfaceColor = ThemePalettes.light.surface,
            ),
        )
        assertEquals(
            ThemePalettes.light.onPrimary,
            CalendarTimelineLogic.dayHeaderTextColor(
                selected = true,
                onPrimaryColor = ThemePalettes.light.onPrimary,
                defaultColor = ThemePalettes.light.text,
            ),
        )
    }

    @Test
    fun sideNavigationCalendarDoesNotReservePhoneNavigationSpace() {
        assertEquals(78, TeachingCalendarLogic.calendarContentBottomInsetDp(true))
        assertEquals(0, TeachingCalendarLogic.calendarContentBottomInsetDp(false))
    }

    private fun parseHolidays(
        dates: JSONArray,
        year: Int = 2026,
        payloadYear: Int = year,
        region: String = "CN",
    ): HolidaysSnapshot =
        HolidaySourceParser.parse(
            payload = JSONObject()
                .put("year", payloadYear)
                .put("region", region)
                .put("dates", dates),
            year = year,
            source = HolidayMetadata.source,
            fetchedAt = "2026-01-05T08:00:00+08:00",
        )

    private fun holidayRecord(
        name: String,
        date: String,
        type: String = "public_holiday",
    ): JSONObject = JSONObject()
        .put("name", name)
        .put("date", date)
        .put("type", type)

    private fun assertHolidayError(expectedMessage: String, block: () -> Unit) {
        val error = runCatching(block).exceptionOrNull()
        assertTrue("Expected HolidayClientException, got $error", error is HolidayClientException)
        assertEquals(expectedMessage, error?.message)
    }

    private fun assertSjdError(expectedMessage: String, block: () -> Unit) {
        val error = runCatching(block).exceptionOrNull()
        assertTrue("Expected ScheduleClientException, got $error", error is ScheduleClientException)
        assertEquals(expectedMessage, error?.message)
    }

    private fun fixture(name: String): String {
        val stream = checkNotNull(javaClass.classLoader?.getResourceAsStream(name)) {
            "Missing shared fixture: $name"
        }
        return stream.bufferedReader().use { it.readText() }
    }
}
