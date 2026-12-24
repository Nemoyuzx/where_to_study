package com.nemoyu.wheretostudy.nativeapp

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class AdaptiveLayoutLogicTest {
    @Test
    fun phoneNavigationIsWiderAndShorterWhileRetainingAContentSafetyGap() {
        assertEquals(56, PhoneNavigationLayoutLogic.HEIGHT_DP)
        assertEquals(46, PhoneNavigationLayoutLogic.ITEM_HEIGHT_DP)
        assertEquals(32, PhoneNavigationLayoutLogic.HORIZONTAL_MARGIN_DP)
        assertTrue(
            PhoneNavigationLayoutLogic.ITEM_HEIGHT_DP < PhoneNavigationLayoutLogic.HEIGHT_DP,
        )
        assertEquals(
            PhoneNavigationLayoutLogic.HEIGHT_DP +
                PhoneNavigationLayoutLogic.BOTTOM_MARGIN_DP +
                PhoneNavigationLayoutLogic.CONTENT_GAP_DP,
            PhoneNavigationLayoutLogic.CONTENT_INSET_DP,
        )
    }

    @Test
    fun collapsedNavigationItemsAreCenteredSquaresInsideTheRail() {
        assertEquals(72, AdaptiveLayoutLogic.COLLAPSED_NAVIGATION_WIDTH_DP)
        assertEquals(48, AdaptiveLayoutLogic.COLLAPSED_NAVIGATION_ITEM_SIZE_DP)
        assertTrue(
            AdaptiveLayoutLogic.COLLAPSED_NAVIGATION_ITEM_SIZE_DP <
                AdaptiveLayoutLogic.COLLAPSED_NAVIGATION_WIDTH_DP,
        )
    }

    @Test
    fun widthClassesUseActualWindowBreakpoints() {
        assertEquals(WindowWidthClass.COMPACT, AdaptiveLayoutLogic.widthClass(0))
        assertEquals(WindowWidthClass.COMPACT, AdaptiveLayoutLogic.widthClass(699))
        assertEquals(WindowWidthClass.MEDIUM, AdaptiveLayoutLogic.widthClass(700))
        assertEquals(WindowWidthClass.MEDIUM, AdaptiveLayoutLogic.widthClass(999))
        assertEquals(WindowWidthClass.EXPANDED, AdaptiveLayoutLogic.widthClass(1_000))
        assertEquals(WindowWidthClass.EXPANDED, AdaptiveLayoutLogic.widthClass(1_600))
    }

    @Test
    fun navigationChangesAtWindowBreakpointsWithoutAFeature() {
        val compact = AdaptiveLayoutLogic.resolve(699)
        val medium = AdaptiveLayoutLogic.resolve(700)
        val expanded = AdaptiveLayoutLogic.resolve(1_000)

        assertTrue(compact.usesBottomNavigation)
        assertEquals(0, compact.navigationWidthDp)
        assertEquals(699, compact.contentWidthDp)
        assertFalse(medium.usesBottomNavigation)
        assertEquals(210, medium.navigationWidthDp)
        assertEquals(490, medium.contentWidthDp)
        assertEquals(230, expanded.navigationWidthDp)
        assertEquals(770, expanded.contentWidthDp)
    }

    @Test
    fun collapsedRailReturnsTabletWidthToResponsiveContent() {
        val expanded = AdaptiveLayoutLogic.resolve(windowWidthDp = 900)
        val collapsed = AdaptiveLayoutLogic.resolve(
            windowWidthDp = 900,
            navigationCollapsed = true,
        )

        assertEquals(210, expanded.navigationWidthDp)
        assertEquals(690, expanded.contentWidthDp)
        assertEquals(AdaptiveLayoutLogic.COLLAPSED_NAVIGATION_WIDTH_DP, collapsed.navigationWidthDp)
        assertEquals(828, collapsed.contentWidthDp)
        assertFalse(collapsed.usesBottomNavigation)
    }

    @Test
    fun nearSquareInnerWindowDefaultsToIconRailInBothOrientationsAndDensities() {
        for (density in listOf(2.625, 3.0, 3.5)) {
            for ((widthPx, heightPx) in listOf(2352 to 2172, 2172 to 2352)) {
                val availableWidthDp = ((widthPx - 80) / density).toInt()
                val spec = AdaptiveLayoutLogic.resolve(
                    windowWidthDp = (widthPx / density).toInt(),
                    windowHeightDp = (heightPx / density).toInt(),
                    availableWidthDp = availableWidthDp,
                )

                assertFalse(spec.usesBottomNavigation)
                assertTrue(spec.navigationCollapsed)
                assertEquals(AdaptiveLayoutLogic.COLLAPSED_NAVIGATION_WIDTH_DP, spec.navigationWidthDp)
                assertEquals(0, spec.hingeSpacerDp)
                assertEquals(availableWidthDp - spec.navigationWidthDp, spec.contentWidthDp)
            }
        }
    }

    @Test
    fun explicitExpansionOverridesTheNearSquareDefaultEvenBelowTheTabletWidthBreakpoint() {
        val default = AdaptiveLayoutLogic.resolve(windowWidthDp = 620, windowHeightDp = 672)
        val expanded = AdaptiveLayoutLogic.resolve(
            windowWidthDp = 620,
            windowHeightDp = 672,
            navigationCollapsed = false,
        )

        assertTrue(default.navigationCollapsed)
        assertFalse(expanded.navigationCollapsed)
        assertFalse(expanded.usesBottomNavigation)
        assertTrue(expanded.navigationWidthDp > default.navigationWidthDp)
        assertEquals(620 - expanded.navigationWidthDp, expanded.contentWidthDp)
    }

    @Test
    fun ordinaryPhoneAndRectangularTabletKeepTheirNavigationDefaults() {
        val smallNearSquare = AdaptiveLayoutLogic.resolve(windowWidthDp = 588, windowHeightDp = 543)
        val portraitPhone = AdaptiveLayoutLogic.resolve(windowWidthDp = 420, windowHeightDp = 920)
        val landscapeTablet = AdaptiveLayoutLogic.resolve(windowWidthDp = 1280, windowHeightDp = 800)

        assertTrue(smallNearSquare.usesBottomNavigation)
        assertTrue(portraitPhone.usesBottomNavigation)
        assertFalse(landscapeTablet.usesBottomNavigation)
        assertFalse(landscapeTablet.navigationCollapsed)
    }

    @Test
    fun collapsedRailUsesTheWholeSeventyTwoDpContainerForCenteredIcons() {
        assertEquals(
            0,
            AdaptiveLayoutLogic.navigationHorizontalPaddingDp(
                collapsed = true,
                widthClass = WindowWidthClass.MEDIUM,
            ),
        )
        assertEquals(
            16,
            AdaptiveLayoutLogic.navigationHorizontalPaddingDp(
                collapsed = false,
                widthClass = WindowWidthClass.MEDIUM,
            ),
        )
        assertEquals(
            20,
            AdaptiveLayoutLogic.navigationHorizontalPaddingDp(
                collapsed = false,
                widthClass = WindowWidthClass.EXPANDED,
            ),
        )
    }

    @Test
    fun collapsedFoldableRailKeepsContentBeyondTheHinge() {
        val collapsed = AdaptiveLayoutLogic.resolve(
            windowWidthDp = 1_200,
            availableWidthDp = 1_200,
            verticalHinge = VerticalHingeBoundsDp(left = 590, right = 610),
            navigationCollapsed = true,
        )

        assertEquals(72, collapsed.navigationWidthDp)
        assertEquals(538, collapsed.hingeSpacerDp)
        assertEquals(610, collapsed.navigationWidthDp + collapsed.hingeSpacerDp)
        assertEquals(590, collapsed.contentWidthDp)
    }

    @Test
    fun collapsedPreferenceDoesNotReplaceCompactBottomNavigation() {
        val compact = AdaptiveLayoutLogic.resolve(
            windowWidthDp = 699,
            navigationCollapsed = true,
        )

        assertTrue(compact.usesBottomNavigation)
        assertEquals(0, compact.navigationWidthDp)
        assertEquals(699, compact.contentWidthDp)
    }

    @Test
    fun classificationUsesWindowWidthWhileContentUsesAvailableWidth() {
        val spec = AdaptiveLayoutLogic.resolve(
            windowWidthDp = 700,
            availableWidthDp = 676,
        )

        assertEquals(WindowWidthClass.MEDIUM, spec.widthClass)
        assertEquals(210, spec.navigationWidthDp)
        assertEquals(466, spec.contentWidthDp)
    }

    @Test
    fun verticalHingeSpacerMovesContentPastAFeature() {
        val spec = AdaptiveLayoutLogic.resolve(
            windowWidthDp = 1_200,
            windowHeightDp = 1_100,
            availableWidthDp = 1_200,
            verticalHinge = VerticalHingeBoundsDp(left = 590, right = 610),
        )

        assertEquals(WindowWidthClass.EXPANDED, spec.widthClass)
        assertFalse(spec.navigationCollapsed)
        assertEquals(230, spec.navigationWidthDp)
        assertEquals(380, spec.hingeSpacerDp)
        assertEquals(590, spec.contentWidthDp)
        assertEquals(610, spec.navigationWidthDp + spec.hingeSpacerDp)
    }

    @Test
    fun hingeBeforePreferredNavigationShrinksNavigationIntoLeftPane() {
        val spec = AdaptiveLayoutLogic.resolve(
            windowWidthDp = 900,
            availableWidthDp = 900,
            verticalHinge = VerticalHingeBoundsDp(left = 160, right = 180),
        )

        assertEquals(160, spec.navigationWidthDp)
        assertEquals(20, spec.hingeSpacerDp)
        assertEquals(720, spec.contentWidthDp)
    }

    @Test
    fun invalidOrOutOfWindowFeaturesDoNotAddSpacer() {
        assertEquals(
            0,
            AdaptiveLayoutLogic.resolve(
                windowWidthDp = 900,
                verticalHinge = VerticalHingeBoundsDp(450, 400),
            ).hingeSpacerDp,
        )
        assertEquals(
            0,
            AdaptiveLayoutLogic.resolve(
                windowWidthDp = 900,
                verticalHinge = VerticalHingeBoundsDp(900, 920),
            ).hingeSpacerDp,
        )
        assertEquals(
            0,
            AdaptiveLayoutLogic.resolve(
                windowWidthDp = 900,
                verticalHinge = VerticalHingeBoundsDp(0, 20),
            ).hingeSpacerDp,
        )
    }

    @Test
    fun compactWindowUsesTwoPanesAroundAReportedVerticalFeature() {
        val spec = AdaptiveLayoutLogic.resolve(
            windowWidthDp = 540,
            availableWidthDp = 540,
            verticalHinge = VerticalHingeBoundsDp(left = 260, right = 280),
        )

        assertFalse(spec.usesBottomNavigation)
        assertTrue(spec.avoidsVerticalHinge)
        assertEquals(260, spec.navigationWidthDp)
        assertEquals(20, spec.hingeSpacerDp)
        assertEquals(260, spec.contentWidthDp)
    }

    @Test
    fun plannerColumnsUseContentPaneWidthRatherThanWholeDeviceWidth() {
        assertEquals(3, AdaptiveContentLogic.plannerSlotColumns(320))
        assertEquals(3, AdaptiveContentLogic.plannerSlotColumns(479))
        assertEquals(4, AdaptiveContentLogic.plannerSlotColumns(480))
        assertEquals(6, AdaptiveContentLogic.plannerSlotColumns(600))
        assertEquals(7, AdaptiveContentLogic.plannerSlotColumns(840))

        assertEquals(2, AdaptiveContentLogic.plannerBuildingColumns(479))
        assertEquals(3, AdaptiveContentLogic.plannerBuildingColumns(480))
        assertEquals(4, AdaptiveContentLogic.plannerBuildingColumns(600))
        assertEquals(5, AdaptiveContentLogic.plannerBuildingColumns(840))

        assertEquals(3, AdaptiveContentLogic.plannerSummaryColumns(320))
        assertEquals(3, AdaptiveContentLogic.plannerSummaryColumns(479))
        assertEquals(3, AdaptiveContentLogic.plannerSummaryColumns(480))

        assertEquals(1, AdaptiveContentLogic.plannerResultColumns(599))
        assertEquals(2, AdaptiveContentLogic.plannerResultColumns(600))
        assertEquals(2, AdaptiveContentLogic.plannerResultColumns(840))
    }

    @Test
    fun classroomQueryCampusIsIndependentFromTheDefaultCampusValue() {
        val defaultCampusID = "01"
        val queryState = PlannerQueryState(defaultCampusID)

        queryState.selectCampus("04")

        assertEquals("01", defaultCampusID)
        assertEquals("04", queryState.campusID)
    }

    @Test
    fun plannerWeatherCardStartsCollapsedAndOnlyChangesAfterUserToggle() {
        val queryState = PlannerQueryState("01")

        assertFalse(queryState.weatherExpanded)
        queryState.toggleWeather()
        assertTrue(queryState.weatherExpanded)
        queryState.toggleWeather()
        assertFalse(queryState.weatherExpanded)
    }

    @Test
    fun plannerSelectionsSurviveAdaptivePageRebuilds() {
        val state = PlannerQueryState("01")
        state.ensureSlotSelection(0..5, personalBusySlots = setOf(1, 2))
        state.selectedBuildings += "教1"
        state.selectedSlots.remove(4)

        // A new PlannerPage calls ensure again after a rail/fold rebuild; it
        // must not replace the user's existing filters with fresh defaults.
        state.ensureSlotSelection(0..5, personalBusySlots = setOf(3))

        assertEquals(setOf(0, 3, 5), state.selectedSlots)
        assertEquals(setOf("教1"), state.selectedBuildings)
    }

    @Test fun plannerProvisionalDefaultsFollowLateScheduleAndSubsequentTermOrAccountBusySlots() {
        val state = PlannerQueryState("01")
        state.ensureSlotSelection(0..5, emptySet())
        assertEquals((0..5).toSet(), state.selectedSlots)
        state.ensureSlotSelection(0..5, setOf(1, 2))
        assertEquals(setOf(0, 3, 4, 5), state.selectedSlots)
        // A new term/account can free previous slots and occupy different ones.
        state.ensureSlotSelection(0..5, setOf(4, 5))
        assertEquals(setOf(0, 1, 2, 3), state.selectedSlots)
        assertEquals(state.selectedSlots, state.effectiveSlotSelection(setOf(4, 5)))
    }

    @Test fun latePersonalSchedulePreservesManualIntentButBusySlotsNeverReachTheEffectiveQuery() {
        val state = PlannerQueryState("01")
        state.ensureSlotSelection(0..5, emptySet())
        state.markSlotSelectionEdited()
        state.selectedSlots.clear(); state.selectedSlots += setOf(0, 1, 3)
        state.ensureSlotSelection(0..5, setOf(1, 2))
        assertEquals(setOf(0, 1, 3), state.selectedSlots)
        assertEquals(setOf(0, 3), state.effectiveSlotSelection(setOf(1, 2)))
        state.ensureSlotSelection(0..5, setOf(0, 3))
        assertEquals(setOf(1), state.effectiveSlotSelection(setOf(0, 3)))
        state.usePersonalSchedule = false
        assertEquals(setOf(0, 1, 3), state.effectiveSlotSelection(setOf(0, 3)))
    }

    @Test fun anExplicitClearStaysEmptyWhenTheScheduleArrivesOrTheAccountChanges() {
        val state = PlannerQueryState("01")
        state.ensureSlotSelection(0..5, emptySet())
        state.markSlotSelectionEdited(); state.selectedSlots.clear()
        state.ensureSlotSelection(0..5, setOf(1, 2))
        state.ensureSlotSelection(0..5, emptySet())
        assertTrue(state.selectedSlots.isEmpty())
        assertTrue(state.effectiveSlotSelection(setOf(1, 2)).isEmpty())
    }

    @Test fun endingPeriodIsExcludedAtTheShanghaiEndMinuteAndTheCurrentPeriodStaysAvailable() {
        val beforeEnd = QmplusSnapshotCodec.parseUTCDate("2026-12-14T00:44:59.500Z")!!.time
        val exactlyEnd = QmplusSnapshotCodec.parseUTCDate("2026-12-14T00:45:00Z")!!.time
        assertEquals(emptySet<Int>(), PlannerPeriodClock.endedAt(CampusPublicDay.clockMinutes(beforeEnd)))
        assertEquals(500L, PlannerPeriodClock.untilNextEnding(beforeEnd))
        assertEquals(setOf(0), PlannerPeriodClock.endedAt(CampusPublicDay.clockMinutes(exactlyEnd)))
        assertEquals(setOf(0), PlannerPeriodClock.endedAt(9 * 60 + 10))
        assertEquals((0..13).toSet(), PlannerPeriodClock.endedAt(20 * 60 + 55))
    }

    @Test fun plannerFitsScaledTimeLabelsWithoutReducingStandardWideLayouts() {
        assertEquals(2, AdaptiveContentLogic.plannerSlotColumns(320, 672, 228, 10))
        assertEquals(3, AdaptiveContentLogic.plannerSlotColumns(320, 672, 185, 10))
        assertEquals(7, AdaptiveContentLogic.plannerSlotColumns(900, 2170, 250, 10))
    }

    @Test fun classroomDatesUseEveryOptionAndBalanceRowsAgainstTheMeasuredLabelWidth() {
        assertEquals(listOf(8), AdaptiveContentLogic.classroomDateRows(8, 340, 38, 2))
        assertEquals(listOf(4, 4), AdaptiveContentLogic.classroomDateRows(8, 340, 62, 2))
        assertEquals(listOf(3, 3, 2), AdaptiveContentLogic.classroomDateRows(8, 222, 64, 2))
        assertEquals(listOf(3, 2, 2), AdaptiveContentLogic.classroomDateRows(7, 222, 64, 2))
        assertEquals(listOf(4, 3), AdaptiveContentLogic.classroomDateRows(7, 340, 55, 2))
        assertEquals(listOf(2), AdaptiveContentLogic.classroomDateRows(2, 340, 60, 2))
        assertEquals(List(8) { 1 }, AdaptiveContentLogic.classroomDateRows(8, 52, 100, 2))
        assertEquals(listOf(1), AdaptiveContentLogic.classroomDateRows(1, 340, 38, 2))
    }

    @Test fun chineseClassroomDatesUseShortLabelsOnlyWhenFullWeekdaysWouldBeCrowded() {
        assertTrue(AdaptiveContentLogic.compactChineseClassroomDates(8, 340, 2, 28, 44, 6))
        assertFalse(AdaptiveContentLogic.compactChineseClassroomDates(7, 340, 2, 28, 44, 6))
        assertTrue(AdaptiveContentLogic.compactChineseClassroomDates(7, 340, 2, 45, 44, 6))
        assertFalse(AdaptiveContentLogic.compactChineseClassroomDates(8, 640, 2, 45, 44, 6))
    }

    @Test fun excludingPastPeriodsOnlyChangesTodayAndDisablingMakesThemSelectableAgain() {
        val state = PlannerQueryState("01")
        val minute = 9 * 60 + 10
        val busy = setOf(2)
        state.ensureSlotSelection(0..5, busy)
        assertEquals(emptySet<Int>(), state.pastPeriods(true, minute))
        assertEquals(setOf(0, 1, 3, 4, 5), state.selectedSlots)

        state.changePastPeriodFilter(true, minute)
        assertEquals(setOf(1, 3, 4, 5), state.selectedSlots)
        assertEquals(setOf(0, 1, 3, 4, 5), state.slotsFor(showsToday = false))
        assertEquals(emptySet<Int>(), state.pastPeriods(false, minute))
        assertEquals(setOf(0, 1, 3, 4, 5), state.effectiveSlotSelection(busy, showsToday = false))

        state.changePastPeriodFilter(false, minute)
        state.ensureSlotSelection(0..5, busy)
        assertEquals(emptySet<Int>(), state.pastPeriods(true, minute))
        assertEquals(setOf(1, 3, 4, 5), state.selectedSlots)
        state.selectedSlots += 0
        assertTrue(0 in state.effectiveSlotSelection(busy))
    }

    @Test fun selectingFreeAndRefreshingNeverReintroduceEndedPeriodsWhileExclusionIsOn() {
        val state = PlannerQueryState("01")
        state.ensureSlotSelection(0..5, setOf(2))
        state.changePastPeriodFilter(true, 8 * 60 + 45)
        val ended = state.pastPeriods(showsToday = true, nowMinute = 9 * 60 + 35)
        state.removePastPeriods(ended)
        assertEquals(setOf(3, 4, 5), state.selectedSlots)
        state.ensureSlotSelection(0..5, personalBusySlots = emptySet(), past = ended)
        assertEquals(setOf(2, 3, 4, 5), state.selectedSlots)

        state.markSlotSelectionEdited()
        state.selectedSlots.clear()
        state.selectFreeSlots(0..5, setOf(4), showsToday = true, past = ended)
        assertEquals(setOf(2, 3, 5), state.selectedSlots)
        assertEquals(setOf(0, 1, 3, 4, 5), state.slotsFor(showsToday = false))
    }

    @Test
    fun compactYearCalendarAlwaysUsesTwoMonthColumns() {
        assertEquals(2, YearCalendarLogic.columns(320))
        assertEquals(2, YearCalendarLogic.columns(699))
        assertEquals(3, YearCalendarLogic.columns(700))
        assertEquals(4, YearCalendarLogic.columns(1_100))
    }
}
