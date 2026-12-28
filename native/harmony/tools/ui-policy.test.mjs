import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const views = fileURLToPath(new URL('../entry/src/main/ets/view/', import.meta.url));
const read = name => readFileSync(join(views, name), 'utf8');
function files(directory) {
  return readdirSync(directory, { withFileTypes: true }).flatMap(entry =>
    entry.isDirectory() ? files(join(directory, entry.name)) : entry.name.endsWith('.ets') ? [join(directory, entry.name)] : []);
}

test('exam arrangement notices belong only to the exam query panel', () => {
  const examQuery = read('AcademicQueryViews.ets').split('export struct ExamQueryView')[1];
  assert.match(examQuery, /Text\(this\.model\.examStatusMessage\(\)\)/);
  assert.match(examQuery, /\.id\('query\.exams\.status'\)/);
  const callers = files(views).filter(file => readFileSync(file, 'utf8').includes('examStatusMessage()'));
  assert.deepEqual(callers, [join(views, 'AcademicQueryViews.ets')]);
});
// Preserve positions while excluding comments and quoted UI labels from the
// component inventory. Fluent attributes are balanced independently of bodies.
function codeOnly(source) {
  return source.replace(/\/\*[\s\S]*?\*\/|\/\/[^\n]*|'(?:\\.|[^'\\])*'|"(?:\\.|[^"\\])*"|`(?:\\.|[^`\\])*`/g,
    value => value.replace(/[^\n]/g, ' '));
}
function endOf(code, begin, open, close) {
  assert.equal(code[begin], open);
  let depth = 0;
  for (let index = begin; index < code.length; index++) {
    if (code[index] === open) depth++;
    if (code[index] === close && --depth === 0) return index + 1;
  }
  throw new Error('Unbalanced component source');
}
function scrollAttributes(source) {
  const code = codeOnly(source);
  const result = [];
  for (const match of code.matchAll(/\b(Scroll|List|Swiper)\s*\(/g)) {
    let position = endOf(code, code.indexOf('(', match.index), '(', ')');
    while (/\s/.test(code[position] ?? '') && position < code.length) position++;
    if (code[position] !== '{') continue;
    position = endOf(code, position, '{', '}');
    const begin = position;
    while (true) {
      const attribute = /^\s*\.\s*\w+\s*\(/.exec(code.slice(position));
      if (!attribute) break;
      position = endOf(code, position + attribute[0].lastIndexOf('('), '(', ')');
    }
    result.push({ kind: match[1], line: code.slice(0, match.index).split('\n').length, attributes: code.slice(begin, position) });
  }
  return result;
}

test('interactive scrollers provide boundary feedback and measurement containers disable it', () => {
  let count = 0;
  for (const file of files(views)) {
    for (const component of scrollAttributes(readFileSync(file, 'utf8'))) {
      const label = `${file}:${component.line} ${component.kind}`;
      if (/\.enableScrollInteraction\(false\)/.test(component.attributes)) {
        assert.match(component.attributes, /\.edgeEffect\(EdgeEffect\.None\)/, label);
        continue;
      }
      assert.match(component.attributes, /\.edgeEffect\(EdgeEffect\.(?:Spring|Fade),\s*\{\s*alwaysEnabled:\s*true\s*\}\)/, label);
      count++;
    }
  }
  assert.ok(count >= 20, 'Inventory must cover the real page, calendar and dialog scrollers');
});
test('phone day and week timelines spring vertically while month details keep fade feedback', () => {
  const mobile = read('calendar/MobileTeachingCalendarView.ets');
  const timeline = mobile.slice(mobile.indexOf('Scroll(interactive ? this.timelineScroller'), mobile.indexOf(".id('calendar.mobile.timeline-scroll')"));
  const details = mobile.slice(mobile.indexOf('List({ space: 0, scroller: interactive ?'), mobile.indexOf(".id('calendar.mobile.month-page."));
  assert.match(timeline, /\.scrollable\(ScrollDirection\.Vertical\)/);
  assert.match(timeline, /\.edgeEffect\(EdgeEffect\.Spring, \{ alwaysEnabled: true \}\)/);
  assert.match(details, /\.edgeEffect\(EdgeEffect\.Fade, \{ alwaysEnabled: true \}\)/);
  assert.match(details, /\.enableScrollInteraction\(interactive && this\.monthDetailsScrollEnabled\)/);
  assert.match(mobile, /\.parallelGesture\(/);
});
test('QM settings put the trailing disclosure and connection before credential opt-in and fields', () => {
  const source = read('SettingsView.ets');
  const qm = source.slice(source.indexOf('  qmPlusConnectionSurface() {'), source.indexOf('  accountSurface() {'));
  const connect = qm.indexOf(".id('settings.qmplus.connect')");
  const optIn = qm.indexOf(".id('settings.qmplus.autofill')");
  const account = qm.indexOf("'settings.qmplus.account'");
  const save = qm.indexOf(".id('settings.qmplus.save-login')");
  assert.ok(connect > 0 && connect < optIn && optIn < account && account < save);
  assert.match(qm, /\}\.layoutWeight\(1\)[\s\S]*?\.id\('settings.qmplus.details-toggle'\)/);
  assert.match(qm, /if \(this\.qmPlusSession\.savedLoginAvailable \? this\.qmPlusSession\.autoFillEnabled : this\.session\.qmPlusSaveLoginSelected\) \{/);
  assert.match(qm, /DisclosureClip\(\{ expanded: this\.session\.qmplusDetailsExpanded \}\)/);
});
test('classroom results share room cards without detailed schedules or historical evidence', () => {
  const planner = read('PlannerView.ets');
  const results = planner.slice(planner.indexOf('  resultsSurface() {'), planner.indexOf('  summarySurface() {'));
  assert.match(results, /this\.model\.text\(this\.model\.classroomResultSource\(\)\)/);
  assert.match(planner, /@Computed\s+get visibleRooms\(\): Classroom\[\]\s*\{\s*return this\.model\.matchingRooms\(\)/);
  assert.equal((planner.match(/this\.model\.matchingRooms\(\)/g) || []).length, 1);
  assert.match(results, /ForEach\(this\.visibleRooms,/);
  assert.match(results, /this\.classroomRow\(room\)/);
  assert.doesNotMatch(results, /教室全天安排|forecastRoom\(|expandedForecastRoom|slot\.start.*slot\.end/);
  assert.doesNotMatch(planner, /sampleDates|sample_count|参考日期|历史预测，非实时数据。/);
});
test('classroom dates fit the measured weekday strip without horizontal scrolling', () => {
  const planner = read('PlannerView.ets');
  assert.match(planner, /'周一', '周二', '周三', '周四', '周五', '周六', '周日'/);
  const strip = planner.slice(planner.indexOf('  classroomDateStrip() {'), planner.indexOf('  campusSegment() {'));
  assert.match(planner, /const dates: string\[\] = this\.model\.classroomDateOptions\(\)/);
  assert.match(planner, /getMeasureUtils\(\)\.measureText\([\s\S]*?ClassroomDateStripLayout\.shouldCompactChinese\(dates\.length, width, widest\)/);
  assert.match(planner, /ClassroomDateStripLayout\.plan\(dates, width, compact \? this\.widestClassroomDateLabel\(dates, true\) : widest, compact\)/);
  assert.match(strip, /ForEach\(this\.classroomDatePlan\.rows,[\s\S]*?ForEach\(dates,/);
  assert.match(strip, /\.layoutWeight\(1\)/);
  assert.match(strip, /\.id\('planner\.date\.' \+ date\)[\s\S]*?this\.model\.selectClassroomDate\(date\)/);
  assert.match(strip, /\.accessibilitySelected\(date === \(this\.model\.classroomForecastDate \|\| this\.todayText\)\)/);
  assert.match(strip, /Text\(this\.dateOptionLabel\(date, this\.classroomDatePlan\.compactWeekdays\)\)/);
  assert.match(strip, /\.accessibilityText\(this\.dateOptionLabel\(date\)\)/);
  assert.match(strip, /\.onAreaChange[\s\S]*?this\.classroomDateWidth = width/);
  assert.doesNotMatch(strip, /Scroll\(|ScrollDirection\.Horizontal/);
  assert.doesNotMatch(planner, /\bSelect\(/);
  assert.doesNotMatch(strip, /DatePickerDialog|\+' · '/);
});
test('past-period control sits with slot actions and only appears for today', () => {
  const planner = read('PlannerView.ets');
  const slots = planner.slice(planner.indexOf('  slotSurface() {'), planner.indexOf('  todayCoursesSurface() {'));
  assert.match(slots, /FlexWrap\.Wrap/);
  assert.match(slots, /'选中空闲'[\s\S]*'清空'[\s\S]*classroomForecastDate\.length === 0[\s\S]*'排除已过节次'/);
  assert.match(slots, /\.accessibilitySelected\(this\.model\.excludePastClassroomSlots\)/);
  assert.match(slots, /\.enabled\(!this\.model\.isPastClassroomSlot\(slot\.index\)\)/);
});
test('service hours keep separate campus and category strips together by the title', () => {
  const source = read('CampusServicesView.ets');
  const strips = source.slice(source.indexOf('  serviceFilters('), source.indexOf('  serviceHeader() {'));
  const header = source.slice(source.indexOf('  serviceHeader() {'), source.indexOf('  serviceCard('));
  assert.match(strips, /\.id\('services.campus-filter'\)/);
  assert.match(strips, /\.id\('services.category-filter'\)/);
  assert.match(strips, /\.scrollable\(ScrollDirection\.Horizontal\)/);
  assert.match(header, /this\.model\.text\('服务时间'\)[\s\S]*this\.serviceFilters\(true\)/);
  assert.match(header, /if \(this\.panelWidth < 600\) \{\s*this\.serviceFilters\(false\)/);
  const page = source.slice(source.indexOf('  build() {'));
  assert.match(page, /this\.serviceHeader\(\)[\s\S]*this\.chooseDate\(\)[\s\S]*TextInput\(/);
  assert.match(page, /this\.openOnlyFilter\(\)/);
  assert.match(source, /CampusServiceHours\.currentMinute\(now\)/);
  // The read-only time in the chart legend is independent of the header filters.
  const controls = source.slice(source.indexOf('  serviceFilters('), source.indexOf('  selfServiceTrack('))
  assert.doesNotMatch(controls, /查询时间|当前时间|选择地点/)
  assert.doesNotMatch(source, /customMinute|showTimePickerDialog/)
  assert.match(source, /timelineLegend\(\) \{[\s\S]*CampusServiceTimeline\.clock\(this\.queryMinute\)/)

  assert.match(page, /this\.serviceCard\(entry\)[\s\S]*this\.openOfficialPage\(\)/);
});
