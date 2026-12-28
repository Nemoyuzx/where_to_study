import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'

const read = file => readFileSync(new URL('../native/harmony/entry/src/main/ets/' + file + '.ets', import.meta.url), 'utf8')
const root = read('view/RootView')
const calendar = read('view/CalendarSectionView')
const phone = read('view/calendar/MobileTeachingCalendarView')
const wide = read('view/calendar/ExpandedTeachingCalendarView')
const indicator = read('view/SampleModeIndicator')

test('the only calendar-wide top row is for an active selection', () => {
  const body = calendar.slice(calendar.indexOf('  build()'))
  assert.match(body, /Column\(\) \{\s*if \(this\.session\.courseSelection\.active\) \{\s*Row\(/)
  assert.match(body, /calendar\.selection\.share[\s\S]*?this\.onShare\(selection\)/)
  assert.doesNotMatch(body, /calendar\.share'|calendar\.activity\.add'|scheduleSharingTitle/)
  for (const callback of [/onShareSchedule: \(\): void => this\.onShare\(null\)/g, /onAddActivity: \(\): void => this\.openActivityEditor\(null\)/g]) {
    assert.equal(body.match(callback)?.length, 2)
  }
})

test('window covers shade the system bars without expanding the interactive panels', () => {
  for (const view of [phone, wide]) {
    const cover = view.match(/\.bindContentCover\(([\s\S]*?)\n    \}\)/)?.[1]
    assert.ok(cover)
    assert.match(cover, /this\.allDayDialogDay !== null/)
    assert.match(cover, /backgroundColor: Color\.Transparent,\s*enableSafeArea: true/)
    assert.match(cover, /onWillDismiss:[\s\S]*this\.allDayDialogDay = null;[\s\S]*action\.dismiss\(\)/)
    assert.match(cover, view === phone ? /this\.session\.showingActions = false/ : /this\.dismissYearDay\(\)/)
    assert.match(view, /calendarCover\(\) \{[\s\S]*?this\.centeredAllDayDialog\([\s\S]*?else if/)
  }
  for (const view of [phone, wide, read('view/calendar/CalendarAllDayAgenda')]) {
    assert.match(view, /\.backgroundColor\('#(?:33|57)000000'\)\s*\.expandSafeArea\(\[SafeAreaType\.SYSTEM, SafeAreaType\.CUTOUT\]\)\s*\.onClick/)
  }
  assert.match(phone, /this\.rootGlobalY - this\.actionsCoverGlobalY/)
  assert.match(wide, /local\.x \+ this\.rootGlobalX - this\.coverGlobalX/)
  assert.match(wide, /local\.y \+ this\.rootGlobalY - this\.coverGlobalY/)
})

test('phone sharing lives in More and activity editing stays reachable on short and narrow screens', () => {
  const controls = phone.slice(phone.indexOf('  periodControls()'), phone.indexOf('  calendarModeStrip()'))
  assert.match(controls, /calendar\.more[\s\S]*?this\.session\.showingActions = true/)
  assert.doesNotMatch(controls, /calendar\.share'|scheduleSharingTitle/)
  const actions = phone.slice(phone.indexOf('  actionsOverlay()'), phone.indexOf('  private periodTitle()'))
  assert.match(actions, /'calendar\.share', true, \(\) => this\.onShareSchedule\(\)/)
  assert.match(actions, /Scroll\(\)[\s\S]*?safeRootHeight\(\)/)
  assert.match(root, /calendarSession\.showingActions\) \{\s*this\.calendarSession\.showingActions = false/)
  for (const [section, testWidth] of [[controls, '!this.addEventInMenu()'], [actions, 'this.addEventInMenu()']]) {
    assert.ok(section.includes(testWidth))
    assert.ok(section.includes('!this.model.isSampleMode()'))
    assert.ok(section.includes("'calendar.activity.add'"))
  }
  const title = wide.slice(wide.indexOf('  titleBar() {'), wide.indexOf('  calendarPanelHeader() {'))
  assert.match(title, /calendar\.share[\s\S]*this\.onShareSchedule\(\)/)
})

test('sample mode is indicated by an accessible eye without replacing live status messages', () => {
  assert.doesNotMatch(root, /sampleModeBanner|示例数据 · 不连接北邮教务服务/)
  assert.doesNotMatch(read('model/AppModel'), /正在展示内置示例(课表|空教室)，未连接北邮服务/)
  assert.doesNotMatch(read('model/AppModel'), /示例模式不查询真实(?:成绩|考试|课程|作业)/)
  assert.match(read('view/CourseView'), /qmplusEnabled && !this\.model\.isSampleMode\(\)/)
  assert.match(root, /!this\.model\.isSampleMode\(\) && this\.model\.releaseUpdates\.banner/)
  assert.match(indicator, /this\.model\.isSampleMode\(\)[\s\S]*?sys\.symbol\.eye/)
  assert.match(indicator, /accessibilityText\(this\.model\.text\('示例数据 · 不连接北邮教务服务'\)\)/)
  assert.match(indicator, /showToast\(/)
  for (const view of ['PlannerView', 'CourseView', 'QueryView', 'SettingsView', 'ScheduleSharingView', 'calendar/MobileTeachingCalendarView']) {
    assert.match(read('view/' + view), /SampleModeIndicator\(/, view)
  }
  assert.match(root, /sidebar\(\) \{[\s\S]*SampleModeIndicator\(\{ standalone: true \}\)/)
})
