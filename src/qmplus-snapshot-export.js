import { isQmplusAssessmentActivity, isQmplusCourse } from './course-domain.js'

const origin = 'https://qmplus.qmul.ac.uk'
const warningCodes = new Set([
  'QM_COURSE_PARTIAL', 'QM_COURSE_LIMIT', 'QM_MODULE_PARTIAL', 'QM_ACTIVITY_LIMIT',
  'QM_DETAIL_PARTIAL', 'QM_SYNC_TIMEOUT_PARTIAL', 'QM_SNAPSHOT_LIMIT',
])

function requireValid(condition) {
  if (!condition) throw new Error('Invalid QMplus business snapshot')
}

function validId(value) {
  return typeof value === 'string' && value === value.trim() && /^[1-9]\d{0,15}$/.test(value)
}

function checkedText(value, limit) {
  requireValid(typeof value === 'string' && value.length <= limit &&
    !/[\p{Cc}\p{Cs}\u2028-\u202e\u2066-\u2069]/u.test(value))
  return value
}

function checkedTime(value) {
  requireValid(typeof value === 'string' && value.endsWith('Z') &&
    /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,9})?Z$/.test(value))
  const stamp = Date.parse(value.slice(0, 19) + 'Z')
  requireValid(Number.isFinite(stamp) && new Date(stamp).toISOString().slice(0, 19) === value.slice(0, 19))
  return value
}

function optionalTime(value) {
  return value == null ? null : checkedTime(value)
}

export function encodeQmplusSnapshot(snapshot) {
  // Match where-to-study-core/src/qm_snapshot.rs. Build each object from
  // business fields so UI metadata, session state and personal statuses never enter the file.
  requireValid(snapshot?.schema_version === 1 && snapshot.source === 'qmplus' && snapshot.ok === true &&
    snapshot.error_code == null && typeof snapshot.partial === 'boolean' &&
    Array.isArray(snapshot.courses) && snapshot.courses.length <= 100 &&
    Array.isArray(snapshot.activities) && snapshot.activities.length <= 500 &&
    Array.isArray(snapshot.warnings) && snapshot.warnings.length <= 40)
  const fetchedAt = checkedTime(snapshot.fetched_at)
  const courseIds = new Set()
  const courses = snapshot.courses.filter(isQmplusCourse).map(course => {
    const id = course.id
    const name = checkedText(course.name, 512)
    const term = course.current_term_status
    requireValid(validId(id) && !courseIds.has(id) && name.trim() && ['current', 'unknown', 'other'].includes(term))
    courseIds.add(id)
    return {
      id, name, short_name: course.short_name == null ? null : checkedText(course.short_name, 512),
      url: origin + '/course/view.php?id=' + id,
      start_at: optionalTime(course.start_at), end_at: optionalTime(course.end_at), current_term_status: term,
    }
  })
  const activityIds = new Set()
  const activities = snapshot.activities.filter(activity => courseIds.has(activity?.course_id) &&
    isQmplusAssessmentActivity(activity)).map(activity => {
    const {id, course_id, kind, detail_status} = activity
    const title = checkedText(activity.title, 512)
    const seconds = activity.time_limit_seconds ?? null
    requireValid(validId(id) && !activityIds.has(id) && title.trim() &&
      ['assignment', 'quiz'].includes(kind) && ['available', 'restricted', 'unavailable'].includes(detail_status) &&
      (seconds === null || Number.isInteger(seconds) && seconds >= 0 && seconds <= 0xFFFFFFFF))
    activityIds.add(id)
    return {
      id, course_id, title, kind,
      url: origin + (kind === 'assignment' ? '/mod/assign/view.php?id=' : '/mod/quiz/view.php?id=') + id,
      due_at: optionalTime(activity.due_at), opens_at: optionalTime(activity.opens_at),
      closes_at: optionalTime(activity.closes_at), cutoff_at: optionalTime(activity.cutoff_at),
      time_limit_seconds: seconds, detail_status,
    }
  })
  const json = JSON.stringify({
    schema_version: 1, source: 'qmplus', fetched_at: fetchedAt, ok: true,
    partial: snapshot.partial || snapshot.warnings.length > 0, courses, activities,
    warnings: snapshot.warnings.filter(code => warningCodes.has(code)),
  })
  requireValid(new TextEncoder().encode(json).length <= 512 * 1024)
  return json
}
