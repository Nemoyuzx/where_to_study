import assert from 'node:assert/strict'
import {readFileSync} from 'node:fs'
import test from 'node:test'
import {encodeQmplusSnapshot} from '../src/qmplus-snapshot-export.js'

const fetchedAt = '2026-12-15T16:00:00.123Z'
function sample() {
  return {
    schema_version: 1, source: 'qmplus', fetched_at: fetchedAt, ok: true, partial: false,
    warnings: ['QM_DETAIL_PARTIAL', 'QM_NONPUBLIC_TEST_DIAGNOSTIC'],
    profile_id: 'opaque-profile', new_assignment_ids: ['40'], cache_warning: true,
    credentials: {user: 'test-student', password: 'fixture-secret'},
    courses: [
      {id: '10', name: 'EBU1000 Calculus', short_name: 'EBU1000', current_term_status: 'current',
        url: 'https://qmplus.qmul.ac.uk/course/view.php?id=10&sesskey=fixture-secret', cookie: 'fixture-secret'},
      {id: '11', name: ' BBC0001 History', current_term_status: 'other', start_at: '2026-09-15T12:00:00Z'},
      {id: '12', name: 'Unrelated private course', current_term_status: 'current'},
    ],
    activities: [
      {id: '40', course_id: '10', title: 'Assignment 1', kind: 'assignment', detail_status: 'available',
        url: 'https://unsafe.invalid/fixture-secret', due_at: '2026-12-16T20:00:00Z',
        status: 'Personal grading status', raw_time_text: 'Raw source text', session: 'fixture-secret'},
      {id: '41', course_id: '11', title: 'Quiz 1', kind: 'quiz', detail_status: 'restricted', time_limit_seconds: 900},
      {id: '42', course_id: '10', title: 'COURSEWORK MARK REVIEW REQUEST FORM', kind: 'assignment', detail_status: 'available'},
      {id: '43', course_id: '12', title: 'Unrelated private work', kind: 'quiz', detail_status: 'available'},
    ],
  }
}

test('desktop export is precisely the allowlisted offline reader schema', () => {
  const json = encodeQmplusSnapshot(sample())
  const result = JSON.parse(json)
  assert.deepEqual(Object.keys(result), ['schema_version', 'source', 'fetched_at', 'ok', 'partial', 'courses', 'activities', 'warnings'])
  assert.equal(result.fetched_at, fetchedAt)
  assert.equal(result.partial, true)
  assert.deepEqual(result.warnings, ['QM_DETAIL_PARTIAL'])
  assert.deepEqual(result.courses.map(course => course.id), ['10', '11'])
  assert.deepEqual(result.activities.map(activity => activity.id), ['40', '41'])
  assert.deepEqual(result.courses[0], {
    id: '10', name: 'EBU1000 Calculus', short_name: 'EBU1000', url: 'https://qmplus.qmul.ac.uk/course/view.php?id=10',
    start_at: null, end_at: null, current_term_status: 'current',
  })
  assert.deepEqual(result.activities[0], {
    id: '40', course_id: '10', title: 'Assignment 1', kind: 'assignment', url: 'https://qmplus.qmul.ac.uk/mod/assign/view.php?id=40',
    due_at: '2026-12-16T20:00:00Z', opens_at: null, closes_at: null, cutoff_at: null,
    time_limit_seconds: null, detail_status: 'available',
  })
  assert.equal(result.activities[1].url, 'https://qmplus.qmul.ac.uk/mod/quiz/view.php?id=41')
  assert.equal(result.activities[1].time_limit_seconds, 900)
  assert.doesNotMatch(json, /test-student|fixture-secret|cache_warning|new_assignment_ids|opaque-profile|Personal grading status|Raw source text|Unrelated private|unsafe\.invalid/)
})

test('desktop export rejects malformed reader fields and unsuccessful captures', () => {
  for (const mutate of [
    value => { value.ok = false },
    value => { value.error_code = 'QM_LOGIN_REQUIRED' },
    value => { value.fetched_at = '2026-12-15T16:00:00+08:00' },
    value => { value.courses[0].id = '10\n' },
    value => { value.courses[0].start_at = '2026-02-30T09:00:00Z' },
    value => { value.activities[0].title = 'fixture\u001b[2J' },
    value => { value.activities[0].title = 'fixture\uD800' },
    value => { value.activities[0].time_limit_seconds = -1 },
    value => { value.activities[1].id = value.activities[0].id },
  ]) {
    const invalid = sample()
    mutate(invalid)
    assert.throws(() => encodeQmplusSnapshot(invalid), /Invalid QMplus/)
  }
})

test('the 512 KiB reader cap applies to the UTF-8 file, not just string length', () => {
  const capture = sample()
  const activity = capture.activities[0]
  capture.activities = Array.from({length: 500}, (_, index) => ({
    ...activity, id: String(index + 1), title: '作业'.repeat(256),
  }))
  assert.throws(() => encodeQmplusSnapshot(capture), /Invalid QMplus/)
})

test('course UI reveals JSON only in response to an explicit action and does not access clipboard or login storage', () => {
  const component = readFileSync(new URL('../src/QmplusSnapshotExport.jsx', import.meta.url), 'utf8')
  const hub = readFileSync(new URL('../src/CourseHub.jsx', import.meta.url), 'utf8')
  assert.match(hub, /snapshotExport&&qm\?\.ok&&<QmplusSnapshotExport/)
  assert.match(component, /const \[revealed, setRevealed\] = useState\(null\)/)
  assert.match(component, /onClick=\{reveal\}/)
  assert.match(component, /json !== null && <textarea[^>]*readOnly/)
  assert.match(component, /currentSnapshot\(\) !== snapshot/)
  assert.doesNotMatch(component, /navigator\.clipboard|localStorage|sessionStorage|document\.cookie|load_qmplus_login/)
})
