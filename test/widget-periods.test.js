import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import { fileURLToPath } from 'node:url'
import { build } from 'esbuild'
import { FALLBACK_SLOTS, coursePeriodEnds, parseTimeMinutes } from '../src/planner-domain.js'

// Run the actual card data layer against the calendar's bell schedule. The
// host supplies the system language only; no platform clock or network is used.
const ets = new URL('../native/harmony/entry/src/main/ets/', import.meta.url)
const { outputFiles: [module] } = await build({
  stdin: {
    contents: `
      export { TodayCourseWidgetData, WidgetArchive, WidgetArchiveCourse, WidgetCoursePreferences } from './widget/TodayCourseWidgetData.ets'
      export { SlotMetadata, Course, ScheduleSnapshot } from './common/Models.ets'
    `,
    resolveDir: fileURLToPath(ets),
  },
  bundle: true, format: 'esm', platform: 'node', write: false,
  resolveExtensions: ['.ets', '.js'], loader: {'.ets': 'ts'},
  plugins: [{name: 'widget-locale', setup(builder) {
    builder.onResolve({filter: /^@kit\.LocalizationKit$/}, request => ({path: request.path, namespace: 'test'}))
    builder.onLoad({filter: /.*/, namespace: 'test'}, () => ({
      contents: "export const i18n = {System: {getSystemLanguage: () => 'zh-Hans'}}",
    }))
  }}],
})
const { TodayCourseWidgetData: widget, SlotMetadata, WidgetArchive, WidgetArchiveCourse,
  WidgetCoursePreferences, Course, ScheduleSnapshot } =
  await import(`data:text/javascript;base64,${Buffer.from(module.contents).toString('base64')}`)

const read = path => readFileSync(new URL('../' + path, import.meta.url), 'utf8')
const beijingMonday = Date.parse('2026-03-02T00:00:00+08:00')
const timeAt = clock => beijingMonday + parseTimeMinutes(clock) * 60000
const slots = FALLBACK_SLOTS
const course = (id, first, last, day = 1) => new Course(id, id, 'Teacher', 'Room', '', [1], [], day, first, last,
  `${first + 1}-${last + 1}节`, slots[first].start + '-' + slots[last].end)
const archive = courses => widget.scheduleToArchive(new ScheduleSnapshot('term', '2026-03-02', '2026-03-01T09:00:00Z', courses))
const prefs = new WidgetCoursePreferences(false, false, 1, 'zh-Hans')

test('widget platforms and the calendar agree on the actual fourteen periods', () => {
  const android = read('native/android/app/src/main/java/com/nemoyu/wheretostudy/nativeapp/AppModels.kt')
  const apple = read('native/apple/Sources/Shared/Models.swift')
  const asSlots = rows => [...rows].map(([,index,label,start,end]) => ({index:Number(index),label,start,end}))
  assert.equal(slots.length, 14)
  assert.deepEqual(asSlots(android.matchAll(/SlotMetadata\(\s*(\d+),\s*"(\d+)",\s*"([\d:]+)",\s*"([\d:]+)"\)/g)),slots)
  assert.deepEqual(asSlots(apple.matchAll(/\.init\(index: (\d+), label: "(\d+)", start: "([\d:]+)", end: "([\d:]+)"\)/g)),slots)
  assert.deepEqual(SlotMetadata.defaults.map(slot=>({...slot})),slots)
})

