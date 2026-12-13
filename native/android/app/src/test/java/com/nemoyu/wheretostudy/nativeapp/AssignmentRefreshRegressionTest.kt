package com.nemoyu.wheretostudy.nativeapp

import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

class AssignmentRefreshRegressionTest {
    private fun record(id: String, deadline: String = "2026-10-06 02:00:00") =
        JSONObject().put("id", id).put("assignmentTitle", "Assignment $id")
            .put("assignmentEndTime", deadline).put("assignmentStatus", 99)

    private fun records(vararg records: JSONObject) =
        JSONObject().put("data", JSONObject().put("records", JSONArray(records.toList())))

    private fun client(
        courseRows: (UCloudAssignmentClient.AuthenticatedSession) -> JSONObject,
        homeRows: () -> JSONObject = { records() },
        publication: (String, List<AssignmentDeadlineItem>, Boolean) -> Unit = { _, _, _ -> },
        clear: () -> Unit = {},
    ): UCloudAssignmentClient {
        val credentials = Credentials("fixture", "fixture", cacheScope = "fixture-scope")
        var logins = 0
        return UCloudAssignmentClient({ credentials }, elapsedRealtime = { 0L }, sleep = {},
            authenticateOverride = { UCloudAssignmentClient.AuthenticatedSession("fixture-${++logins}", "fixture", 100_000) },
            apiRequestOverride = { path, session ->
                when {
                    path.endsWith("/current") -> records(
                        JSONObject().put("id", "a").put("siteName", "A"),
                        JSONObject().put("id", "b").put("siteName", "B"),
                    )
                    path.endsWith("/list") -> courseRows(session)
                    else -> homeRows()
                }
            },
            assignmentPublication = publication, assignmentsCleared = clear,
        )
    }

    @Test fun partialRefreshKeepsPriorDeadlinesAndDoesNotPublishSeenHistoryUntilComplete() {
        var call = 0
        var failing = false
        var firstCourseDeadline = "2026-10-06 02:00:00"
        val publications = mutableListOf<List<String>>()
        val client = client(courseRows = {
            if (call++ % 2 == 0) records(record("original-a", firstCourseDeadline))
            else if (failing) throw DailyInfoClientException("Fixture failure", httpStatus = 403)
            else records(record("original-b"))
        }, publication = { _, items, _ -> publications += items.map(AssignmentDeadlineItem::id) })
        assertEquals(listOf("original-a", "original-b"), client.fetchAll(force = true).map { it.id })
        failing = true
        firstCourseDeadline = "2026-10-06 03:00:00"
        val partial = client.fetchAll(force = true).associateBy(AssignmentDeadlineItem::id)
        assertEquals("2026-10-06 03:00:00", partial["original-a"]?.deadline)
        assertEquals("2026-10-06 02:00:00", partial["original-b"]?.deadline)
        assertNull(partial["original-b"]?.status)
        assertEquals(listOf("B"), client.partialCourseNames())
        assertEquals(1, publications.size)
        assertEquals(partial, client.cached()?.associateBy(AssignmentDeadlineItem::id))
        failing = false
        assertEquals(2, client.fetchAll(force = true).size)
        assertEquals(2, publications.size)
        assertNull(client.partialCourseNames())
    }

    @Test fun firstPartialRefreshNeverStartsBaselineAndClosingCanPreserveSeenHistory() {
        var call = 0
        var failB = true
        var publications = 0
        var clears = 0
        val client = client(courseRows = {
            if (call++ % 2 == 0) records(record("a"))
            else if (failB) throw DailyInfoClientException("Fixture failure", httpStatus = 403)
            else records(record("b"))
        }, publication = { _, _, _ -> publications++ }, clear = { clears++ })
        assertEquals(listOf("a"), client.fetchAll(force = true).map { it.id })
        assertEquals(0, publications)
        failB = false
        assertEquals(2, client.fetchAll(force = true).size)
        assertEquals(1, publications)
        client.reset()
        assertEquals(0, clears)
        client.reset(clearHistory = true)
        assertEquals(1, clears)
    }

    @Test fun oneCourseWithExpiredSessionRestartsTheWholeFetchBeforePublication() {
        val visited = mutableListOf<String>()
        val publications = mutableListOf<List<String>>()
        val client = client(courseRows = { session ->
            visited += session.accessToken
            when (visited.size) {
                1 -> records(record("old-session-a"))
                2 -> throw DailyInfoClientException("Fixture expired session", httpStatus = 401)
                3 -> records(record("fresh-a"))
                else -> records(record("fresh-b"))
            }
        }, publication = { _, items, _ -> publications += items.map(AssignmentDeadlineItem::id) })
        assertEquals(listOf("fresh-a", "fresh-b"), client.fetchAll(force = true).map { it.id })
        assertEquals(listOf("fixture-1", "fixture-1", "fixture-2", "fixture-2"), visited)
        assertEquals(listOf(listOf("fresh-a", "fresh-b")), publications)
        assertNull(client.partialCourseNames())
    }

    @Test fun repeatedIDsAreKeptPerCourseAndUnscopedHomeRowsMergeOnlyWithOneMatch() {
        var count = 0
        val client = client(courseRows = {
            if (count++ % 2 == 0) records(record("same"), record("unique")) else records(record("same"))
        }, homeRows = { records(record("same"), record("unique")) })
        val fetched = client.fetchAll(force = true)
        assertEquals(setOf(null, "a", "b"), fetched.filter { it.id == "same" }.map { it.courseID }.toSet())
        assertEquals("a", fetched.single { it.id == "unique" }.courseID)
        assertEquals(fetched.size, CalendarCourseworkProjection.cloud(fetched, client.cachedCourses().orEmpty())
            .map(TimelineDeadline::id).distinct().size)
    }

    @Test fun localListTimelineAndStrictValidationUseTheSameShanghaiDeadline() {
        val payload = records(
            record("valid", "2026-10-05T18:00:00Z"),
            record("equivalent", "2026-10-06T02:00:00+08:00"),
            record("local", "2026-10-06 12:00"),
            record("invalid-time", "2026-02-30 25:69"),
            record("invalid-offset", "2026-10-06T02:00:00+18:30"),
        ).toString()
        assertTrue(AssignmentDeadlineResponseParser.parse(payload, "2026-10-05").isEmpty())
        val onDate = AssignmentDeadlineResponseParser.parse(payload, "2026-10-06")
        assertEquals(listOf("equivalent", "valid", "local"), onDate.map { it.id })
        assertEquals(listOf("02:00", "02:00", "12:00"), onDate.map { it.deadline.substringAfter(' ').take(5) })
        assertEquals(listOf(120, 120, 720), CalendarCourseworkProjection.cloud(onDate, emptyList()).map { it.minute })
        assertFalse(CourseDTOCacheStore.validDeadlineDate("2026-02-30 25:69"))
    }

    @Test fun comparingSavedSettingsIgnoresLocalCacheScope() {
        val saved = Credentials("fixture", "password", "cloud", cacheScope = "scope")
        val noEdit = CredentialUpdateLogic.resolve(saved, "fixture", "")
        assertFalse(CredentialUpdateLogic.changesStoredFields(saved, noEdit))
        assertTrue(CredentialUpdateLogic.changesStoredFields(saved, noEdit.copy(password = "changed")))
        assertTrue(CredentialUpdateLogic.changesStoredFields(saved, noEdit.copy(teachingCloudPassword = "changed")))
    }
}
