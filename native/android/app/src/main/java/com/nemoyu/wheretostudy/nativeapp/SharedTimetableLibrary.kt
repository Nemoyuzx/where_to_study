package com.nemoyu.wheretostudy.nativeapp

import android.content.Context
import android.util.AtomicFile
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.Calendar
import java.util.UUID
import org.json.JSONArray
import org.json.JSONObject

internal data class StoredSharedTimetable(val id: String, val name: String, val timetable: SharedTimetable, val visible: Boolean)

internal class DuplicateSharedTimetable : IllegalArgumentException()
internal class SharedTimetableLibraryFull : IllegalArgumentException()

/** Separate local records. Never written to the academic schedule store or a platform calendar. */
internal class SharedTimetableLibrary(context: Context) {
    private val path = File(context.applicationContext.noBackupFilesDir, "shared-timetables-v1.json")
    private val file = AtomicFile(path)

    fun snapshot(): List<StoredSharedTimetable> = synchronized(fileLock) {
        loadedByPath.getOrPut(path.absolutePath, ::read)
    }

    fun add(name: String, timetable: SharedTimetable) = synchronized(fileLock) {
        require(name.length <= 48 && SharedTimetableCodec.isValidText(name, required = true))
        val current = snapshot()
        val canonical = SharedTimetableCodec.decode(SharedTimetableCodec.encode(timetable))
        if (current.any { it.timetable == canonical }) throw DuplicateSharedTimetable()
        if (current.size >= maximumRecords) throw SharedTimetableLibraryFull()
        save(current + StoredSharedTimetable(UUID.randomUUID().toString(), name, canonical, visible = false))
    }

    fun setVisible(id: String, visible: Boolean) = synchronized(fileLock) {
        save(snapshot().map { if (it.id == id) it.copy(visible = visible) else it })
    }

    fun remove(id: String) = synchronized(fileLock) { save(snapshot().filterNot { it.id == id }) }

    fun clear() = synchronized(fileLock) {
        file.delete()
        check(!path.exists() && !File(path.path + ".bak").exists() && !File(path.path + ".new").exists())
        loadedByPath[path.absolutePath] = emptyList()
    }

    private fun read(): List<StoredSharedTimetable> = runCatching {
        file.openRead().use { input ->
            val bytes = ByteArrayOutputStream()
            val buffer = ByteArray(8_192)
            while (true) {
                val size = input.read(buffer)
                if (size < 0) break
                require(bytes.size() + size <= maximumStoreBytes)
                bytes.write(buffer, 0, size)
            }
            val rows = JSONArray(bytes.toString(Charsets.UTF_8.name()))
            require(rows.length() <= maximumRecords)
            List(rows.length()) { index ->
                val row = rows.getJSONObject(index)
                val id = UUID.fromString(row.getString("id")).toString()
                val name = row.getString("name")
                require(name.length <= 48 && SharedTimetableCodec.isValidText(name, required = true))
                StoredSharedTimetable(id, name, SharedTimetableCodec.decode(row.getString("payload")), row.getBoolean("visible"))
            }.distinctBy(StoredSharedTimetable::id)
        }
    }.getOrDefault(emptyList())

    private fun save(records: List<StoredSharedTimetable>) {
        val payload = JSONArray(records.map { record ->
            JSONObject().put("id", record.id).put("name", record.name).put("visible", record.visible)
                .put("payload", SharedTimetableCodec.encode(record.timetable))
        }).toString().toByteArray(Charsets.UTF_8)
        require(payload.size <= maximumStoreBytes)
        val output = file.startWrite()
        try {
            output.write(payload)
            file.finishWrite(output)
        } catch (error: Exception) {
            file.failWrite(output)
            throw error
        }
        loadedByPath[path.absolutePath] = records
    }

    private companion object {
        const val maximumRecords = 16
        const val maximumStoreBytes = 5 * 1024 * 1024
        val fileLock = Any()
        val loadedByPath = mutableMapOf<String, List<StoredSharedTimetable>>()
    }
}

internal class SharedTimetableProjection(records: List<StoredSharedTimetable>) {
    private data class Schedule(val owner: StoredSharedTimetable, val start: Calendar,
        val courses: Map<Int, List<IndexedValue<SharedTimetableCourse>>>)

    private val schedules = records.filter(StoredSharedTimetable::visible).map { record ->
        Schedule(record, requireNotNull(CampusPublicDay.calendar(record.timetable.start)),
            record.timetable.courses.withIndex().groupBy { it.value.weekday })
    }
    private val byDate = linkedMapOf<String, List<Course>>()

    fun courseCountOn(day: Calendar): Int {
        if (schedules.isEmpty()) return 0
        val date = CampusPublicDay.date(day.timeInMillis)
        byDate[date]?.let { return it.size }
        val target = requireNotNull(CampusPublicDay.calendar(date))
        val weekday = (target.get(Calendar.DAY_OF_WEEK) + 5) % 7 + 1
        return schedules.sumOf { schedule ->
            val week = ScheduleLogic.weekNumber(schedule.start, target)
            schedule.courses[weekday].orEmpty().count { (_, value) -> week in value.weeks }
        }
    }

    fun coursesOn(day: Calendar): List<Course> {
        if (schedules.isEmpty()) return emptyList()
        val date = CampusPublicDay.date(day.timeInMillis)
        if (date !in byDate && byDate.size >= 400) byDate.clear()
        return byDate.getOrPut(date) {
            val target = requireNotNull(CampusPublicDay.calendar(date))
            val weekday = (target.get(Calendar.DAY_OF_WEEK) + 5) % 7 + 1
            schedules.flatMap { schedule ->
                val week = ScheduleLogic.weekNumber(schedule.start, target)
                schedule.courses[weekday].orEmpty().mapNotNull { (index, value) ->
                    if (week !in value.weeks) return@mapNotNull null
                    val first = AppMetadata.slots[value.firstSlot]
                    val last = AppMetadata.slots[value.lastSlot]
                    Course("shared:${schedule.owner.id}:$index", "[${schedule.owner.name}] ${value.name}",
                        value.teacher, value.room, value.weeks.joinToString("、"), value.weeks, emptyList(),
                        value.weekday, value.firstSlot, value.lastSlot,
                        if (first == last) first.label else "${first.label}–${last.label}",
                        "${first.start}–${last.end}", eventKind = sharedTimetableCourseKind, eventDate = date,
                        startTime = first.start, endTime = last.end)
                }
            }
        }
    }
}

internal const val sharedTimetableCourseKind = "shared-timetable"