test('each bell changes the current class to a break or finished, independently of device timezone', () => {
  const all = archive([course('Class',0,13)])
  const calendarEnds = coursePeriodEnds({start_slot:0,end_slot:13}, slots)
  const binding = now => widget.bindingAtEpoch(all, prefs, 4, now)
  assert.equal(binding(timeAt(slots[0].start) - 1).statusText, '下一节 · 08:00')
  for (const [i, slot] of slots.entries()) {
    const before = binding(timeAt(slot.end) - 1)
    const atStart = binding(timeAt(slot.start))
    const after = binding(timeAt(slot.end))
    assert.equal(atStart.statusText, `进行中 · ${calendarEnds[i].end} 下课`)
    assert.equal(before.statusText, atStart.statusText)
    assert.equal(atStart.todayShownCount, 1)
    assert.equal(atStart.todayCountText, '1 门')
    assert.ok(atStart.course1Highlighted)
    assert.doesNotMatch(before.course1Details, /Room|Teacher/)
    if (i === slots.length - 1) {
      assert.equal(after.statusText, '今日课程已结束')
      assert.equal(after.course1Highlighted, false)
      assert.equal(calendarEnds[i].breakMinutes, null)
    } else {
      const next = slots[i + 1].start
      const breakMinutes = parseTimeMinutes(next) - parseTimeMinutes(slot.end)
      assert.equal(after.statusText, `课间 · ${next} 继续`)
      assert.equal(binding(timeAt(next)-1).statusText, after.statusText)
      assert.equal(widget.nextRefreshMinutes(timeAt(slot.end), all), breakMinutes)
      assert.equal(calendarEnds[i].breakMinutes, breakMinutes)
      assert.equal(after.course1Highlighted, true)
    }
  }
})

test('a small widget identifies the actual class, leaves tomorrow unhighlighted and keeps the full timespan', () => {
  const courses = archive([course('Early',0,1),course('Current',2,4),course('Tomorrow',0,1,2)])
  for (const dimension of [2,3,4]) {
    for (const [time,status] of [['09:35','下一节 · 09:50'],['10:00','进行中 · 10:35 下课'],['10:35','课间 · 10:40 继续']]) {
      const card = widget.bindingAtEpoch(courses,prefs,dimension,timeAt(time))
      assert.equal(card.statusText,status)
      assert.match(card.course1Name,/Current/)
      assert.equal(card.course1Highlighted,true)
      assert.match(card.course1Details,/09:50-12:15/)
      assert.equal(card.todayShownCount,1)
      assert.equal(card.tomorrowShownCount,0)
    }
  }
  const large = widget.bindingAtEpoch(courses,new WidgetCoursePreferences(false,false,6,'zh-Hans'),4,timeAt('10:35'))
  assert.equal(large.tomorrowShownCount,1)
  assert.equal(large.course3Highlighted,false)
  assert.equal(large.course3Name,'Tomorrow')
  assert.match(large.course2PeriodEnds,/10:35.*11:25.*12:15/)
})

test('legacy ranges require real start and end matches and never subdivide exams', () => {
  const old = (range,kind='') => new WidgetArchiveCourse('a','A','','','1-2节',range,1,[1],[],0,kind)
  const status = row => widget.statusSummary([row],parseTimeMinutes('08:46'))
  assert.equal(status(old('08:00–09:35')), '课间 · 08:50 继续')
  assert.equal(status(old('08:00-09:35','exam')), '进行中 · 09:35 下课')
  assert.equal(status(old('08:12-09:35')), '进行中 · 09:35 下课')
  assert.equal(status(old('08:00-09:35','personal-activity')), '进行中 · 09:35 下课')
  assert.equal(status(old('08:00-09:99')), '')
  assert.equal(status(old('09:35-08:00')), '')
  assert.equal(status(old('08:00-08:45')), '今日课程已结束')
  const nextDay = new WidgetArchive('2026-03-02','2026-03-01T20:00:00Z',[old('08:00-09:35')])
  const after = widget.bindingAtEpoch(nextDay,prefs,2,timeAt('00:00')+86400000)
  assert.equal(after.todayShownCount,0)
  assert.equal(after.course1Highlighted,false)
  assert.equal(after.course1Name,'')
})

