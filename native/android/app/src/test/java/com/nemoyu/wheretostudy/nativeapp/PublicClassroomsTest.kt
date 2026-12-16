package com.nemoyu.wheretostudy.nativeapp

import java.net.SocketTimeoutException
import java.util.concurrent.CancellationException
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class PublicClassroomsTest {
    private val day = "2026-12-16"
    private val checkedAt = requireNotNull(CampusPublicDay.calendar(day)).apply { add(java.util.Calendar.HOUR_OF_DAY, 12) }.time
    private val credentials = Credentials("student", "fixture-password")

    @Test fun anonymousRequestsUseOnlyThePublicClient() {
        val sample = PublicClassrooms.parse(serverResponse(), day, checkedAt)
        val unreadable = readClassroomCredentials { throw IllegalStateException("fixture storage unavailable") }
        for (saved in listOf(null, unreadable, Credentials("student", ""), Credentials("", "password"))) {
            val result = fetchClassrooms(saved, {}, { error("A guest must not access the school client") }, { sample })
            assertSame(sample, result)
        }
    }

    @Test fun savedCredentialsTrySchoolFirstAndFallBackOnlyOnFailure() {
        val school = PublicClassrooms.parse(serverResponse(), day, checkedAt)
        val public = school.copy(fetchedAt = "2026-12-16T00:00:00+08:00")
        val result = fetchClassrooms(credentials, {}, { assertSame(credentials, it); school }, { error("unexpected fallback") })
        assertSame(school, result)

        val calls = mutableListOf<String>()
        val recovered = fetchClassrooms(
            credentials,
            { calls.add("current") },
            { calls.add("school"); throw SocketTimeoutException() },
            { calls.add("public"); public },
        )
        assertSame(public, recovered)
        assertEquals(listOf("current", "school", "current", "public"), calls)
    }

    @Test fun aBackgroundJobWithoutReadableCredentialsDoesNotStartAnAnonymousRefresh() {
        val result = runCatching {
            fetchClassrooms(null, {}, { error("a background guest cannot access school") },
                { error("a background guest cannot access public classrooms") }, requiresSavedCredentials = true)
        }
        assertTrue(result.exceptionOrNull() is CancellationException)
    }

    @Test fun revocationIsNotTreatedAsAnUnreadableCredential() {
        val revoked = LocalDataInvalidatedException()
        assertSame(revoked, runCatching { readClassroomCredentials { throw revoked } }.exceptionOrNull())
        val result = runCatching {
            fetchClassrooms(null, { throw revoked },
                { error("revoked request reached school") }, { error("revoked request reached public endpoint") })
        }
        assertSame(revoked, result.exceptionOrNull())
    }

    @Test fun unusableSchoolDataFallsBackButCompleteEmptyAvailabilityDoesNot() {
        val public = PublicClassrooms.parse(serverResponse(), day, checkedAt)
        fun school(data: Any): ClassroomsCache {
            val response = JSONObject().put("code", 1).put("data", data)
            return SjdClassroomParser.parse(mapOf("01" to response, "04" to response), day, public.fetchedAt)
        }
        val invalid = listOf(
            JSONObject(),
            JSONArray(),
            JSONArray().put(JSONObject().put("NODENAME", "1")),
            JSONArray().put(JSONObject().put("NODENAME", "1").put("CLASSROOMS", "")),
            JSONArray()
                .put(JSONObject().put("NODENAME", "1").put("CLASSROOMS", "教一楼-101(80)"))
                .put(JSONObject().put("NODENAME", "2").put("CLASSROOMS", 5)),
        )
        invalid.forEach { payload ->
            assertSame(public, fetchClassrooms(credentials, {}, { school(payload) }, { public }))
        }

        val occupied = JSONArray()
        AppMetadata.slots.indices.forEach { slot ->
            occupied.put(JSONObject().put("NODENAME", slot + 1).put("CLASSROOMS", ""))
        }
        val complete = fetchClassrooms(credentials, {}, { school(occupied) }, { error("unexpected fallback") })
        assertEquals(listOf("01", "04"), complete.campuses.map(CampusClassrooms::campusID))
        assertTrue(complete.campuses.all { it.rooms.isEmpty() })
    }

    @Test fun cancelledOrSupersededSchoolRequestCannotReachFallback() {
        val cancelled = CancellationException()
        val cancellation = runCatching {
            fetchClassrooms(credentials, {}, { throw cancelled }, { error("cancelled request reached fallback") })
        }
        assertSame(cancelled, cancellation.exceptionOrNull())

        var current = true
        val invalidated = LocalDataInvalidatedException()
        val switched = runCatching {
            fetchClassrooms(
                credentials,
                { if (!current) throw invalidated },
                { current = false; throw ScheduleClientException("fixture school failure") },
                { error("superseded request reached fallback") },
            )
        }
        assertSame(invalidated, switched.exceptionOrNull())
    }

    @Test fun latestWebsiteResponseBecomesStrictLocalSnapshot() {
        var url: String? = null
        val api = CampusPublicQueries { requested ->
            url = requested
            serverResponse()
        }
        val result = api.currentClassrooms(day) { checkedAt }
        assertEquals("https://where-to-study.cn/api/classrooms", url)
        assertEquals(listOf("01", "04"), result.campuses.map(CampusClassrooms::campusID))
        assertEquals("2026-12-16T01:00:33+08:00", result.fetchedAt)
        assertTrue(result.campuses.all { campus ->
            campus.fetchedAt == result.fetchedAt && campus.rooms.single().let { it.type.isEmpty() && it.availableSlots == listOf(2) }
        })
        assertEquals(result, ClassroomsJsonCodec.decode(ClassroomsJsonCodec.encode(result)))
    }

    @Test fun rejectsIncompleteOutdatedFutureAndMalformedPublicSnapshots() {
        val invalid = listOf<(JSONObject) -> Unit>(
            { it.put("target_date", "2026-12-15") },
            { it.put("realtime", "true") },
            { it.put("fetched_at", "2026-12-15T15:59:59.000Z") },
            { it.put("fetched_at", "2026-12-16T15:00:00.000Z") },
            { it.getJSONArray("campuses").remove(1) },
            { it.getJSONArray("campuses").getJSONObject(1).put("campus_id", "01") },
            { secondCampus(it).put("target_date", "2026-12-15") },
            { secondCampus(it).put("fetched_at", "2026-12-15T17:00:33.914Z") },
            { secondCampus(it).remove("observed_slots") },
            { secondCampus(it).put("observed_slots", JSONArray()) },
            { secondCampus(it).put("observed_slots", JSONArray(listOf(2, 2))) },
            { secondCampus(it).put("observed_slots", JSONArray(listOf(2, 14))) },
            { secondCampus(it).put("observed_slots", JSONArray(listOf(0, 5))) },
            { secondCampus(it).put("rooms", JSONArray()) },
            { firstRoom(it).put("available_slots", JSONArray()) },
            { firstRoom(it).put("available_slots", JSONArray(listOf(2, 2))) },
            { firstRoom(it).put("available_slots", JSONArray(listOf(14))) },
            { firstRoom(it).put("available_slots", JSONArray(listOf("0"))) },
            { firstRoom(it).put("size", -1) },
        )
        invalid.forEach { change -> assertTrue(runCatching {
            PublicClassrooms.parse(serverResponse().also(change), day, checkedAt)
        }.isFailure) }
    }

    private fun secondCampus(root: JSONObject): JSONObject = root.getJSONArray("campuses").getJSONObject(1)

    private fun firstRoom(root: JSONObject): JSONObject =
        root.getJSONArray("campuses").getJSONObject(0).getJSONArray("rooms").getJSONObject(0)

    private fun serverResponse() = JSONObject(
        checkNotNull(javaClass.getResource("/classrooms.json")).readText(),
    ).apply {
        val time = "2026-12-15T17:00:33.913Z"
        put("target_date", day)
        put("fetched_at", time)
        getJSONArray("campuses").mapEntries { rows, index ->
            rows.getJSONObject(index).apply {
                put("target_date", day)
                put("fetched_at", time)
                put("observed_slots", JSONArray(listOf(0, 2, 5)))
                val fixture = getJSONArray("rooms").getJSONObject(0)
                fixture.remove("type")
                fixture.put("available_slots", JSONArray(listOf(2)))
                put("rooms", JSONArray().put(fixture))
            }
        }
    }
}
