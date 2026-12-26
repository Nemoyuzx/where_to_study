import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import { fileURLToPath } from 'node:url'
import { build } from 'esbuild'

const ets = new URL('../native/harmony/entry/src/main/ets/', import.meta.url)
const readCalendar = name => readFileSync(new URL(`view/calendar/${name}.ets`, ets), 'utf8')
const { outputFiles: [module] } = await build({
  stdin: {
    contents: `
      export { SharedCalendarProjection } from './view/calendar/SharedCalendarProjection.ets';
      export { CalendarTimelineDay, CalendarTimelineLogic } from './view/calendar/CalendarLogic.ets';
      export { ScheduleShareCodec } from './common/ScheduleShare.ets';
      export { DateParts } from './common/StrictDates.ets';
      export { Course } from './common/Models.ets';
      export { PersonalActivity, PersonalActivityDraft } from './common/PersonalActivity.ets';
    `,
    resolveDir: fileURLToPath(ets),
  },
  bundle: true,
  format: 'esm',
  platform: 'node',
  resolveExtensions: ['.ets', '.js'],
  loader: { '.ets': 'ts' },
  write: false,
  // These device services are not used by the date and timeline models under test.
  plugins: [{ name: 'host-calendar-services', setup(builder) {
    builder.onResolve({ filter: /^@kit\.(ArkUI|LocalizationKit)$/ }, request => ({ path: request.path, namespace: 'test' }))
    builder.onLoad({ filter: /^@kit\./, namespace: 'test' }, request => ({
      contents: request.path === '@kit.ArkUI' ? 'export const mediaquery = {};' : 'export const i18n = {};',
    }))
  } }],
})
const { CalendarTimelineDay, CalendarTimelineLogic, Course, DateParts, PersonalActivity, PersonalActivityDraft,
  ScheduleShareCodec, SharedCalendarProjection } =
  await import(`data:text/javascript;base64,${Buffer.from(module.contents).toString('base64')}`)

function record(id, title, start, courses, enabled = true) {
  const document = ScheduleShareCodec.decode(`WTS1:${JSON.stringify({ v: 1, start, courses })}`)
  return { id, title, enabled, document }
}

const row = (n, s, e, w) => ({ n, t: '', r: '', d: 1, s, e, w })

test('shared occurrences use each document’s own term start and update after visibility changes', () => {
  const earlier = record('one', '林同学', '2026-08-31', [row('数据结构', 0, 1, [1, 3])])
  const later = record('two', 'Ming', '2026-09-14', [row('Robotics', 0, 0, [1])])
  const projection = new SharedCalendarProjection()
  const records = [earlier, later]
  const monday = new DateParts(2026, 9, 14)

  assert.deepEqual(projection.coursesOn(records, new DateParts(2026, 8, 31)).map(item => item.owner), ['林同学'])
  assert.deepEqual(projection.coursesOn(records, new DateParts(2026, 9, 7)), [])
  assert.deepEqual(projection.coursesOn(records, new DateParts(2026, 9, 15)), [])
  const shared = projection.coursesOn(records, monday)
  assert.deepEqual(shared.map(item => [item.owner, item.course.name]), [['Ming', 'Robotics'], ['林同学', '数据结构']])
  assert.equal(new Set(shared.map(item => item.id)).size, 2)
  assert.strictEqual(projection.coursesOn(records, monday), shared)
  assert.deepEqual(projection.coursesOn([earlier, { ...later, enabled: false }], monday).map(item => item.owner), ['林同学'])
  assert.deepEqual(projection.coursesOn([], monday), [])
})

test('timeline coalesces overlapping friends without adding them to personal appointments', () => {
  const monday = new DateParts(2026, 9, 14)
  const records = [
    record('one', 'A', '2026-09-14', [row('Long class', 1, 2, [1]), row('Later', 4, 4, [1])]),
    record('two', 'B', '2026-09-14', [row('Concurrent class', 2, 2, [1])]),
  ]
  const exam = new Course('personal-exam', 'Short exam', '', '', '', [], [], 1, 0, 0, '', '', '',
    'exam', '2026-09-14', '08:49', '08:50')
  const personal = [exam]
  const shared = new SharedCalendarProjection().coursesOn(records, monday)
  const activity = new PersonalActivity('activity', new PersonalActivityDraft(
    'Local activity', '2026-09-14', false, '08:50', '08:51', '', ''))
  const day = new CalendarTimelineDay(monday, personal, [], shared, [activity])
  const dayWithoutShared = new CalendarTimelineDay(monday, personal, [], [], [activity])

  assert.equal(day.activityLaneNeeded, true)
  assert.equal(dayWithoutShared.activityLaneNeeded, true, 'a personal activity also avoids the painted short exam')
  assert.deepEqual(day.timedActivities.map(item => item.activity), [activity])
  assert.equal(day.sharedCourses.length, 3)
  assert.deepEqual(day.sharedBlocks.map(block => block.entries.map(item => item.course.name)), [
    ['Long class', 'Concurrent class'], ['Later'],
  ])
  assert.deepEqual(day.sharedBlocks.map(block => block.conflictsWithPersonal), [true, false],
    'the short exam’s painted height still reserves space even though its official time just touches the class')
  assert.equal(day.hasSharedConflict, true)
  assert.strictEqual(day.courses, personal)
  assert.deepEqual(day.courses.map(course => course.id), ['personal-exam'])
  assert.deepEqual(new CalendarTimelineDay(monday, personal, []).sharedBlocks, [])
  assert.equal(SharedCalendarProjection.laneWidth((320 - 48) / 7, true), (320 - 48) / 7 * 0.32)
  assert.equal(SharedCalendarProjection.laneWidth(2_000, false), 184)
})