test('only the active class is marked, and clearing the archive removes all prior widget rows', () => {
  const large = new WidgetCoursePreferences(true, true, 6, 'zh-Hans')
  const rows = archive([course('One',0,1), course('Two',2,3), course('Three',4,5)])
  const snapshot = widget.bindingAtEpoch(rows, large, 4, timeAt('08:46'))
  assert.equal(snapshot.course1Name, '课间 · One')
  assert.equal(snapshot.course2Name, 'Two')
  assert.equal(snapshot.course3Name, 'Three')
  assert.match(snapshot.course1Details, /Room.*Teacher/)
  assert.match(snapshot.course1PeriodEnds, /08:45.*09:35/)
  const following = widget.bindingAtEpoch(rows, large, 4, timeAt('09:35'))
  assert.equal(following.course1Name, 'One')
  assert.equal(following.course2Name, '下一节 · Two')
  assert.equal(following.course3Name, 'Three')
  const cleared = widget.bindingAtEpoch(null, large, 4, timeAt('09:35'))
  assert.equal(cleared.statusText, '')
  assert.equal(cleared.emptyText, '打开应用获取个人课表')
  const noClasses = widget.bindingAtEpoch(archive([]), large, 4, timeAt('09:35'))
  assert.equal(noClasses.emptyText, '今日无课')
  assert.equal(noClasses.statusText, '今天可以自由安排')
  assert.equal(cleared.todayShownCount, 0)
  assert.equal(cleared.tomorrowShownCount, 0)
  for (let row = 1; row <= 6; row++) {
    for (const key of ['Name', 'Details', 'PeriodEnds', 'Group']) {
      assert.equal(cleared[`course${row}${key}`], '')
    }
    assert.equal(cleared[`course${row}Highlighted`], false)
  }
})

