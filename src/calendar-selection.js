import { deadlineMoment } from './course-domain.js'
import { courseTimeLabel, favoriteDeadlineKey } from './planner-domain.js'
import { decodeShare, encodeShare } from './schedule-share.js'

function day(value) {
  if (!/^20\d\d-\d\d-\d\d$/.test(value)) return null
  const date = new Date(value + 'T00:00:00Z')
  return Number.isFinite(+date) && date.toISOString().startsWith(value) ? date : null
}

// An occurrence is one date, even for a class spanning the whole semester.
// Keys are local to this selection. Only the projected fields below may leave it.
export function calendarItem(entry, date, termStart, slots) {
  const {course, assignmentItem, deadlineItem, activity} = entry
  if (activity) {
    if (!day(date) || activity.date !== date || !activity.title?.trim()) return null
    return {key: JSON.stringify(['activity', activity.id, date]), date, type:'个人活动',
      title:activity.title, time:activity.start ? activity.start + '-' + activity.end : '', allDay:!activity.start}
  }
  if (!course && !assignmentItem && deadlineItem?.source_type !== 'custom') return null
  const on = day(date)
  if (!on) return null
  if (course) {
    if (course.sharedOwner || course.sharedId || !course.name?.trim()) return null
    const time = courseTimeLabel(course, slots, '')
    if (course.event_kind === 'exam') {
      if (course.event_date !== date) return null
      return {key: JSON.stringify(['exam', date, course.id, course.name, time]), date,
        type: '考试', title: course.name, time}
    }
    const start = day(termStart)
    if (start?.getUTCDay() !== 1) return null
    const week = Math.floor((on - start) / 604800000) + 1
    const {name, teacher, room, weekday, start_slot, end_slot} = course
    if ((course.event_kind && course.event_kind !== 'course') || course.event_date ||
        (on.getUTCDay() || 7) !== weekday || week < 1 || week > 53 ||
        !course.week_numbers?.includes(week) || !Number.isInteger(start_slot) || !Number.isInteger(end_slot) ||
        start_slot < 0 || start_slot > end_slot || end_slot > 13) return null
    const row = {name, teacher, room, weekday, start_slot, end_slot, week_numbers: [week]}
    return {key: JSON.stringify(['course', date, course.id, row]), date, type:'课程', title:name, time, row}
  }
  if (assignmentItem) {
    const {source = 'ucloud', deadline, course_id, kind = 'assignment', id, title} = assignmentItem
    if (!['ucloud', 'qmplus'].includes(source) || !['assignment', 'quiz'].includes(kind)) return null
    const point = deadlineMoment(deadline, source)
    if (point?.date !== date || !title?.trim()) return null
    return {key:JSON.stringify([source, course_id, kind, id, point.timestamp, title]),
      date, type:'课程作业', title, time: point.clock}
  }
  if (deadlineItem?.source_type === 'custom') {
    const {primary_deadline: value, name} = deadlineItem
    if (typeof value !== 'string' || value.split('T')[0] !== date || !name?.trim()) return null
    // Feeds are indexed by the source day. Display exported instants in
    // Beijing time, moving both halves together when the offset crosses midnight.
    const local = deadlineMoment(value)
    return {key: JSON.stringify(['custom', favoriteDeadlineKey(deadlineItem), name]),
      date:local?.date ?? date, type:'自定义日程', title:name, time:local?.clock.slice(0, 5) || ''}
  }
  return null
}

export function calendarOptions(entries, date, termStart, slots) {
  const items = new Map()
  for (const entry of entries) {
    const item = calendarItem(entry, date, termStart, slots)
    if (item) items.set(item.key, item)
  }
  return [...items.values()].sort(chronological)
}

function chronological(a, b) {
  const clock = item => item.time.replace(/^(\d):/, '0$1:')
  return a.date.localeCompare(b.date) || clock(a).localeCompare(clock(b))
}

export function calendarShare(items, termStart, t) {
  if (!items.length) throw new Error('empty')
  const selected = [...items].sort(chronological)
  if (selected.every(item => item.row)) {
    const text = encodeShare({term_start_date:termStart, courses:selected.map(item => item.row)})
    return {text, document:decodeShare(text)}
  }
  const lines = selected.map(({date, time, type, title, allDay}) => {
    const safe = title.replace(/[\p{Cf}]/gu, '')
      .replace(/[\p{Cc}\p{Zl}\p{Zp}]/gu, ' ')
      .replace(/(?:[a-z][a-z0-9+.-]{0,30}:\/\/|www\.|mailto:|tel:)\S+/gi, '').trim()
    return [date, allDay ? t('全天') : time || t('无时间'), t(type), safe].filter(Boolean).join(' · ')
  })
  return {text:lines.join('\n')}
}
