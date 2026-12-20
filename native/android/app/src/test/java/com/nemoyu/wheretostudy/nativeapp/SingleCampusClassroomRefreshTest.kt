package com.nemoyu.wheretostudy.nativeapp

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SingleCampusClassroomRefreshTest {
    @Test
    fun parserSupportsSingleCampusPayload() {
        val xitucheng = AppMetadata.campuses.first { it.id == "01" }
        val payload = JSONObject().put("code", "1").put(
            "data",
            JSONArray().put(
                JSONObject()
                    .put("NODENAME", "第1节")
                    .put("CLASSROOMS", "教3-201(60)"),
            ),
        )

        val parsed = SjdClassroomParser.parse(
            payloads = mapOf("01" to payload),
            targetDate = "2026-12-20",
            fetchedAt = "2026-12-20T21:00:00+08:00",
            campusesToParse = listOf(xitucheng),
        )

        assertEquals(listOf("01"), parsed.campuses.map(CampusClassrooms::campusID))
        assertEquals(1, parsed.campuses.first().rooms.size)
        assertEquals("教3-201", parsed.campuses.first().rooms.first().name)
    }

    @Test
    fun mergePreservesOtherCampusForSameDateInCanonicalOrder() {
        val shaheOnly = cacheFor("2026-12-20", "2026-12-20T09:00:00+08:00", campus("04", "沙河", "2026-12-20", "N101"))
        val xituchengOnly = cacheFor("2026-12-20", "2026-12-20T09:05:00+08:00", campus("01", "西土城", "2026-12-20", "教3-201"))

        val merged = ClassroomCacheMergeLogic.merge(shaheOnly, xituchengOnly)

        assertEquals(listOf("01", "04"), merged.campuses.map(CampusClassrooms::campusID))
        assertEquals("2026-12-20T09:05:00+08:00", merged.fetchedAt)
    }

    @Test
    fun mergeDropsPreviousDayCacheWhenDateChanges() {
        val yesterday = cacheFor("2026-12-19", "2026-12-19T09:00:00+08:00", campus("04", "沙河", "2026-12-19", "N101"))
        val todayXitucheng = cacheFor("2026-12-20", "2026-12-20T09:00:00+08:00", campus("01", "西土城", "2026-12-20", "教3-201"))

        val merged = ClassroomCacheMergeLogic.merge(yesterday, todayXitucheng)

        assertEquals(listOf("01"), merged.campuses.map(CampusClassrooms::campusID))
    }

    @Test
    fun coverageCheckDistinguishesSingleCampusAndAllCampuses() {
        val xituchengOnly = cacheFor("2026-12-20", "2026-12-20T09:00:00+08:00", campus("01", "西土城", "2026-12-20", "教3-201"))

        assertTrue(ClassroomCacheMergeLogic.hasCachedCoverage(xituchengOnly, "2026-12-20", "01"))
        assertFalse(ClassroomCacheMergeLogic.hasCachedCoverage(xituchengOnly, "2026-12-20", "04"))
        assertFalse(ClassroomCacheMergeLogic.hasCachedCoverage(xituchengOnly, "2026-12-20", null))
        assertFalse(ClassroomCacheMergeLogic.hasCachedCoverage(xituchengOnly, "2026-12-21", "01"))
    }

    @Test
    fun lateSnapshotCannotRollBackAnotherCampusOrTheNextDay() {
        val day = "2026-12-20"
        val latest = cacheFor(day, "2026-12-20T11:00:00+08:00",
            campus("01", "西土城", day, "latest").copy(fetchedAt = "2026-12-20T11:00:00+08:00"))
        val delayed = cacheFor(day, "2026-12-20T10:00:00+08:00",
            campus("01", "西土城", day, "old").copy(fetchedAt = "2026-12-20T02:00:00Z"),
            campus("04", "沙河", day, "other"))
        for (merged in listOf(
            ClassroomCacheMergeLogic.merge(latest, delayed),
            ClassroomCacheMergeLogic.merge(delayed, latest),
        )) {
            assertEquals(listOf("latest", "other"), merged.campuses.map { it.rooms.single().name })
            assertEquals(latest.fetchedAt, merged.fetchedAt)
        }
        val next = cacheFor("2026-12-21", "2026-12-21T01:00:00+08:00",
            campus("04", "沙河", "2026-12-21", "next"))
        assertEquals(next, ClassroomCacheMergeLogic.merge(next, delayed))
    }

    @Test
    fun missingCoverageIsDifferentFromAnObservedEmptyCampus() {
        val day = "2026-12-20"
        val cache = cacheFor(day, "2026-12-20T11:00:00+08:00",
            campus("01", "西土城", day, "empty").copy(rooms = emptyList()),
            campus("04", "沙河", "2026-12-19", "old"))
        assertTrue(ClassroomCacheMergeLogic.hasCachedCoverage(cache, day, "01"))
        assertFalse(ClassroomCacheMergeLogic.hasCachedCoverage(cache, day, "04"))
        assertFalse(ClassroomCacheMergeLogic.hasCachedCoverage(cache, day, null))
        assertFalse(ClassroomCacheMergeLogic.hasCachedCoverage(cache, day, "99"))
    }

    @Test
    fun foregroundAndMorningJobJoinTheSameCampusAndCancelIndependently() {
        val flights = ClassroomFlights()
        val day = "2026-12-20"
        val sample = cacheFor(day, "2026-12-20T09:00:00+08:00", campus("01", "西土城", day, "sample"))
        val delivered = mutableListOf<Result<CampusRefreshResult>>()
        val front = flights.forCampus("01").join(1, delivered::add)
        val job = AppMetadata.campuses.map { flights.forCampus(it.id).join(1, delivered::add) }
        assertTrue(front.shouldStart)
        assertFalse(job.first().shouldStart)
        assertTrue(job.last().shouldStart)
        flights.forCampus("01").complete(front.token, Result.success(CampusRefreshResult(sample, fromDisk = false)))
        assertEquals(listOf(sample, sample), delivered.map { it.getOrThrow().snapshot })
        val after = flights.forCampus("04").join(2, delivered::add)
        assertTrue(after.shouldStart)
        assertTrue(delivered.last().exceptionOrNull() is LocalDataInvalidatedException)
        flights.forCampus("04").complete(job.last().token, Result.success(CampusRefreshResult(sample, fromDisk = false)))
        assertEquals(3, delivered.size)
        flights.invalidate()
        assertEquals(4, delivered.size)
        assertTrue(delivered.last().exceptionOrNull() is LocalDataInvalidatedException)
    }

    @Test
    fun aManualSubscriberRequiresFreshWorkWhenAJoinedLookupOnlyReadDisk() {
        val day = "2026-12-20"
        val cache = cacheFor(day, "2026-12-20T09:00:00+08:00", campus("01", "西土城", day, "room"))
        val restored = CampusRefreshResult(cache, fromDisk = true)
        assertFalse(restored.needsFetch(day, force = false))
        assertTrue(restored.needsFetch(day, force = true))
        val network = CampusRefreshResult(cache, fromDisk = false)
        assertFalse(network.needsFetch(day, force = true))
        assertTrue(network.needsFetch("2026-12-21", force = false))
    }

    private fun campus(id: String, name: String, date: String, roomName: String) = CampusClassrooms(
        campusID = id,
        campusName = name,
        targetDate = date,
        fetchedAt = "${date}T09:00:00+08:00",
        realtime = true,
        provider = "sjd",
        rooms = listOf(
            Classroom(
                id = roomName,
                building = "教3",
                room = roomName,
                name = roomName,
                size = 60,
                type = "",
                availableSlots = listOf(0),
                source = "sjd",
            ),
        ),
    )

    private fun cacheFor(date: String, fetchedAt: String, vararg campuses: CampusClassrooms) = ClassroomsCache(
        cacheVersion = AppMetadata.classroomsCacheVersion,
        targetDate = date,
        fetchedAt = fetchedAt,
        realtime = true,
        provider = "sjd",
        campuses = campuses.toList(),
    )
}
