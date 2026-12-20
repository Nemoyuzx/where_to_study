package com.nemoyu.wheretostudy.nativeapp

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ClassroomResultsPresentationTest {
    @Test
    fun keepsAllLargeResultsWithoutChangingTheirOrder() {
        val rooms = (1..100).map { index -> classroom(index) }

        val presentation = ClassroomResultsPresentation.from(rooms)

        assertEquals(rooms, presentation.rooms)
        assertEquals(null, presentation.message)
    }

    @Test
    fun keepsSmallResultsAndEmptyMessagesUnchanged() {
        val rooms = listOf(classroom(1), classroom(2))
        val populated = ClassroomResultsPresentation.from(rooms)
        val empty = ClassroomResultsPresentation.empty("未选择教学楼")

        assertEquals(rooms, populated.rooms)
        assertEquals("未选择教学楼", empty.message)
        assertTrue(empty.rooms.isEmpty())
    }

    @Test
    fun distinguishesObservedAndEstimatedResultsWithOnlyASourceLabel() {
        assertEquals("真实数据", ClassroomResultsPresentation.sourceLabel(forecast = false))
        assertEquals("推测", ClassroomResultsPresentation.sourceLabel(forecast = true))
    }

    @Test
    fun filteringRequiresEverySelectedPeriodAndSortsOnlyTheMatchingRooms() {
        val selection = setOf(1, 2)
        val rooms = listOf(
            classroom(3), classroom(1), classroom(2).copy(availableSlots = listOf(1)),
            classroom(4).copy(building = "教1"),
        )
        val buildings = setOf("主楼")
        val matches = ClassroomResultsPresentation.matching(rooms, buildings, selection)
        assertEquals(listOf("1", "3"), matches.map { it.id })
        assertTrue(ClassroomResultsPresentation.matching(rooms, buildings, emptySet()).isEmpty())
        assertTrue(ClassroomResultsPresentation.matching(rooms, emptySet(), selection).isEmpty())
    }

    private fun classroom(index: Int) = Classroom(
        id = index.toString(),
        name = "主楼-${index.toString().padStart(3, '0')}",
        building = "主楼",
        room = index.toString().padStart(3, '0'),
        size = 30,
        type = "普通教室",
        availableSlots = listOf(1, 2),
        source = "test",
    )
}
