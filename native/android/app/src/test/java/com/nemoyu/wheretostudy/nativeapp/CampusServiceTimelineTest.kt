package com.nemoyu.wheretostudy.nativeapp

import org.junit.Assert.*
import org.junit.Test

class CampusServiceTimelineTest {
    private val monday = "2026-12-14"
    private val saturday = "2026-12-19"
    private val meal = ServicePeriod(330, 510, "早餐")
    private val continuous = ServicePeriod(600, 1440, "工作日")
    private val dining = service("食堂", meal, weekdaysOnly = true)
    private val shop = service("商铺", continuous)
    private val self = service("商铺", continuous, selfService = true)

    @Test fun proportionUsesSharedCampusDomainAndSelfServiceExpandsToMidnight() {
        val regular = ServiceTimelineScale.forMatches(listOf(dining, shop), listOf(estimate(shop)))
        assertEquals(300, regular.start)
        assertEquals(0f, regular.fraction(300), 0f)
        assertEquals(1f, regular.fraction(1440), 0f)
        assertEquals(300f / 1140, regular.fraction(600), .00001f)
        assertFalse(regular.shows(299))
        assertTrue(regular.shows(300))
        val selfScale = ServiceTimelineScale.forMatches(listOf(self), listOf(estimate(self)))
        assertEquals(listOf(0, 360, 720, 1080, 1440), selfScale.ticks)
        assertTrue(selfScale.shows(0))
        assertEquals(.5f, selfScale.fraction(720), 0f)
        assertEquals(360, ServiceTimelineScale.forMatches(listOf(shop), emptyList()).start)
    }

    @Test fun boundariesRespectStateAndServiceRulesAndOnlyDiningMealsAreGreen() {
        val before = ServiceTimelineRow.from(estimate(dining, ServiceState.CLOSED), monday, 329)
        val opening = ServiceTimelineRow.from(estimate(dining), monday, 330)
        val closing = ServiceTimelineRow.from(estimate(dining, ServiceState.CLOSED), monday, 510)
        assertTrue(before.active.isEmpty())
        assertTrue(opening.isMeal(meal))
        assertEquals(listOf(meal), opening.active)
        assertTrue(closing.active.isEmpty())
        val holiday = ServiceTimelineRow.from(estimate(dining, ServiceState.UNKNOWN), monday, 330)
        val weekend = ServiceTimelineRow.from(estimate(dining, ServiceState.CLOSED), saturday, 330)
        listOf(holiday, weekend).forEach { row ->
            assertTrue(row.muted)
            assertEquals(listOf(meal), row.periods)
            assertTrue(row.active.isEmpty())
        }
        val serving = ServiceTimelineRow.from(estimate(shop), monday, 1439)
        assertFalse(serving.isMeal(continuous))
        assertEquals(listOf(continuous), serving.active)
        assertTrue(ServiceTimelineRow.from(estimate(self), monday, 0).active.isEmpty())
        assertEquals(listOf(continuous), ServiceTimelineRow.from(estimate(self), monday, 600).active)
    }

    private fun service(category: String, period: ServicePeriod, weekdaysOnly: Boolean = false, selfService: Boolean = false) =
        CampusService(category, "Fixture", "Fixture", null, null, null, listOf(period),
            weekdaysOnly = weekdaysOnly, selfService = selfService)

    private fun estimate(service: CampusService, state: ServiceState = ServiceState.OPEN) =
        ServiceEstimate(service, service.periods, state, null)
}
