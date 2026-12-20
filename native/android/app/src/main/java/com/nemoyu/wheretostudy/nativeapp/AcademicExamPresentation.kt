package com.nemoyu.wheretostudy.nativeapp

import android.app.Activity
import android.app.AlertDialog

internal fun showAcademicExamSchedule(activity: Activity, exams: ExamSchedule?) {
    val text = buildList {
        add(activity.uiText(AcademicScheduleLogic.statusText(exams)))
        exams?.items.orEmpty().forEach { exam ->
            val date = activity.uiText(AcademicScheduleLogic.examDateLabel(exam))
            val time = activity.uiText(AcademicScheduleLogic.examTimeLabel(exam))
            val dateAndTime = listOf(date, time).filter(String::isNotBlank).joinToString(" · ")
            add(listOf(exam.name, dateAndTime, exam.room, AcademicScheduleLogic.examTimeNote(exam))
                .filter(String::isNotBlank).joinToString("\n"))
        }
    }.joinToString("\n\n")
    AlertDialog.Builder(activity).setTitle(activity.uiText("考试安排"))
        .setMessage(text).setPositiveButton(activity.uiText("完成"), null).show()
}
