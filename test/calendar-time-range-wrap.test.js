import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'

const read = (path) => readFileSync(new URL(`../${path}`, import.meta.url), 'utf8').replace(/\r\n/g, '\n')

const appSource = read('src/App.jsx')
const appCss = read('src/App.css')
const appleTimeline = read('native/apple/Sources/Shared/CalendarTimelineView.swift')
const appleMobileTimeline = read('native/apple/Sources/Shared/MobileCalendarTimelineView.swift')
const harmonyTimeline = read('native/harmony/entry/src/main/ets/view/calendar/MobileCalendarTimelineView.ets')
const androidTimeline = read('native/android/app/src/main/java/com/nemoyu/wheretostudy/nativeapp/CalendarTimelineView.kt')

test('web course time ranges break between start and end without ellipsis or hiding', () => {
  assert.match(
    appSource,
    /<span className="course-block-time">\s*<span>\{bounds\.start\}-<\/span><span>\{bounds\.end\}<\/span>\s*<\/span>/,
  )
  assert.match(
    appCss,
    /\.time-course-block > \.course-block-time\s*\{[^}]*display:\s*flex;[^}]*flex-wrap:\s*wrap;[^}]*text-overflow:\s*clip;/s,
  )
  assert.match(
    appCss,
    /\.time-course-block > \.course-block-time > span\s*\{[^}]*white-space:\s*nowrap;/s,
  )
  assert.doesNotMatch(appCss, /\.course-block-time\s*\{\s*display:\s*none;/s)
})

test('short web cards reserve space for both clock tokens before adding title lines', () => {
  assert.match(appCss, /container: calendar-card \/ size;/)
  for (const [height, lines] of [[74, 2], [62, 1]]) {
    const rule = appCss.split(`@container calendar-card (max-height: ${height}px)`)[1]
    assert.ok(rule?.split('}')[0].includes(`-webkit-line-clamp: ${lines};`))
  }
  assert.match(appCss, /@container calendar-card \(max-width: 84px\)[\s\S]*?\.course-block-time > span\s*\{[^}]*28cqi/)
})

test('both Apple timelines use fitting title lines and a clock split only at the separator', () => {
  for (const source of [appleTimeline, appleMobileTimeline]) {
    assert.match(source, /CalendarCourseBlockLabels\(\s*title: placement\.course\.name,\s*timeRange: placement\.course\.timeRange/)
  }
  assert.match(appleTimeline, /ViewThatFits\(in: \.vertical\)\s*\{\s*labels\(titleLines: 3\)\s*labels\(titleLines: 2\)\s*labels\(titleLines: 1\)/)
  assert.match(appleTimeline, /ViewThatFits\(in: \.horizontal\)[\s\S]*?Text\(range\[\.\.\.separator\]\)\s*Text\(range\[range\.index\(after: separator\)\.\.\.\]\)/)
})

test('Harmony timeline time ranges allow two lines with clipping instead of ellipsis', () => {
  const timeRanges = harmonyTimeline.match(
    /Text\(this\.timeRangeText\(placement\.course\)\)[\s\S]*?\.maxLines\(2\)\s*\.textOverflow\(\{ overflow: TextOverflow\.Clip \}\)/g,
  ) || []
  assert.equal(timeRanges.length, 3)
  assert.match(harmonyTimeline, /2 \* timeHeight \+ rowGap/)
  assert.match(harmonyTimeline, /MobileCalendarTimelineLayout\.courseTitleLineLimit\(this\.blockHeight\(course\), titleHeight, reserved\)/)
  assert.match(harmonyTimeline, /private timeRangeText\(course: Course\): string \{[\s\S]*?replace\('-', '-\\u200B'\)/)
})

test('Android timeline time ranges use the two-line time range helper', () => {
  assert.match(androidTimeline, /fun timeRangeLines\(/)
  assert.match(androidTimeline, /val course = \(block as CourseBlock\)\.course/)
  assert.match(
    androidTimeline,
    /CalendarTimelineLogic\.timeRangeLines\(\s*timeRange = course\.timeRange,\s*prefix = [\s\S]*?\)\s*val titleLineLimit = CalendarTimelineLogic\.courseTitleLineLimit\([\s\S]*?timeLineCount = timeLines\.size,[\s\S]*?drawWrapped\([^\n]+titleLineLimit, titleStep\)\s*timeLines\.forEach \{ line ->/,
  )
  assert.match(androidTimeline, /canvas\.clipPath\(/)
})

test('personal activities keep the same two time tokens without changing the 18px short-event hit area', () => {
  assert.match(appSource, /<span className="course-block-time">\s*<span>\{activity\.start\}–<\/span><span>\{activity\.end\}<\/span>/)
  assert.match(appSource, /minHeight: MIN_ACTIVITY_HEIGHT/)
  assert.match(appCss, /\.time-course-block\.personal-activity\[data-short\] :is\(small,span\) \{ display: none; \}/)
})
