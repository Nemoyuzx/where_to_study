package com.nemoyu.wheretostudy.nativeapp

import java.time.OffsetDateTime
import java.util.Calendar
import java.util.TimeZone
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class InformationQueryLogicTest {
    @Test fun otherQmTermFilterKeepsExpandedCoursesPagingAndScrollInTheSameSession() {
        val session = InformationQuerySessionState(InformationQueryMode.COURSES.name)
        session.expandedCourseKeys.addAll(listOf("qmplus.course.1", "teaching-cloud.course.cloud"))
        session.inlineCourseCounts["qmplus.course.1"] = 40
        session.modeScrollY[InformationQueryMode.COURSES] = 137
        session.visibleQmplusRowCount = 40
        session.automaticCourseLoadAttempted = true
        repeat(3) { session.showsOtherQmCourses = !session.showsOtherQmCourses }
        assertTrue(session.showsOtherQmCourses)
        assertEquals(setOf("qmplus.course.1", "teaching-cloud.course.cloud"), session.expandedCourseKeys)
        assertEquals(40, session.inlineCourseCounts["qmplus.course.1"])
        assertEquals(137, session.modeScrollY[InformationQueryMode.COURSES])
        assertEquals(40, session.visibleQmplusRowCount)
        assertTrue(session.automaticCourseLoadAttempted)
        assertEquals(InformationQueryMode.COURSES, session.selectedMode)
    }

    @Test fun fullShuttleTimetableIsInitiallyCollapsedAndSessionOnlyTogglesItsBody() {
        val session = InformationQuerySessionState()
        assertFalse(session.fullTimetableExpanded)
        session.query = "preserve-search"
        session.modeScrollY[InformationQueryMode.SHUTTLE] = 120
        session.toggleFullTimetable()
        assertTrue(session.fullTimetableExpanded)
        session.selectedMode = InformationQueryMode.IMPORTANT_EVENTS
        session.selectedMode = InformationQueryMode.SHUTTLE
        assertTrue(session.fullTimetableExpanded)
        repeat(31) { session.toggleFullTimetable() }
        assertFalse(session.fullTimetableExpanded)
        assertEquals("preserve-search", session.query)
        assertEquals(120, session.modeScrollY[InformationQueryMode.SHUTTLE])
        assertFalse(InformationQuerySessionState().fullTimetableExpanded)
    }

    @Test
    fun fixedPhoneSegmentsUseIconsWhenTheLabelAndIconCannotFit() {
        assertTrue(InformationQueryLayoutLogic.usesIconOnlyTabs(70, 60f, 22, 4, 8))
        assertFalse(InformationQueryLayoutLogic.usesIconOnlyTabs(110, 60f, 22, 4, 8))
        assertTrue(InformationQueryLayoutLogic.usesIconOnlyTabs(110, 90f, 22, 4, 8))
        assertFalse(InformationQueryLayoutLogic.usesIconOnlyTabs(102, 60f, 22, 4, 8))
        assertEquals(InformationQueryMode.entries.size, InformationQueryMode.entries.map { it.iconResource }.distinct().size)
    }

    @Test
    fun shuttleGridUsesReferenceBreakpointsAndKeepsAnExactMinuteOutOfNextDeparture() {
        assertEquals(1, ShuttleQueryLayoutLogic.columns(575, 280, 16, 2))
        assertEquals(2, ShuttleQueryLayoutLogic.columns(576, 280, 16, 2))
        assertEquals(2, ShuttleQueryLayoutLogic.columns(1148, 280, 16, 2))
        assertEquals(1, ShuttleQueryLayoutLogic.columns(179, 86, 8))
        assertEquals(2, ShuttleQueryLayoutLogic.columns(180, 86, 8))
        assertEquals(3, ShuttleQueryLayoutLogic.columns(274, 86, 8))
        assertEquals(1, ShuttleQueryLayoutLogic.columns(220, 120, 8))
        val fullWidth = ShuttleQueryLayoutLogic.FULL_TIMETABLE_DEPARTURE_MIN_WIDTH_DP
        val fullSpacing = ShuttleQueryLayoutLogic.FULL_TIMETABLE_DEPARTURE_SPACING_DP
        assertEquals(1, ShuttleQueryLayoutLogic.columns(213, fullWidth, fullSpacing))
        assertEquals(2, ShuttleQueryLayoutLogic.columns(214, fullWidth, fullSpacing))
        assertEquals(5, ShuttleQueryLayoutLogic.columns(544, fullWidth, fullSpacing))
        val departures = listOf("08:30", "13:30", "23:59").map { TodayShuttleDeparture(it, "大巴", 1) }
        assertEquals("08:30", ShuttleQueryLayoutLogic.nextDeparture(departures, "08:29"))
        assertEquals("13:30", ShuttleQueryLayoutLogic.nextDeparture(departures, "08:30"))
        assertNull(ShuttleQueryLayoutLogic.nextDeparture(departures, "23:59"))
    }

    @Test
    fun shuttlePeriodShowsExplicitDatesWithoutInventingAnEndDate() {
        val route = TodayShuttleRoute("A", "B", "官方时段说明", emptyList())
        assertEquals("官方时段说明", ShuttleQueryLayoutLogic.periodText(route))
        assertEquals("2026-09-01 起", ShuttleQueryLayoutLogic.periodText(route.copy(periodStartDate = "2026-09-01")))
        assertEquals("2026-09-01 – 2026-09-30", ShuttleQueryLayoutLogic.periodText(route.copy(
            periodStartDate = "2026-09-01", periodEndDate = "2026-09-30",
        )))
    }

    @Test
    fun queryLayoutClearsPhoneNavigationAndKeepsTheLastModeThumbInsideItsTrack() {
        assertEquals(
            PhoneNavigationLayoutLogic.CONTENT_INSET_DP,
            InformationQueryLayoutLogic.contentBottomPaddingDp(usesBottomNavigation = true),
        )
        assertEquals(
            InformationQueryLayoutLogic.DEFAULT_CONTENT_BOTTOM_PADDING_DP,
            InformationQueryLayoutLogic.contentBottomPaddingDp(usesBottomNavigation = false),
        )

        val controlWidthPx = 319
        val insetPx = 3
        val thumbWidthPx = InformationQueryLayoutLogic.modeThumbWidthPx(
            controlWidthPx = controlWidthPx,
            horizontalPaddingPx = insetPx,
            itemCount = InformationQueryMode.entries.size,
        )
        val lastTranslationPx = InformationQueryLayoutLogic.modeThumbTranslationXPx(
            thumbWidthPx = thumbWidthPx,
            index = InformationQueryMode.entries.last().ordinal,
            itemCount = InformationQueryMode.entries.size,
        )

        assertTrue(insetPx + lastTranslationPx + thumbWidthPx <= controlWidthPx - insetPx)
        assertEquals(0, InformationQueryLayoutLogic.modeThumbTranslationXPx(thumbWidthPx, -1, 2))
    }

    @Test
    fun importantEventPagingStartsSmallAdvancesInBoundedBatchesAndRestoresSafely() {
        assertEquals(20, InformationQuerySessionState.INITIAL_EVENT_COUNT)
        assertEquals(20, InformationQuerySessionState.EVENT_PAGE_SIZE)
        assertEquals(40, ImportantEventQueryLogic.nextVisibleCount(20, 55))
        assertEquals(55, ImportantEventQueryLogic.nextVisibleCount(40, 55))
        assertEquals(55, ImportantEventQueryLogic.nextVisibleCount(55, 55))
        assertEquals(0, ImportantEventQueryLogic.nextVisibleCount(-8, -1))

        val session = InformationQuerySessionState(InformationQueryMode.IMPORTANT_EVENTS.name)
        assertEquals(InformationQueryMode.IMPORTANT_EVENTS, session.selectedMode)
        assertEquals(20, session.visibleEventCount)
        assertEquals(0, session.eventScrollY)
    }

    @Test
    fun deadlineVisualKindsGroupRelatedSwitchesButKeepEveryIndependentColorLane() {
        val competition = item(
            "competition-color", PublicDeadlineKind.COMPETITION,
            PublicDeadlineSource.CONTEST_DDL, "2035-01-01T12:00:00+08:00",
        )
        val journal = item(
            "journal-color", PublicDeadlineKind.JOURNAL_SPECIAL_ISSUE,
            PublicDeadlineSource.CONTEST_DDL, "2035-01-02T12:00:00+08:00",
        )
        val preAdmission = item(
            "pre-color", PublicDeadlineKind.PRE_ADMISSION,
            PublicDeadlineSource.CONTEST_DDL, "2035-01-03T12:00:00+08:00",
        )
        val hackathon = item(
            "hackathon-color", PublicDeadlineKind.HACKATHON,
            PublicDeadlineSource.CONTEST_DDL, "2035-01-04T12:00:00+08:00",
        )
        val school = item(
            "school-color", PublicDeadlineKind.COMPETITION,
            PublicDeadlineSource.SCHOOL_NOTICE, "2035-01-05T12:00:00+08:00",
        )
        val custom = item(
            "custom-color", PublicDeadlineKind.CUSTOM,
            PublicDeadlineSource.CUSTOM, "2035-01-06T12:00:00+08:00",
        )

        assertEquals(DeadlineVisualKind.COMPETITION, DeadlineVisualLogic.kind(competition))
        assertEquals(
            DeadlineVisualKind.CONFERENCE_OR_JOURNAL,
            DeadlineVisualLogic.kind(journal),
        )
        assertEquals(
            DeadlineVisualKind.SUMMER_CAMP_OR_PRE_ADMISSION,
            DeadlineVisualLogic.kind(preAdmission),
        )
        assertEquals(DeadlineVisualKind.HACKATHON, DeadlineVisualLogic.kind(hackathon))
        assertEquals(DeadlineVisualKind.SCHOOL_NOTICE, DeadlineVisualLogic.kind(school))
        assertEquals(DeadlineVisualKind.CUSTOM, DeadlineVisualLogic.kind(custom))
        assertEquals(
            listOf(
                DeadlineVisualKind.ASSIGNMENT,
                DeadlineVisualKind.SCHOOL_NOTICE,
                DeadlineVisualKind.COMPETITION,
                DeadlineVisualKind.CONFERENCE_OR_JOURNAL,
                DeadlineVisualKind.SUMMER_CAMP_OR_PRE_ADMISSION,
                DeadlineVisualKind.HACKATHON,
                DeadlineVisualKind.CUSTOM,
            ),
            DeadlineVisualLogic.orderedKinds(
                assignmentCount = 1,
                items = listOf(custom, hackathon, preAdmission, journal, competition, school),
            ),
        )
        assertEquals(
            listOf(DeadlineVisualKind.ASSIGNMENT, DeadlineVisualKind.SCHOOL_NOTICE),
            YearCalendarLogic.borderKinds(
                DeadlineVisualLogic.orderedKinds(
                    assignmentCount = 1,
                    items = listOf(competition, school, journal),
                ),
            ),
        )
    }


    @Test
    fun shuttleClientPinsCanonicalHttpsEndpointAndPayloadLimit() {
        var calls = 0
        val snapshot = ShuttleBusClient { uri, scheme, host, maximumBytes ->
            calls += 1
            assertEquals(CalendarDailyInfoSources.shuttleBus, uri.toString())
            assertEquals("https", scheme)
            assertEquals("where-to-study.cn", host)
            assertEquals(CalendarDailyInfoSources.shuttlePayloadLimit, maximumBytes)
            shuttlePayload()
        }.fetch()

        assertEquals(1, calls)
        assertEquals("healthy", snapshot.status)
    }

    @Test
    fun shuttleClientPreservesRedirectRejectionAsSourceSpecificError() {
        val error = assertThrows(DailyInfoClientException::class.java) {
            ShuttleBusClient { _, _, _, _ ->
                throw DailyInfoClientException("公开数据源返回了不受信任的重定向。")
            }.fetch()
        }
        assertTrue(error.message.orEmpty().contains("班车信息获取失败"))
        assertTrue(error.message.orEmpty().contains("重定向"))
    }

    @Test
    fun shuttleParserAndTodayLogicUseOnlyCurrentPeriodAndWeekday() {
        val snapshot = ShuttleBusResponseParser.parse(shuttlePayload())
        val now = Calendar.getInstance(TimeZone.getTimeZone("Asia/Shanghai")).apply {
            set(2026, Calendar.AUGUST, 31, 8, 0, 0)
            set(Calendar.MILLISECOND, 0)
        }

        val presentation = ShuttleBusLogic.today(snapshot, now)

        assertEquals(2, presentation.routes.size)
        assertEquals(listOf("08:30"), presentation.routes[0].departures.map { it.time })
        assertEquals("下一班 08:30 · 西土城路校区 → 沙河校区", presentation.nextDeparture)
        assertEquals("今日安排 2 个发车时刻 · 3 辆车", presentation.status)
        assertEquals("2026-08-19", presentation.noticePublishedAt)
        assertEquals("2026-08-27", presentation.routes[0].periodStartDate)
        assertEquals("2026-09-04", presentation.routes[0].periodEndDate)
        assertFalse(presentation.isStale)
    }

    @Test
    fun shuttleLogicDoesNotResurrectOldTimetableDuringExplicitGap() {
        val snapshot = ShuttleBusResponseParser.parse(shuttlePayload())
        val gap = Calendar.getInstance(TimeZone.getTimeZone("Asia/Shanghai")).apply {
            set(2026, Calendar.SEPTEMBER, 5, 8, 0, 0)
            set(Calendar.MILLISECOND, 0)
        }

        val presentation = ShuttleBusLogic.today(snapshot, gap)

        assertEquals("未找到当前生效的班车时刻表", presentation.status)
        assertTrue(presentation.routes.isEmpty())
        assertNull(presentation.noticeTitle)
    }

    @Test
    fun fullShuttleTimetableUsesLatestParsedNoticeAcrossPeriodsAndWeekdays() {
        val snapshot = ShuttleBusResponseParser.parse(shuttlePayload())
        val notice = ShuttleBusLogic.latestTimetableNotice(snapshot)
        assertEquals("new", notice?.id)
        assertEquals(listOf("第一时段", "第一时段", "第二时段"),
            notice?.schedules?.map { it.period.label })
        assertEquals(7, ShuttleBusLogic.timetableWeekdays.size)
        assertEquals(listOf("08:30"), ShuttleBusLogic.timetableDepartures(
            notice!!.schedules[0], "monday").map { it.time })
        assertTrue(ShuttleBusLogic.timetableDepartures(notice.schedules[0], "tuesday").isEmpty())
        assertEquals(listOf("06:50"), ShuttleBusLogic.timetableDepartures(
            notice.schedules[2], "monday").map { it.time })
        assertEquals(TimetablePeriodStatus.ACTIVE,
            ShuttleBusLogic.periodStatus(notice.schedules[0].period, "2026-08-31"))
        assertEquals(TimetablePeriodStatus.UPCOMING,
            ShuttleBusLogic.periodStatus(notice.schedules[2].period, "2026-08-31"))
        assertEquals(TimetablePeriodStatus.PAST,
            ShuttleBusLogic.periodStatus(notice.schedules[0].period, "2026-09-05"))
        assertEquals(TimetablePeriodStatus.UNCONFIRMED,
            ShuttleBusLogic.periodStatus(ShuttleBusPeriod("未标日期", null, null), "2026-08-31"))
        assertTrue(ShuttleBusLogic.isPublicHoliday(
            HolidaysSnapshot(2026, HolidayMetadata.source, "fixture",
                listOf(HolidayItem("2026-10-01", "国庆节", "holiday"))), "2026-10-01"))
        assertFalse(ShuttleBusLogic.isPublicHoliday(
            HolidaysSnapshot(2026, HolidayMetadata.source, "fixture",
                listOf(HolidayItem("2026-10-02", "国庆节", "holiday"),
                    HolidayItem("2026-10-02", "调休", "workday"))), "2026-10-02"))
        assertFalse(ShuttleBusLogic.isPublicHoliday(
            HolidaysSnapshot(2026, "device-calendar", "fixture",
                listOf(HolidayItem("2026-03-03", "元宵节", "holiday"))), "2026-03-03"))
        val now = Calendar.getInstance(TimeZone.getTimeZone("Asia/Shanghai")).apply {
            set(2026, Calendar.AUGUST, 31, 8, 0, 0)
            set(Calendar.MILLISECOND, 0)
        }
        val holidayPresentation = ShuttleBusLogic.today(snapshot, now, isPublicHoliday = true)
        assertNull("Holiday schedules must not advertise a next departure", holidayPresentation.nextDeparture)
        assertEquals("法定节假日，班车安排以学校通知为准", holidayPresentation.status)
        assertEquals(2, holidayPresentation.routes.size)
        val unknownPresentation = ShuttleBusLogic.today(snapshot, now, HolidayDayStatus.UNKNOWN)
        assertEquals("节假日安排未确认，请查看班车通知", unknownPresentation.status)
        assertNull(unknownPresentation.nextDeparture)
        assertEquals(2, unknownPresentation.routes.size)
    }

    @Test
    fun shuttleUnknownPeriodIsNotActiveAndExactDepartureMinuteIsAlreadyDeparted() {
        val parsed = ShuttleBusResponseParser.parse(shuttlePayload())
        val unknownOnly = parsed.copy(notices = listOf(parsed.notices.last()))
        val now = Calendar.getInstance(TimeZone.getTimeZone("Asia/Shanghai")).apply {
            set(2026, Calendar.AUGUST, 31, 8, 30, 0)
            set(Calendar.MILLISECOND, 0)
        }

        assertEquals(
            "未找到当前生效的班车时刻表",
            ShuttleBusLogic.today(unknownOnly, now).status,
        )
        assertEquals(
            "下一班 09:00 · 沙河校区 → 西土城路校区",
            ShuttleBusLogic.today(parsed, now).nextDeparture,
        )
    }

    @Test
    fun importantEventQuerySearchesFieldsFiltersKindsAndRetainsMissingFavorite() {
        val futureConference = item(
            "conference", PublicDeadlineKind.CONFERENCE,
            PublicDeadlineSource.CONTEST_DDL, "2026-09-02T12:00:00+08:00",
            categories = listOf("人工智能"),
            tags = listOf("CCF A"),
            metadataSource = PublicDeadlineMetadataSource(
                "CCFDDL", "https://ccfddl.com/", "trusted_community", 4,
            ),
        )
        val futureCompetition = item(
            "competition", PublicDeadlineKind.COMPETITION,
            PublicDeadlineSource.CONTEST_DDL, "2026-09-01T12:00:00+08:00",
        )
        val expiredNotice = item(
            "notice", PublicDeadlineKind.COMPETITION,
            PublicDeadlineSource.SCHOOL_NOTICE, "2026-08-01T12:00:00+08:00",
        )
        val expiredToday = item(
            "expired-today", PublicDeadlineKind.COMPETITION,
            PublicDeadlineSource.CONTEST_DDL, "2026-08-31T08:00:00+08:00",
        )
        val archivedFuture = item(
            "archived", PublicDeadlineKind.CONFERENCE,
            PublicDeadlineSource.CONTEST_DDL, "2026-09-10T12:00:00+08:00",
            archived = true,
        )
        val missingFavorite = item(
            "favorite", PublicDeadlineKind.HACKATHON,
            PublicDeadlineSource.CONTEST_DDL, "2026-09-03T12:00:00+08:00",
        )
        val custom = item(
            "custom", PublicDeadlineKind.CUSTOM,
            PublicDeadlineSource.CUSTOM, "2026-09-04T12:00:00+08:00",
        )

        val nowMillis = OffsetDateTime.parse("2026-08-31T12:00:00+08:00")
            .toInstant().toEpochMilli()
        val default = ImportantEventQueryLogic.filter(
            liveItems = listOf(
                futureConference, expiredNotice, expiredToday,
                archivedFuture, futureCompetition, custom,
            ),
            favorites = listOf(missingFavorite),
            query = "",
            category = ImportantEventCategory.ALL,
            showsEnded = false,
            nowMillis = nowMillis,
        )
        assertEquals(
            listOf("competition", "conference", "favorite"),
            default.map(PublicDeadlineItem::id),
        )
        assertEquals(
            listOf("conference"),
            ImportantEventQueryLogic.filter(
                liveItems = listOf(futureConference, futureCompetition),
                favorites = emptyList(),
                query = "trusted community",
                category = ImportantEventCategory.CONFERENCE,
                metadataCategory = "人工智能",
                showsEnded = false,
                nowMillis = nowMillis,
            ).map(PublicDeadlineItem::id),
        )
        assertEquals(
            listOf("notice"),
            ImportantEventQueryLogic.filter(
                liveItems = listOf(expiredNotice, expiredToday, archivedFuture),
                favorites = emptyList(),
                query = "",
                category = ImportantEventCategory.SCHOOL_NOTICE,
                showsEnded = true,
                nowMillis = nowMillis,
            ).map(PublicDeadlineItem::id),
        )
        assertEquals(
            listOf("人工智能"),
            ImportantEventQueryLogic.metadataCategories(
                listOf(futureConference),
                emptyList(),
                ImportantEventCategory.CONFERENCE,
                showsEnded = false,
                nowMillis = nowMillis,
            ),
        )
    }

    @Test
    fun availableEventTypesComeFromRemoteAndFavoriteCatalogButExcludeCustomSources() {
        val competition = item(
            "competition", PublicDeadlineKind.COMPETITION,
            PublicDeadlineSource.CONTEST_DDL, "2026-09-01T12:00:00+08:00",
        )
        val conference = item(
            "conference", PublicDeadlineKind.CONFERENCE,
            PublicDeadlineSource.CONTEST_DDL, "2026-09-02T12:00:00+08:00",
        )
        val schoolNotice = item(
            "school", PublicDeadlineKind.COMPETITION,
            PublicDeadlineSource.SCHOOL_NOTICE, "2026-09-03T12:00:00+08:00",
        )
        val favoriteJournal = item(
            "journal", PublicDeadlineKind.JOURNAL_SPECIAL_ISSUE,
            PublicDeadlineSource.CONTEST_DDL, "2026-09-04T12:00:00+08:00",
        )
        val customPreAdmission = item(
            "custom", PublicDeadlineKind.PRE_ADMISSION,
            PublicDeadlineSource.CUSTOM, "2026-09-05T12:00:00+08:00",
        )

        assertEquals(
            listOf(
                ImportantEventCategory.ALL,
                ImportantEventCategory.COMPETITION,
                ImportantEventCategory.CONFERENCE,
                ImportantEventCategory.JOURNAL_SPECIAL_ISSUE,
                ImportantEventCategory.SCHOOL_NOTICE,
            ),
            ImportantEventQueryLogic.availableTypeFilters(
                listOf(competition, conference, schoolNotice, customPreAdmission),
                listOf(favoriteJournal),
            ),
        )
    }

    @Test
    fun metadataCategoriesFollowSelectedTypeAndEndedState() {
        val nowMillis = OffsetDateTime.parse("2026-08-31T12:00:00+08:00")
            .toInstant().toEpochMilli()
        val futureConference = item(
            "future-conference", PublicDeadlineKind.CONFERENCE,
            PublicDeadlineSource.CONTEST_DDL, "2026-09-02T12:00:00+08:00",
            categories = listOf("人工智能"),
        )
        val expiredConference = item(
            "expired-conference", PublicDeadlineKind.CONFERENCE,
            PublicDeadlineSource.CONTEST_DDL, "2026-08-01T12:00:00+08:00",
            categories = listOf("系统"),
        )
        val futureCompetition = item(
            "future-competition", PublicDeadlineKind.COMPETITION,
            PublicDeadlineSource.CONTEST_DDL, "2026-09-03T12:00:00+08:00",
            categories = listOf("数学建模"),
        )
        val custom = item(
            "custom", PublicDeadlineKind.CUSTOM,
            PublicDeadlineSource.CUSTOM, "2026-09-04T12:00:00+08:00",
            categories = listOf("自定义"),
        )
        val catalog = listOf(futureConference, expiredConference, futureCompetition, custom)

        assertEquals(
            listOf("人工智能"),
            ImportantEventQueryLogic.metadataCategories(
                catalog,
                emptyList(),
                ImportantEventCategory.CONFERENCE,
                showsEnded = false,
                nowMillis = nowMillis,
            ),
        )
        assertEquals(
            listOf("人工智能", "系统"),
            ImportantEventQueryLogic.metadataCategories(
                catalog,
                emptyList(),
                ImportantEventCategory.CONFERENCE,
                showsEnded = true,
                nowMillis = nowMillis,
            ),
        )
        assertEquals(
            listOf("数学建模"),
            ImportantEventQueryLogic.metadataCategories(
                catalog,
                emptyList(),
                ImportantEventCategory.COMPETITION,
                showsEnded = false,
                nowMillis = nowMillis,
            ),
        )
    }

    @Test
    fun unavailableTypeAndMetadataSelectionsFallBackSafely() {
        val nowMillis = OffsetDateTime.parse("2026-08-31T12:00:00+08:00")
            .toInstant().toEpochMilli()
        val conference = item(
            "conference", PublicDeadlineKind.CONFERENCE,
            PublicDeadlineSource.CONTEST_DDL, "2026-09-02T12:00:00+08:00",
            categories = listOf("人工智能"),
        )

        assertEquals(
            ImportantEventFilterSelection(ImportantEventCategory.ALL, null),
            ImportantEventQueryLogic.normalizedSelection(
                listOf(conference),
                emptyList(),
                ImportantEventCategory.PRE_ADMISSION,
                "预推免",
                showsEnded = false,
                nowMillis = nowMillis,
            ),
        )
        assertEquals(
            ImportantEventFilterSelection(ImportantEventCategory.CONFERENCE, null),
            ImportantEventQueryLogic.normalizedSelection(
                listOf(conference),
                emptyList(),
                ImportantEventCategory.CONFERENCE,
                "系统",
                showsEnded = false,
                nowMillis = nowMillis,
            ),
        )
        assertEquals(
            ImportantEventFilterSelection(ImportantEventCategory.CONFERENCE, "人工智能"),
            ImportantEventQueryLogic.normalizedSelection(
                listOf(conference),
                emptyList(),
                ImportantEventCategory.CONFERENCE,
                "人工智能",
                showsEnded = false,
                nowMillis = nowMillis,
            ),
        )
    }

    @Test
    fun publicDeadlineParserAcceptsEverySupportedPublicTypeIncludingConference() {
        val types = listOf(
            "competition", "conference", "journal_special_issue",
            "hackathon", "summer_camp", "pre_admission",
        )
        val records = types.mapIndexed { index, type ->
            """{"id":"$index","name":"$type","event_type":"$type","primary_deadline":"2026-09-0${index + 1}T12:00:00+08:00"}"""
        }.joinToString(",")
        val parsed = PublicDeadlineResponseParser.parseIndex("""{"items":[$records]}""")
            .values.flatten()

        assertEquals(types.toSet(), parsed.map { it.kind.wireValue }.toSet())
    }

    private fun item(
        id: String,
        kind: PublicDeadlineKind,
        source: PublicDeadlineSource,
        deadline: String,
        categories: List<String> = emptyList(),
        tags: List<String> = emptyList(),
        metadataSource: PublicDeadlineMetadataSource? = null,
        archived: Boolean = false,
    ) = PublicDeadlineItem(
        id = id,
        name = id,
        kind = kind,
        source = source,
        deadline = deadline,
        organizer = "主办方",
        officialURL = null,
        categories = categories,
        tags = tags,
        metadataSource = metadataSource,
        archived = archived,
    )

    private fun shuttlePayload(): String = """{
      "schema_version":"1.0",
      "generated_at":"2026-08-31T00:00:00.000Z",
      "status":"healthy",
      "source":{"name":"北京邮电大学后勤部","page_url":"https://hq.bupt.edu.cn/tzgg.htm"},
      "items":[
        {
          "id":"new","title":"最新班车通知","published_at":"2026-08-19",
          "source_url":"https://hq.bupt.edu.cn/info/1010/1541.htm",
          "kind":"regular_schedule","parse_status":"parsed",
          "stops":[{"campus":"西土城路校区","location":"教三楼西侧"}],
          "notes":["请提前五分钟候车。"],
          "schedules":[
            {
              "period":{"label":"第一时段","start_date":"2026-08-27","end_date":"2026-09-04"},
              "from":"西土城路校区","to":"沙河校区","parse_status":"parsed",
              "rows":[
                {"departure_time":"08:30","services":{"monday":{"vehicle":"大巴","count":1}}},
                {"departure_time":"09:30","services":{"monday":null}}
              ]
            },
            {
              "period":{"label":"第一时段","start_date":"2026-08-27","end_date":"2026-09-04"},
              "from":"沙河校区","to":"西土城路校区","parse_status":"parsed",
              "rows":[{"departure_time":"09:00","services":{"monday":{"vehicle":"大巴","count":2}}}]
            },
            {
              "period":{"label":"第二时段","start_date":"2026-09-07","end_date":null},
              "from":"西土城路校区","to":"沙河校区","parse_status":"parsed",
              "rows":[{"departure_time":"06:50","services":{"monday":{"vehicle":"大巴","count":2}}}]
            }
          ]
        },
        {
          "id":"old","title":"旧班车通知","published_at":"2026-04-02",
          "kind":"temporary_adjustment","parse_status":"parsed",
          "stops":[],"notes":[],
          "schedules":[{
            "period":{"label":"通知所示时段","start_date":null,"end_date":null},
            "from":"西土城路校区","to":"沙河校区","parse_status":"parsed",
            "rows":[{"departure_time":"07:00","services":{"monday":{"vehicle":"大巴","count":1}}}]
          }]
        }
      ]
    }"""
}
