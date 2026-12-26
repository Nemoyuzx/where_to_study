import { parseTimeMinutes } from './planner-domain.js'
import { timelineForDeadlineMoments } from './course-domain.js'
import { courseLaneStyles } from './schedule-share.js'

export const ACTIVITY_STORAGE_KEY = 'where-to-study.personal-activities.v1'
export const ACTIVITY_LIMITS = { title: 80, location: 120, notes: 500 }
const clock = /^(?:[01]\d|2[0-3]):[0-5]\d$/
const unsafe = /[\p{Cc}\u2028\u2029\u202a-\u202e\u2066-\u2069\ud800-\udfff]/u

export function validateActivity(draft) {
  const { title, location, notes, date, start, end } = draft
  if (!title.trim()) return '请输入活动名称'
  if (!/^20\d\d-\d\d-\d\d$/.test(date) || !Number.isFinite(Date.parse(date)) ||
      new Date(date).toISOString().slice(0, 10) !== date) return '请选择有效日期'
  if (start !== '' || end !== '') {
    if (!clock.test(start) || !clock.test(end)) return '请检查活动时间'
    if (start >= end) return '结束时间须晚于开始时间'
  }
  if (Object.entries(ACTIVITY_LIMITS).some(([key, limit]) => Array.from(draft[key].trim()).length > limit)) {
    return '活动内容过长'
  }
  if (unsafe.test(title) || unsafe.test(location) || unsafe.test(notes.replace(/[\r\n\t]/g, ''))) return '活动保存失败'
  return null
}

function record(id, fields) {
  if (typeof id !== 'string' || !/^[a-zA-Z0-9-]{1,64}$/.test(id) ||
      !['title','date','location','notes','start','end'].every(key => typeof fields[key] === 'string') ||
      validateActivity(fields)) throw new Error('Invalid personal event')
  const { title, location, notes, date, start, end } = fields
  return { id, date, title: title.trim(), start, end, location: location.trim(), notes: notes.trim() }
}

export function readActivities() {
  try {
    const raw = window.localStorage.getItem(ACTIVITY_STORAGE_KEY)
    if (raw === null) return { records: [] }
    const saved = JSON.parse(raw)
    const ids = new Set()
    const records = saved.map(value => {
      const row = record(value.id, value)
      if (ids.has(row.id)) throw new Error('Duplicate personal event')
      ids.add(row.id)
      return row
    })
    return { records }
  } catch {
    // Never replace unreadable records with a blank calendar on the next save.
    return { records: [], error: true }
  }
}

function withActivityLock(commit) {
  const locks = window.navigator?.locks
  return locks ? locks.request(ACTIVITY_STORAGE_KEY, commit) : commit()
}

export async function changeActivity(original, draft) {
  return withActivityLock(() => {
    const { records, error } = readActivities()
    if (error) throw new Error('Unavailable personal events')
    let saved = null
    if (original) {
      const index = records.findIndex(item => item.id === original.id)
      if (index < 0 || JSON.stringify(records[index]) !== JSON.stringify(original)) throw new Error('Changed personal event')
      if (draft) {
        saved = record(original.id, draft)
        records[index] = saved
      } else records.splice(index, 1)
    } else {
      const id = Array.from(crypto.getRandomValues(new Uint32Array(4)), n => n.toString(16).padStart(8, '0')).join('')
      saved = record(id, draft)
      records.push(saved)
    }
    if (records.length) window.localStorage.setItem(ACTIVITY_STORAGE_KEY, JSON.stringify(records))
    else window.localStorage.removeItem(ACTIVITY_STORAGE_KEY)
    return { records, saved }
  })
}

export async function clearActivities() {
  await withActivityLock(() => window.localStorage.removeItem(ACTIVITY_STORAGE_KEY))
}

export function indexActivities(records) {
  const byDate = new Map()
  for (const activity of records) {
    if (!byDate.has(activity.date)) byDate.set(activity.date, [])
    byDate.get(activity.date).push(activity)
  }
  for (const items of byDate.values()) {
    items.sort((a, b) => a.start.localeCompare(b.start) || a.end.localeCompare(b.end) || a.title.localeCompare(b.title))
  }
  return byDate
}

export function activityEntry(activity, t) {
  const { id, title, location, start, end } = activity
  return { activity, key: 'activity-' + id, type: 'personal-activity', label: title, subtitle: location,
    time: start ? start + '-' + end : t('全天') }
}

export function activityBounds({ start, end }) {
  return { timed: true, startMinutes: parseTimeMinutes(start), endMinutes: parseTimeMinutes(end) }
}

// Fit short cards to the screen without changing either the saved clock times
// or the strings used by the selection and export code.
export const MIN_ACTIVITY_HEIGHT = 18

export function calendarTimeLayout(dayStates, activitiesByDate, slots, courseHours, deadlines, narrow = false) {
  const hours = timelineForDeadlineMoments(courseHours, deadlines)
  const lanes = new Map()
  for (const [date, state] of dayStates) {
    const activities = (activitiesByDate.get(date) || []).filter(item => item.start)
    const bounds = activities.map(activityBounds)
    for (const { startMinutes, endMinutes } of bounds) {
      hours.start = Math.min(hours.start, Math.floor(startMinutes / 60))
      hours.end = Math.max(hours.end, Math.ceil(endMinutes / 60))
    }
    lanes.set(date, { activities, bounds, courses: state.dayCourses })
  }
  const baseMinutes = (courseHours.end - courseHours.start) * 60
  hours.scale = (hours.end - hours.start) * 60 / baseMinutes
  // The shortest grid is 896px. Wider vertical spacing at narrower screen
  // widths can never create an overlap that wasn't covered by this projection.
  const minimum = MIN_ACTIVITY_HEIGHT * baseMinutes / 896
  for (const lane of lanes.values()) {
    const footprints = lane.bounds.map(({ startMinutes, endMinutes }) => {
      const start = Math.min(startMinutes, hours.end * 60 - minimum)
      return { timed: true, startMinutes: start, endMinutes: Math.max(endMinutes, start + minimum) }
    })
    // Under 1100px the calendar applies a 64px minimum to course cards.
    const courseMinimum = (narrow ? 64 : 16) * baseMinutes / 896
    lane.styles = courseLaneStyles(lane.courses, slots, footprints, courseMinimum)
  }
  return { hours, lanes }
}
