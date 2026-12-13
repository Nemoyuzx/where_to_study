import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { transformSync } from 'esbuild';

const sourceRoot = new URL('../entry/src/main/ets/', import.meta.url);
const read = (path) => readFileSync(new URL(path, sourceRoot), 'utf8').replaceAll('\r\n', '\n');
const courseView = read('view/CourseView.ets');
const queryView = read('view/QueryView.ets');
const courseLogic = read('common/CourseLogic.ets');
const queryLogic = read('common/QueryLogic.ets');

function method(source, name) {
  const declaration = new RegExp(`^  (?:private )?${name}\\(`, 'm').exec(source);
  assert.ok(declaration, name);
  const end = source.indexOf('\n  }', declaration.index);
  assert.ok(end > declaration.index, name);
  return source.slice(declaration.index, end + '\n  }'.length);
}

function load(code, names, dependencies = {}) {
  const factory = transformSync(`${code}\nreturn { ${names.join(', ')} };`, { loader: 'ts' }).code;
  return new Function(...Object.keys(dependencies), factory)(...Object.values(dependencies));
}

const courseTabs = courseLogic.match(/export enum CoursePageTab \{[^}]*\}/)[0];
const queryTabs = queryLogic.match(/export enum QueryPageTab \{[^}]*\}/)[0];
const eventFilters = queryLogic.match(/export enum ImportantEventFilter \{[^}]*\}/)[0];
const { CoursePageTab, QueryPageTab, ImportantEventFilter } = load(
  `${courseTabs}\n${queryTabs}\n${eventFilters}`.replaceAll('export ', ''),
  ['CoursePageTab', 'QueryPageTab', 'ImportantEventFilter']);

test('measured English labels stay visible when they fit without icons', () => {
  for (const [prefix, viewSource, pageTab, label, pickerWidth] of [
    ['Course', courseView, CoursePageTab, 'Assignments', 386],
    ['Query', queryView, QueryPageTab, 'Service Hours', 335]
  ]) {
    const contractName = `${prefix}PageContract`;
    const styleName = `${prefix}TabStyle`;
    const domain = prefix === 'Course' ? courseLogic : queryLogic;
    const contract = domain.match(new RegExp(`export class ${contractName} \\{[\\s\\S]+?\\n\\}`))[0]
      .replace('export class', 'class');
    const styles = viewSource.match(new RegExp(`enum ${styleName} \\{[^}]+\\}`))[0];
    const spec = load(`${contract}\n${styles}\nclass TabHarness { ${method(viewSource, 'tabStyle')} }`,
      ['TabHarness', styleName], { [`${prefix}PageTab`]: pageTab, ImportantEventFilter, FontWeight: { Bold: 700 } });
    const view = new spec.TabHarness();
    view.tabTitle = () => label;
    view.compactTabs = () => true;
    view.getUIContext = () => ({
      getMeasureUtils: () => ({ measureText: ({ textContent, fontSize }) => textContent.length * parseFloat(fontSize) / 2 }),
      px2vp: (width) => width
    });
    view.tabPickerWidth = pickerWidth;
    view.contentFontScale = 1;
    assert.equal(view.tabStyle(), spec[styleName].textOnly);
    view.tabPickerWidth = 600;
    assert.equal(view.tabStyle(), spec[styleName].iconsAndText);
    view.tabPickerWidth = 300;
    view.contentFontScale = 1.6;
    assert.equal(view.tabStyle(), spec[styleName].iconsOnly);
  }
});

