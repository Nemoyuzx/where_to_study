package com.nemoyu.wheretostudy.nativeapp

import java.time.Instant
import java.util.Date
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class SjdClassroomRequestTest {
    private val credentials = Credentials("synthetic-student", java.util.UUID.randomUUID().toString())
    private val today = "2026-12-20"
    private val now = Date.from(Instant.parse("2026-12-20T13:00:00Z"))

    @Test
    fun selectedCampusMakesExactlyOneRequest() {
        val fixture = TransportFixture()

        val result = fixture.client.fetchAt(credentials, today, now, campusIDs = listOf("04"))

        assertEquals(1, fixture.logins)
        assertEquals(listOf("04"), fixture.requestedCampuses)
        assertEquals(listOf("04"), result.campuses.map(CampusClassrooms::campusID))
        assertEquals("综合教学楼N-101", result.campuses.single().rooms.single().name)
        assertEquals("2026-12-20T21:00:00+08:00", result.fetchedAt)
    }

    @Test
    fun defaultFetchesBothCampusesWithOneLogin() {
        val fixture = TransportFixture()

        val result = fixture.client.fetchAt(credentials, today, now)

        assertEquals(1, fixture.logins)
        assertEquals(listOf("01", "04"), fixture.requestedCampuses)
        assertEquals(listOf("01", "04"), result.campuses.map(CampusClassrooms::campusID))
        assertEquals(listOf("教3-201", "综合教学楼N-101"), result.campuses.map { it.rooms.single().name })
    }

    @Test
    fun duplicateCampusIDsAreRequestedOnceInCanonicalOrder() {
        val fixture = TransportFixture()

        val result = fixture.client.fetchAt(credentials, today, now, campusIDs = listOf("04", "01", "04", "01"))

        assertEquals(1, fixture.logins)
        assertEquals(listOf("01", "04"), fixture.requestedCampuses)
        assertEquals(listOf("01", "04"), result.campuses.map(CampusClassrooms::campusID))
    }

    @Test
    fun invalidCampusSelectionsAreRejectedBeforeLogin() {
        val selections = listOf(emptyList<String>(), listOf("unknown"), listOf("04", "unknown"))
        for (selection in selections) {
            val fixture = TransportFixture()

            assertThrows(ClassroomClientException::class.java) {
                fixture.client.fetchAt(credentials, today, now, campusIDs = selection)
            }

            assertEquals(0, fixture.logins)
            assertTrue(fixture.requestedCampuses.isEmpty())
        }
    }

    @Test
    fun nonTodayDateIsRejectedBeforeLogin() {
        val fixture = TransportFixture()

        assertThrows(ClassroomClientException::class.java) {
            fixture.client.fetchAt(credentials, "2026-12-19", now, campusIDs = listOf("04"))
        }

        assertEquals(0, fixture.logins)
        assertTrue(fixture.requestedCampuses.isEmpty())
    }

    @Test
    fun providerFailureReportsTheSelectedCampusWithoutRequestingAnotherCampus() {
        val fixture = TransportFixture { JSONObject("""{"code":"0","Msg":"synthetic failure"}""") }

        val failure = assertThrows(ClassroomClientException::class.java) {
            fixture.client.fetchAt(credentials, today, now, campusIDs = listOf("04"))
        }

        assertTrue(failure.message.orEmpty().contains("沙河"))
        assertTrue(failure.message.orEmpty().contains("synthetic failure"))
        assertEquals(1, fixture.logins)
        assertEquals(listOf("04"), fixture.requestedCampuses)
    }

    @Test
    fun malformedOrIncompleteEmptyCampusPayloadsAreRejected() {
        val malformed = listOf(
            JSONObject("""{"code":"1"}"""),
            JSONObject("""{"code":"1","data":[]}"""),
            JSONObject("""{"code":"1","data":[{"NODENAME":"第1节"}]}"""),
            JSONObject("""{"code":"1","data":[{"NODENAME":"第1节","CLASSROOMS":""}]}"""),
        )
        for (response in malformed) {
            val fixture = TransportFixture { response }

            assertThrows(ClassroomClientException::class.java) {
                fixture.client.fetchAt(credentials, today, now, campusIDs = listOf("04"))
            }

            assertEquals(listOf("04"), fixture.requestedCampuses)
            assertEquals(1, fixture.logins)
        }
    }

    @Test
    fun campusWithAllPeriodsExplicitlyEmptyIsValid() {
        val response = JSONObject().put("code", "1").put("data", JSONArray().apply {
            AppMetadata.slots.forEach { slot ->
                put(JSONObject().put("NODENAME", "第${slot.index + 1}节").put("CLASSROOMS", ""))
            }
        })
        val fixture = TransportFixture { response }

        val result = fixture.client.fetchAt(credentials, today, now, campusIDs = listOf("04"))

        assertEquals(listOf("04"), fixture.requestedCampuses)
        assertEquals("04", result.campuses.single().campusID)
        assertTrue(result.campuses.single().rooms.isEmpty())
    }

    private class TransportFixture(
        payloadFor: (String) -> JSONObject = ::validCampusPayload,
    ) {
        var logins = 0
            private set
        val requestedCampuses = mutableListOf<String>()

        private val api = SjdApiClient(AuthenticatedSessionCache(), {
            logins++
            "synthetic-token"
        }) { method, path, token ->
            assertEquals("GET", method)
            assertEquals("synthetic-token", token)
            val prefix = "/bjyddx/todayClassrooms?campusId="
            assertTrue(path.startsWith(prefix))
            val campusID = path.removePrefix(prefix)
            requestedCampuses += campusID
            payloadFor(campusID)
        }

        val client = SjdClassroomClient(api)
    }
}

private fun validCampusPayload(campusID: String): JSONObject {
    val room = when (campusID) {
        "01" -> "教3-201(60)"
        "04" -> "综合教学楼N-101(60)"
        else -> error("Unexpected campus: $campusID")
    }
    return JSONObject().put("code", "1").put(
        "data",
        JSONArray().put(JSONObject().put("NODENAME", "第1节").put("CLASSROOMS", room)),
    )
}