test('the reconciliation list removes hidden blocks while the visible dates stay the same', () => {
  const monday = new DateParts(2026, 9, 14)
  const tuesday = new DateParts(2026, 9, 15)
  const alice = record('one', 'Alice', '2026-09-14', [row('Early', 0, 1, [1]), row('Later', 4, 4, [1])])
  const bob = record('two', 'Bob', '2026-09-14', [row('Concurrent', 1, 1, [1])])
  const projection = new SharedCalendarProjection()
  const visible = (records, dates = [monday, tuesday]) => CalendarTimelineLogic.sharedPlacements(
    dates.map(date => new CalendarTimelineDay(date, [], [], projection.coursesOn(records, date)))
  )

  const all = visible([alice, bob])
  assert.deepEqual(all.map(item => item.block.entries.map(entry => entry.owner)), [['Alice', 'Bob'], ['Alice']])
  const partial = visible([alice, { ...bob, enabled: false }])
  assert.notEqual(partial[0].key, all[0].key, 'changed overlapping group must replace its rendered subtree')
  assert.equal(partial[1].key, all[1].key, 'an unaffected block keeps its rendered subtree')
  assert.deepEqual(visible([{ ...alice, enabled: false }, { ...bob, enabled: false }]), [])
  assert.deepEqual(visible([alice, bob]).map(item => item.key), all.map(item => item.key))
  assert.notEqual(visible([alice, bob], [tuesday, monday])[0].key, all[0].key,
    'moving a surviving date to another column must update its placement')
})

test('day, week and month expose a separate read-only calendar surface on both layouts', () => {
  const timeline = readCalendar('MobileCalendarTimelineView')
  assert.match(timeline, /ForEach\(this\.placementsOf\(day\)[\s\S]*?this\.courseBlock\(/)
  assert.match(timeline, /ForEach\(CalendarTimelineLogic\.sharedPlacements\(this\.days\)[\s\S]*?this\.sharedCourseBlock\(/)
  assert.doesNotMatch(timeline, /ForEach\(day\.sharedBlocks/,
    'a nested loop beneath a stable date key retains its original day snapshot')
  assert.match(timeline, /private sharedCountOn\(date: DateParts\)[\s\S]*?this\.days\.find/)
  assert.match(timeline, /@Monitor\('days'\)[\s\S]*?if \(current\.length === 0\) \{ this\.sharedDetailsVisible = false; \}/)
  assert.match(timeline, /this\.dayWidthValue\(\) - this\.activityLaneWidth\(dayIndex\)/)
  assert.match(timeline, /this\.existingLaneWidth\(dayIndex\) - this\.sharedLaneWidth\(dayIndex\)/)
  assert.match(timeline, /block\.conflictsWithPersonal \? this\.sharedLaneWidth\(dayIndex\) : this\.existingLaneWidth\(dayIndex\)/)
  assert.match(timeline, /SharedCalendarProjection\.laneWidth\(this\.existingLaneWidth\(dayIndex\),/)
  assert.match(timeline, /this\.existingLaneWidth\(dayIndex\) -\s*this\.sharedBlockAreaWidth\(dayIndex, block\)/)
  assert.match(timeline, /\.bindSheet\(this\.sharedDetailsVisible, this\.sharedDetailsSheet\(\)/)
  assert.match(timeline, /\.id\('calendar\.shared\.selected-day-action'\)[\s\S]*?this\.openSharedDetails\(this\.selectedDate, this\.selectedSharedCourses\(\)\)/)
  const sharedCard = readCalendar('SharedCalendarCourseList')
  assert.doesNotMatch(sharedCard, /CourseRemovalButton|onOpenCourse|\.onClick\(|onOpenCoursework/)

  for (const [view, layout] of [['MobileTeachingCalendarView', 'mobile'], ['ExpandedTeachingCalendarView', 'expanded']]) {
    const source = readCalendar(view)
    assert.match(source, /@Consumer\('sharedSchedules'\) sharedSchedules: SharedScheduleStore/)
    assert.match(source, /isSampleMode\(\) \? \[\] : this\.sharedCalendar\.coursesOn/)
    assert.match(source, /new CalendarTimelineDay\(day, this\.coursesOn\(day\), this\.holidayItemsOn\(day\), this\.sharedCoursesOn\(day\),\s*this\.model\.personalActivitiesOn\(day\)\)/)
    assert.ok(source.includes(`calendar.${layout}.month-shared.`))
    assert.match(source, /SharedCalendarCourseList\(\{ entries: this\.sharedCoursesOn/)
    assert.match(source, /ForEach\(this\.coursesOn\(day\)[\s\S]*?CourseRemovalButton\(\{ course: course, date: day \}\)/)
    assert.doesNotMatch(source, /\.setSchedule\(|\.editCourse\(|\.importScheduleToCalendar\([^)]*shared/)
  }
  const mobile = readCalendar('MobileTeachingCalendarView')
  assert.match(mobile, /const shared: SharedCalendarCourse\[\] = this\.sharedCoursesOn\(day\);[\s\S]*?data\.monthSharedCourses === shared/)
  const expanded = readCalendar('ExpandedTeachingCalendarView')
  assert.match(expanded, /ensureTimelineSnapshot\(\): void \{[\s\S]*?this\.cachedTimelineSharedRecords === sharedRecords/)
})