test('course navigation keeps the previous scroll owner through rapid taps and detail drill-down', () => {
  const selectedMethods = ['selectedTab', 'selectTab', 'scrollOwner', 'scrollOffset', 'saveScroll',
    'openCourse', 'closeCourse', 'openAssignmentsTab'];
  const courseSession = read('view/CourseSession.ets');
  const sessionSource = courseSession.slice(courseSession.indexOf('export class'))
    .replace('export class', 'class').replaceAll('@Trace ', '');
  const { CourseHarness, CourseSession } = load(`${sessionSource}\nclass CourseHarness {\n${
    selectedMethods.map((name) => method(courseView, name)).join('\n')}\n}`, ['CourseHarness', 'CourseSession'],
  { CoursePageTab });
  const view = new CourseHarness();
  view.session = new CourseSession();
  view.session.scrollOffsets.set(CoursePageTab.grades, 170);
  view.session.assignmentSearchText = 'network';
  view.session.visibleAssignmentQueryCount = 100;
  view.mountedScrollOwner = CoursePageTab.current;
  view.scrollControllers = new Map([[CoursePageTab.current, { currentOffset: () => ({ yOffset: 82 }) }]]);
  let currentLoads = 0;
  view.model = { loadCloudCourseDirectory: () => { currentLoads++; } };

  view.selectTab(CoursePageTab.grades);
  assert.equal(view.selectedTab(), CoursePageTab.grades);
  view.selectTab(CoursePageTab.exams);
  assert.equal(view.selectedTab(), CoursePageTab.exams);
  assert.equal(view.scrollOffset(CoursePageTab.grades), 170);
  assert.equal(view.scrollOffset(CoursePageTab.current), 82);
  view.selectTab(CoursePageTab.current);
  assert.equal(currentLoads, 1);
  view.openCourse('ucloud', 'course-1');
  assert.equal(view.scrollOwner(), 'detail');
  assert.equal(view.scrollOffset('detail'), 0);
  view.openAssignmentsTab();
  assert.equal(view.scrollOwner(), CoursePageTab.assignments);
  assert.equal(view.session.assignmentSearchText, 'network');
  assert.equal(view.session.visibleAssignmentQueryCount, 100);
  assert.match(courseView, /ForEach\(\[this\.scrollOwner\(\)\]/);
  assert.match(courseView, /\.initialOffset\(\{ xOffset: 0, yOffset: this\.scrollOffset\(owner\) \}\)/);
});

test('query navigation keeps shuttle and services offsets separate and discards stale tab callbacks', () => {
  const selectedMethods = ['selectedTab', 'selectTab', 'saveCurrentTabScroll', 'regularScroller', 'aboutToDisappear'];
  const { QueryHarness } = load(`class QueryHarness {\n${
    selectedMethods.map((name) => method(queryView, name)).join('\n')}\n}`, ['QueryHarness'], { QueryPageTab });
  const view = new QueryHarness();
  const offsets = new Map([[QueryPageTab.services, 340]]);
  let detachCalls = 0;
  view.session = {
    regularScrollOffsets: offsets, selectedTabRawValue: QueryPageTab.shuttle,
    eventFirstVisibleIndex: 12, detachView: () => { detachCalls++; }
  };
  view.tabMotionGeneration = 0;
  view.mountedRegularTab = QueryPageTab.shuttle;
  view.shuttleScroller = { currentOffset: () => ({ yOffset: 105 }) };
  view.servicesScroller = { currentOffset: () => ({ yOffset: 0 }) };

  view.selectTab(QueryPageTab.services);
  view.selectTab(QueryPageTab.events);
  assert.equal(view.selectedTab(), QueryPageTab.events);
  assert.equal(offsets.get(QueryPageTab.shuttle), 105);
  assert.equal(offsets.get(QueryPageTab.services), 340);
  assert.equal(view.session.eventFirstVisibleIndex, 12);
  view.aboutToDisappear();
  assert.equal(detachCalls, 1);
  assert.equal(view.tabMotionGeneration, 3);
  assert.match(queryView, /\.initialOffset\(\{ xOffset: 0, yOffset: this\.session\.regularScrollOffsets\.get\(tab\)/);
});

test('the event form scrolls with its results and consumes one list index before pagination', () => {
  const list = method(queryView, 'eventsContent');
  assert.match(list, /List\(\{[^}]+initialIndex:[^}]+\}\) \{\s*ListItem\(\) \{ this\.eventFilters\(\) \}/);
  assert.match(list, /this\.eventRow\(item\)/);
  assert.match(list, /\.contentEndOffset\(this\.contentBottomInset\(\)\)/);
  assert.match(list, /this\.session\.eventFirstVisibleIndex = Math\.min\(start, eventCount\)/);
  const { ImportantEventQueryLogic } = load(queryLogic
    .slice(queryLogic.indexOf('export class ImportantEventQueryLogic'))
    .replace('export class', 'class'), ['ImportantEventQueryLogic']);
  const { QueryHarness } = load(`class QueryHarness { ${method(queryView, 'appendEventPage')} }`, ['QueryHarness'],
    { ImportantEventQueryLogic });
  const view = new QueryHarness();
  view.session = { requestedVisibleEventCount: ImportantEventQueryLogic.initialRequestedCount() };
  view.filteredEvents = () => Array(65);
  const threshold = view.session.requestedVisibleEventCount - ImportantEventQueryLogic.preloadThreshold;
  view.appendEventPage(threshold);
  assert.equal(view.session.requestedVisibleEventCount, 20);
  view.appendEventPage(threshold + 1);
  assert.equal(view.session.requestedVisibleEventCount, 40);
});

test('service form filters use query-owned presentation state and narrow cards keep status below names', () => {
  const serviceView = read('view/CampusServicesView.ets');
  const querySession = read('view/QuerySession.ets');
  assert.match(querySession, /readonly serviceFilters: CampusServiceFilters = new CampusServiceFilters\(\)/);
  assert.match(queryView, /CampusServicesView\(\{ session: this\.session\.campusServices, filters: this\.session\.serviceFilters \}\)/);
  for (const field of ['campus', 'category', 'search', 'onlyOpen', 'customDate']) {
    assert.match(serviceView, new RegExp(`this\\.filters\\.${field}\\s*=`));
  }
  assert.doesNotMatch(method(serviceView, 'aboutToAppear'), /filters\.[\w]+\s*=/);
  assert.match(method(serviceView, 'serviceCard'), /if \(this\.panelWidth < 360\) \{ this\.serviceStatus/);
});
