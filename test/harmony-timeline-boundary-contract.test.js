import assert from 'node:assert/strict'
import {readFileSync} from 'node:fs'
import test from 'node:test'

const read = path => readFileSync(new URL('../native/harmony/entry/src/main/ets/' + path, import.meta.url), 'utf8').replace(/\r\n/g, '\n')
const mobile = read('view/calendar/MobileTeachingCalendarView.ets')
const start = mobile.indexOf('  timelineContent(')
const end = mobile.indexOf('  private timelineCoursework(', start)
assert.ok(start >= 0 && end > start, 'inspect the actual mobile day/week timeline builder')
const builder = mobile.slice(start, end)
const preludeStart = mobile.indexOf('  timelinePrelude(')
const preludeEnd = mobile.indexOf('  private timelinePreludeScrolls(', preludeStart)
assert.ok(preludeStart >= 0 && preludeEnd > preludeStart, 'inspect the shared summary and all-day builder')
const prelude = mobile.slice(preludeStart, preludeEnd)
const scrollStart = builder.indexOf('      Scroll(interactive ? this.timelineScroller : this.incomingTimelineScroller)')
assert.ok(scrollStart >= 0, 'current and incoming timelines retain their native scrollers')
const scroll = builder.slice(scrollStart)

test('reported mobile day/week timeline has native rebound at both boundaries', () => {
  assert.match(scroll, /\.scrollable\(ScrollDirection\.Vertical\)/)
  assert.match(scroll, /\.edgeEffect\(EdgeEffect\.Spring, \{ alwaysEnabled: true \}\)\s*\.width\('100%'\)\s*\.id\('calendar\.mobile\.timeline-scroll'\)/)
  assert.doesNotMatch(scroll, /EdgeEffect\.(Fade|None)|\.enableScrollInteraction\(false\)/)
})

test('timeline rebound keeps the regular header fixed and shares its controls with short scroll viewports', () => {
  const fixedHeader = builder.slice(0, scrollStart)
  assert.match(prelude, /this\.selectedDateSummary\(/)
  assert.match(prelude, /this\.selectedDateCourses\(/)
  assert.match(prelude, /this\.allDayItems\(renderMode, renderDate, interactive\)/)
  assert.match(fixedHeader, /if \(!this\.timelinePreludeScrolls\(renderMode, renderDate\)\) \{\s*this\.timelinePrelude\(renderMode, renderDate, interactive\)/)
  assert.match(scroll, /if \(this\.timelinePreludeScrolls\(renderMode, renderDate\)\) \{\s*this\.timelinePrelude\(renderMode, renderDate, interactive\)/)
  assert.equal((builder.match(/this\.timelinePrelude\(/g) ?? []).length, 2)
})

test('timeline keeps course geometry and scroll reset while period swipes exclude the horizontal all-day row', () => {
  assert.match(scroll, /placements: MobileCalendarTimelineView\.placementsFor\(/)
  assert.match(scroll, /this\.scrollTimelineToInitialHour\(renderMode, renderDate, this\.timelineScroller\)/)
  assert.match(scroll, /\.id\('calendar\.mobile\.timeline-grid'\)\s*\.gesture\(\s*PanGesture\(\{ fingers: 1, direction: PanDirection\.Horizontal, distance: 18 \}\)/)
  const allDay = mobile.slice(mobile.indexOf('  dayAllDayItems('), mobile.indexOf('  weekAllDayItems('))
  assert.match(allDay, /\.scrollable\(ScrollDirection\.Horizontal\)/)
  assert.doesNotMatch(allDay, /handlePeriodSwipe|PanGesture/)
  assert.match(read('view/calendar/MobileCalendarTimelineView.ets'), /static readonly hourHeight: number = 72;/)
  assert.match(read('common/ControlMetrics.ets'), /static readonly height: number = 32;/)
})