test('Harmony uses the same card for the launcher and preview with a compact selector only in widget settings', () => {
  const path = 'native/harmony/entry/src/main/ets/'
  const settings = read(path + 'view/SettingsView.ets')
  const form = read(path + 'widget/pages/TodayCourseCard.ets')
  const view = read(path + 'widget/WidgetCardView.ets')
  for (const source of [settings, form]) assert.match(source, /WidgetCardView\(\{/)
  assert.match(form, /@LocalStorageProp\('card'\)/)
  assert.match(settings, /WidgetSync\.themeBinding\(TodayCourseWidgetData\.previewBinding/)
  const selector = settings.slice(settings.indexOf('  widgetOptions('), settings.indexOf('  widgetSurface()'))
  assert.match(selector, /minHeight: 24/)
  assert.match(selector, /\.padding\(2\)/)
  assert.match(selector, /\.responseRegion\([^\n]*height: 34/)
  assert.match(selector, /PanDirection\.Horizontal/)
  assert.match(selector, /\.accessibilitySelected\(selected\(\) === index\)/)
  assert.equal(settings.match(/this\.widgetOptions\(/g)?.length, 2)
  assert.match(settings, /this\.segmentedOptions\([\s\S]*?'settings\.campus'/)
  assert.match(view, /Image\(\$r\('app\.media\.ic_widget_calendar'\)\)/)
  assert.match(view, /Text\(row\.title\)[\s\S]*?Text\(row\.time\)[\s\S]*?Text\(row\.periodEnds\)/)
})

test('widget presentation keeps the current phase separate from the original course and exam names', () => {
  const current = archive([course('Class · Group A', 0, 1)])
  const data = widget.bindingAtEpoch(current, new WidgetCoursePreferences(true, true, 4), 3, timeAt('08:46'))
  assert.equal(data.card.todayRows[0].title, 'Class · Group A')
  assert.equal(data.card.todayRows[0].phase, '课间')
  assert.equal(data.card.todayRows[0].time, '08:00-09:35')
  assert.equal(data.card.status, '课间 · 08:50 继续')
  assert.equal(data.card.date, '3月2日 · 周一 · 公历第10周 · 第1教学周')
  assert.match(data.card.todayRows[0].periodEnds, /08:45.*09:35/)
  const exam = new WidgetArchiveCourse('x', 'Final · A', '', '', '考试', '', 1, [1], [], 0, 'exam')
  const row = widget.bindingAtEpoch(new WidgetArchive('2026-03-02', 'fixture', [exam]), prefs, 2, timeAt('08:46')).card.todayRows[0]
  assert.equal(row.title, '考试 · Final · A')
  assert.equal(row.phase, '')
  assert.equal(row.time, '无时间')
  assert.equal(row.periodEnds, '')
})

test('card layout preserves privacy, capacity and row priorities across all three form families', () => {
  const data = archive([course('A',0,1), course('B',2,4), course('C',5,6), course('D',7,8,2), course('E',9,10,2), course('F',11,12,2)])
  for (const size of [2,3,4]) for (const limit of [1,2,3,4,5,6]) {
    for (const location of [true,false]) for (const teacher of [true,false]) {
      const pref = new WidgetCoursePreferences(location,teacher,limit)
      const binding = widget.bindingAtEpoch(data,pref,size,timeAt('11:00'))
      const { todayRows, tomorrowRows, tomorrowTitle } = binding.card
      const rows = [...todayRows, ...tomorrowRows]
      assert.equal(rows.length, Math.min(limit,size === 4 ? 6 : 2))
      assert.equal(rows.filter(r=>r.phase).length,1)
      assert.equal(rows.find(r=>r.phase).title,'B')
      assert.equal(rows.find(r=>r.phase).inProgress,true)
      assert.equal(todayRows.length, Math.min(3,rows.length))
      assert.equal(tomorrowTitle, rows.length > 3 ? '明日课程' : '')
      assert.equal(tomorrowRows.length, Math.max(0,rows.length - 3))
      assert.ok(rows.every(r=>r.details.includes('Room')===location))
      assert.ok(rows.every(r=>r.details.includes('Teacher')===(teacher && (size!==2||!location))))
      assert.ok(rows.slice(3).every(r=>!r.phase && !r.periodEnds))
      if (size === 2 || rows.length === 6 || (size === 3 && rows.length === 2)) {
        assert.ok(rows.every(r=>!r.periodEnds))
      }
      if (size === 3 && rows.length === 2) assert.ok(binding.card.hint)
    }
  }
  const empty = widget.bindingAtEpoch(archive([]),new WidgetCoursePreferences(true,true,4,'en'),2,timeAt('08:30')).card
  assert.equal(empty.empty,'No classes today')
  assert.equal(empty.status,'')
  const cleared = widget.bindingAtEpoch(null,prefs,2,timeAt('09:00')).card
  assert.equal(cleared.date,'')
  assert.equal(cleared.todayRows.length,0)
  assert.equal(cleared.tomorrowRows.length,0)
  assert.equal(cleared.tomorrowTitle,'')
})

test('tomorrow has its own heading and never inherits the active course or replaces an empty today', () => {
  const pref = new WidgetCoursePreferences(true, true, 4, 'zh-Hans')
  const today = [course('A',0,1), course('B',2,4)]
  const tomorrow = [course('C',5,6,2), course('D',7,8,2), course('E',9,10,2)]
  const result = widget.bindingAtEpoch(archive([...today, ...tomorrow]),pref,4,timeAt('08:46'))
  assert.equal(result.card.count, '2 门')
  assert.deepEqual(result.card.todayRows.map(r=>r.title), ['A','B'])
  assert.ok(result.card.todayRows.every(r=>r.periodEnds.startsWith('每节下课时间 · ')))
  assert.equal(result.card.tomorrowTitle, '明日课程')
  assert.deepEqual(result.card.tomorrowRows.map(r=>r.title), ['C','D'])
  assert.ok(result.card.tomorrowRows.every(r=>!r.phase && !r.periodEnds))
  assert.equal(result.course3Group,'明日课程')
  assert.equal(result.course4Group,'')
  for (const dimension of [2,3,4]) {
    const card = widget.bindingAtEpoch(archive(tomorrow),pref,dimension,timeAt('08:46')).card
    assert.equal(card.count, '')
    assert.equal(card.empty, '今日无课')
    assert.equal(card.tomorrowTitle, '明日课程')
    assert.equal(card.tomorrowRows.length, dimension === 4 ? 3 : 1)
  }
})
