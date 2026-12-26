package com.nemoyu.wheretostudy.nativeapp

import android.content.Context
import android.util.AtomicFile
import java.io.File
import java.io.FileNotFoundException

internal class PersonalActivityStore(context: Context) {
    private val path = File(context.applicationContext.noBackupFilesDir, "personal-activities-v1.json")
    private val file = AtomicFile(path)

    fun snapshot(): List<PersonalActivity> = synchronized(lock) {
        loadedByPath.getOrPut(path.absolutePath, ::read)
    }

    fun save(item: PersonalActivity, editing: Boolean) = synchronized(lock) {
        val records = snapshot()
        check(records.any { it.id == item.id } == editing)
        write(records.filterNot { it.id == item.id } + item)
    }

    fun remove(id: String) = synchronized(lock) {
        val records = snapshot()
        if (records.any { it.id == id }) write(records.filterNot { it.id == id })
    }

    fun clear() = synchronized(lock) {
        file.delete()
        check(!hasFiles())
        loadedByPath[path.absolutePath] = emptyList()
    }

    private fun hasFiles(): Boolean = path.exists() ||
        File(path.path + ".bak").exists() || File(path.path + ".new").exists()

    private fun read(): List<PersonalActivity> = try {
        file.openRead().bufferedReader(Charsets.UTF_8).use { PersonalActivityCodec.decode(it.readText()) }
    } catch (error: FileNotFoundException) {
        if (hasFiles()) throw error
        emptyList()
    }

    private fun write(items: List<PersonalActivity>) {
        val records = items.sortedWith(PersonalActivityLogic.order)
        val payload = PersonalActivityCodec.encode(records).toByteArray(Charsets.UTF_8)
        val output = file.startWrite()
        try {
            output.write(payload)
            file.finishWrite(output)
        } catch (error: Exception) {
            file.failWrite(output)
            throw error
        }
        // AtomicFile can log a failed rename instead of throwing.
        check(file.openRead().use { it.readBytes().contentEquals(payload) })
        loadedByPath[path.absolutePath] = records
    }

    private companion object {
        val lock = Any()
        val loadedByPath = mutableMapOf<String, List<PersonalActivity>>()
    }
}
