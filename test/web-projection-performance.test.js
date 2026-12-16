import assert from 'node:assert/strict'
import test from 'node:test'
import {
  academicTimelineHours, createScheduleLookup, FALLBACK_SLOTS, favoriteDeadlinesForDate,
  indexFavoriteDeadlinesByDate,
} from '../src/planner-domain.js'
import { filterAssignmentQueries, filterImportantEvents, importantEventFilterOptions } from '../src/query-domain.js'

test('the course index keeps date, teaching week, stable ordering and occupied intervals', () => {
  const start = '2026-09-07'
  const course = { id: 'lecture', name: '课', weekday: 1, week_numbers: [1, 1, 3], start_slot: 0, end_slot: 0 }
  const exactTie = {
    id: 'exam', name: '课', event_kind: 'exam', event_date: start, start_time: '08:00', end_time: '08:50',
  }
  const pending = { id: 'pending', name: '时间待定', event_kind: 'exam', event_date: start }
  const late = { id: 'late', name: '晚间考试', event_kind: 'exam', event_date: '2026-10-05', start_time: '23:00', end_time: '24:00' }
  const ignored = { id: 'invalid', name: '异常记录', weekday: '1', week_numbers: ['100'], start_slot: 1, end_slot: 1 }
  const courses = [exactTie, course, pending, late, ignored]
  const lookup = createScheduleLookup(courses, start)
  assert.deepEqual(lookup.stateFor(start), { weekNumber: 1, weekday: 1, dayCourses: [pending, exactTie, course], busySlots: [0] })
  assert.deepEqual(lookup.stateFor('2026-09-14'), { weekNumber: 2, weekday: 1, dayCourses: [], busySlots: [] })
  assert.deepEqual(lookup.stateFor('2026-09-21'), { weekNumber: 3, weekday: 1, dayCourses: [course], busySlots: [0] })
  assert.deepEqual(lookup.stateFor('2026-10-05'), { weekNumber: 0, weekday: 1, dayCourses: [late], busySlots: [] })
  for (const date of ['', '2026-09-06', start, '2026-09-08', '2026-10-05']) {
    assert.equal(lookup.courseCountFor(date), lookup.stateFor(date).dayCourses.length)
  }
  assert.deepEqual(academicTimelineHours(courses, [start, late.event_date], FALLBACK_SLOTS, start), { start: 8, end: 24 })
  assert.equal(createScheduleLookup([course], '2026-09-14').courseCountFor(start), 0)
  assert.equal(lookup.courseCountFor(start), 3)
})

test('favorites grouped by date keep the normalization cap and first duplicate', () => {
  const kept = Array.from({ length: 500 }, (_, id) => ({
    id: String(id), name: `Event ${id}`, event_type: 'competition', source_type: 'contest_ddl',
    primary_deadline: id % 2 ? '2026-09-07T11:00:00+08:00' : '2026-10-05T08:00:00+08:00',
  }))
  const source = [kept[1], { ...kept[1], name: 'Duplicate' }, ...kept,
    { ...kept[0], id: 'excluded', primary_deadline: '2026-11-01T08:00:00+08:00' }]
  const byDate = indexFavoriteDeadlinesByDate(source)
  for (const date of ['2026-09-07', '2026-10-05', '2026-11-01']) {
    assert.deepEqual(byDate.get(date) || [], favoriteDeadlinesForDate(source, date))
  }
  assert.equal(byDate.get('2026-09-07').find(item => item.id === '1').name, 'Event 1')
})

test('query projections keep cutoff inclusivity, archive handling and stable sorting', () => {
  const now = new Date('2026-09-07T00:00:00Z')
  const item = { event_type: 'conference', source_type: 'contest_ddl', name: 'Workshop', categories: ['Vision'],
    primary_deadline: '2026-09-07 08:00', eligibility: 'Any engineering student' }
  const tiedFirst = { ...item, id: 'tied-first' }
  const tiedSecond = { ...item, id: 'tied-second' }
  const ended = { ...item, id: 'ended', name: 'Earlier Workshop', primary_deadline: '2026-09-07T07:59:59+08:00', categories: ['Theory'] }
  const archived = { ...item, id: 'archived', archived: true, categories: ['Archived'] }
  const school = { ...item, id: 'school', source_type: 'school_notice', event_type: 'competition', categories: ['Campus'] }
  const invalid = { ...item, id: 'invalid', primary_deadline: 'invalid', categories: ['Invalid'] }
  const events = [tiedFirst, invalid, tiedSecond, ended, archived, school]
  assert.deepEqual(filterImportantEvents(events, { query: ' engineering ', source: 'public', now }), [tiedFirst, tiedSecond])
  assert.deepEqual(filterImportantEvents(events, { source: 'public', includeExpired: true, now }), [ended, tiedFirst, tiedSecond, archived])
  assert.deepEqual(importantEventFilterOptions(events, { type: 'conference', source: 'public', now }), {
    types: ['competition', 'conference'], categories: ['Vision'],
  })
  const assignments = [ { id: 'due', deadline: '2026-09-07 08:00' }, { id: 'tbd', deadline: '' } ]
  assert.deepEqual(filterAssignmentQueries(assignments, { range: 'upcoming', now }), [assignments[0]])
  assert.deepEqual(filterAssignmentQueries(assignments, { range: 'past', now }), [])
  assert.deepEqual(filterAssignmentQueries(assignments), assignments)
})
