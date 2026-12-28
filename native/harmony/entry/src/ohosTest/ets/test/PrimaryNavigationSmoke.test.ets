// 主导航 UI 冒烟测试，对应 iOS 端 PrimaryNavigationSmokeTests 的关键断言：
// 五个一级页面可导航、示例模式（review-demo）展示本地数据、
// 日历四视图切换与月视图展开收起。
import { describe, it, expect, beforeAll } from '@ohos/hypium';
import { Driver, ON, MatchPattern, Component, DisplayRotation, Point } from '@ohos.UiTest';
import AbilityDelegatorRegistry from '@ohos.app.ability.abilityDelegatorRegistry';
import { display } from '@kit.ArkUI';
import { PhoneNavigationLayout } from '../../../main/ets/common/DeviceState';
import { DateParts, StrictDates } from '../../../main/ets/common/StrictDates';
import { TeachingCalendarLogic } from '../../../main/ets/view/calendar/CalendarLogic';
import { QueryPageContract, QueryPageTab } from '../../../main/ets/common/QueryLogic';
import { CoursePageContract, CoursePageTab } from '../../../main/ets/common/CourseLogic';

const BUNDLE_NAME: string = 'com.nemoyu.wheretostudy';

function monthPageID(date: DateParts): string {
  return 'calendar.mobile.month-page.' + date.year.toString() + '-' +
    (date.month < 10 ? '0' : '') + date.month.toString();
}

async function launchApp(reviewDemo: boolean): Promise<void> {
  const delegator = AbilityDelegatorRegistry.getAbilityDelegator();
  await delegator.startAbility({
    bundleName: BUNDLE_NAME,
    abilityName: 'EntryAbility',
    parameters: reviewDemo ?
      { 'reviewDemo': true, 'privacyConsentAcceptedForTesting': true } :
      { 'uiTesting': true, 'privacyConsentAcceptedForTesting': true }
  });
  const driver: Driver = Driver.create();
  await driver.delayMs(4000);
}

async function launchLiveInputTest(): Promise<void> {
  const delegator = AbilityDelegatorRegistry.getAbilityDelegator();
  await delegator.startAbility({
    bundleName: BUNDLE_NAME,
    abilityName: 'EntryAbility',
    parameters: { 'uiTestingLive': true, 'privacyConsentAcceptedForTesting': true }
  });
  const driver: Driver = Driver.create();
  await driver.delayMs(4000);
}

async function findText(driver: Driver, text: string, timeoutMs: number = 5000): Promise<Component | null> {
  const deadline: number = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    try {
      const component: Component = await driver.findComponent(ON.text(text));
      return component;
    } catch (e) {
      await driver.delayMs(400);
    }
  }
  return null;
}

async function findTextPattern(
  driver: Driver, text: string, pattern: MatchPattern, timeoutMs: number = 5000
): Promise<Component | null> {
  const deadline: number = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    try {
      const component: Component = await driver.findComponent(ON.text(text, pattern));
      return component;
    } catch (e) {
      await driver.delayMs(400);
    }
  }
  return null;
}

async function findTextByScrollingDown(
  driver: Driver, text: string, attempts: number = 18
): Promise<Component | null> {
  let component: Component | null = await findText(driver, text, 600);
  if (component !== null) {
    return component;
  }
  const size: Point = await driver.getDisplaySize();
  for (let attempt: number = 0; attempt < attempts; attempt++) {
    await driver.swipe(Math.round(size.x / 2), Math.round(size.y * 0.72),
      Math.round(size.x / 2), Math.round(size.y * 0.34), 1000);
    await driver.delayMs(300);
    component = await findText(driver, text, 600);
    if (component !== null) {
      return component;
    }
  }
  return null;
}

async function phoneNavigationGeometry(driver: Driver): Promise<number[]> {
  const ids: string[] = [
    'phone_navigation', 'navigation.planner', 'navigation.calendar', 'navigation.courses', 'navigation.query',
    'navigation.settings'
  ];
  const values: number[] = [];
  for (let index: number = 0; index < ids.length; index++) {
    const component: Component = await driver.findComponent(ON.id(ids[index]));
    const bounds = await component.getBounds();
    values.push(bounds.left, bounds.top, bounds.right, bounds.bottom);
  }
  return values;
}

async function expectText(driver: Driver, text: string, message: string): Promise<void> {
  const component: Component | null = await findText(driver, text);
  expect(component !== null).assertTrue();
}

async function calendarComponent(driver: Driver, id: string): Promise<Component | null> {
  try {
    return await driver.findComponent(ON.id(id));
  } catch (e) {
    return null;
  }
}

async function expectPhoneNavigationBottomClearance(driver: Driver): Promise<void> {
  const displaySize: Point = await driver.getDisplaySize();
  const pixelsPerVp: number = display.getDefaultDisplaySync().densityPixels;
  expect(pixelsPerVp > 0).assertTrue();
  const navigationItemIDs: string[] = [
    'navigation.planner', 'navigation.calendar', 'navigation.courses', 'navigation.query', 'navigation.settings'
  ];
  for (let index: number = 0; index < navigationItemIDs.length; index++) {
    const item: Component = await driver.findComponent(ON.id(navigationItemIDs[index]));
    const bounds = await item.getBounds();
    const bottomClearanceVp: number = (displaySize.y - bounds.bottom) / pixelsPerVp;
    // 审核检查的是 OCR/交互控件而不是阴影外扩边界；允许坐标取整产生 0.5vp 误差。
    expect(bottomClearanceVp + 0.5 >= PhoneNavigationLayout.minimumBottomClearanceVp).assertTrue();
  }
}

export default function primaryNavigationSmokeTest() {
  describe('PrimaryNavigationSmoke', () => {
    it('primary_pages_are_navigable', 0, async () => {
      await launchApp(false);
      const driver: Driver = Driver.create();
      // 空教室页
      const plannerTitle: Component | null = await findText(driver, '联动查询');
      expect(plannerTitle !== null).assertTrue();
      // 教学日历
      const calendarTab: Component | null = await findText(driver, '教学日历');
      expect(calendarTab !== null).assertTrue();
      await calendarTab?.click();
      await driver.delayMs(1200);
      const todayButton: Component | null = await findText(driver, '今天');
      expect(todayButton !== null).assertTrue();
      const weekMode: Component | null = await findText(driver, '周');
      expect(weekMode !== null).assertTrue();
      // 查询是教学日历和设置之间的独立一级页面。
      const queryTab: Component = await driver.findComponent(ON.id('navigation.query'));
      expect(queryTab !== null).assertTrue();
      await queryTab.click();
      await driver.delayMs(800);
      expect(await driver.findComponent(ON.id('query.tab.shuttle')) !== null).assertTrue();
      // 设置
      const settingsTab: Component | null = await findText(driver, '设置');
      expect(settingsTab !== null).assertTrue();
      await settingsTab?.click();
      await driver.delayMs(1200);
      const accountHeader: Component | null = await findText(driver, '个人账户');
      expect(accountHeader !== null).assertTrue();
      // 回到空教室
      const plannerTab: Component | null = await findText(driver, '空教室');
      expect(plannerTab !== null).assertTrue();
      await plannerTab?.click();
      await driver.delayMs(1200);
      const plannerTitleAgain: Component | null = await findText(driver, '联动查询');
      expect(plannerTitleAgain !== null).assertTrue();
    });

    it('phone_navigation_clears_system_bottom_by_at_least_28vp', 0, async () => {
      await launchApp(false);
      const driver: Driver = Driver.create();
      await expectPhoneNavigationBottomClearance(driver);
    });

    it('settings_account_and_password_accept_touch_input', 0, async () => {
      await launchLiveInputTest();
      const driver: Driver = Driver.create();
      const settingsTab: Component | null = await findText(driver, '设置');
      expect(settingsTab !== null).assertTrue();
      await settingsTab?.click();
      await driver.delayMs(1200);

      const accountInput: Component = await driver.findComponent(ON.id('settings_account_input'));
      expect(await accountInput.isEnabled()).assertTrue();
      await accountInput.click();
      await driver.delayMs(400);
      expect(await accountInput.isFocused()).assertTrue();
      await accountInput.inputText('2026000000');
      expect(await accountInput.getText()).assertEqual('2026000000');
      await accountInput.clearText();

      const passwordInput: Component = await driver.findComponent(ON.id('settings_password_input'));
      expect(await passwordInput.isEnabled()).assertTrue();
      await passwordInput.click();
      await driver.delayMs(400);
      expect(await passwordInput.isFocused()).assertTrue();
      await passwordInput.inputText('fixture-password');
      await passwordInput.clearText();
    });

    it('review_demo_keeps_credential_fields_disabled', 0, async () => {
      await launchApp(true);
      const driver: Driver = Driver.create();
      const settingsTab: Component | null = await findText(driver, '设置');
      expect(settingsTab !== null).assertTrue();
      await settingsTab?.click();
      await driver.delayMs(1200);

      const accountInput: Component = await driver.findComponent(ON.id('settings_account_input'));
      const passwordInput: Component = await driver.findComponent(ON.id('settings_password_input'));
      expect(await accountInput.isEnabled()).assertFalse();
      expect(await passwordInput.isEnabled()).assertFalse();
    });

    it('review_demo_shows_local_data_without_account', 0, async () => {
      await launchApp(true);
      const driver: Driver = Driver.create();
      const indicator: Component = await driver.waitForComponent(ON.id('sample_mode_indicator'), 3000);
      expect(await indicator.getDescription()).assertEqual('示例数据 · 不连接北邮教务服务');
      const bounds = await indicator.getBounds();
      expect(bounds.right - bounds.left < 200).assertTrue();
      // The sample timetable is below the fold on shorter phones. Exercise the
      // real scroll surface before asserting that the course is rendered.
      const sampleCourse: Component | null = await findTextByScrollingDown(driver, '数据挖掘');
      expect(sampleCourse !== null).assertTrue();
      // 设置页本地安全说明与提醒开关
      const settingsTab: Component | null = await findText(driver, '设置');
      expect(settingsTab !== null).assertTrue();
      await settingsTab?.click();
      await driver.delayMs(1200);
      const storageNote: Component | null = await findTextByScrollingDown(
        driver, '账号和密码仅保存于本机，并由 HarmonyOS ASSET 安全存储保护。');
      expect(storageNote !== null).assertTrue();
      expect(await findTextByScrollingDown(
        driver, '每日课程摘要') !== null).assertTrue();
      const notificationToggle: Component = await driver.findComponent(
        ON.id('settings_daily_course_notification_toggle'));
      expect(notificationToggle !== null).assertTrue();
      expect(await notificationToggle.isEnabled()).assertTrue();
      await notificationToggle.click();
      await driver.delayMs(800);
      expect(await findTextByScrollingDown(driver, '提醒时间（北京时间）') !== null).assertTrue();
      const reminderTime: Component = await driver.findComponent(ON.id('settings_daily_course_notification_time'));
      expect(reminderTime !== null).assertTrue();
      expect(await reminderTime.isEnabled()).assertTrue();
      expect(await reminderTime.getText()).assertEqual('07:30');
      const simulatedMessage: Component | null = await findTextByScrollingDown(
        driver, '示例模式已模拟开启每日课程摘要，未申请通知权限');
      expect(simulatedMessage !== null).assertTrue();
    });

    it('calendar_modes_switch_and_month_expands', 0, async () => {
      await launchApp(true);
      const driver: Driver = Driver.create();
      const calendarTab: Component | null = await findText(driver, '教学日历');
      expect(calendarTab !== null).assertTrue();
      await calendarTab?.click();
      await driver.delayMs(1500);
      // 周视图标题同时包含公历周和教学周。
      const weekMetadata: Component | null = await calendarComponent(driver, 'calendar.mobile.week-metadata');
      if (weekMetadata === null) {
        const weekTitle: Component | null = await findTextPattern(driver, '公历第', MatchPattern.CONTAINS);
        expect(weekTitle !== null).assertTrue();
        const weekText: string = weekTitle !== null ? await weekTitle.getText() : '';
        expect(weekText.includes('教学周')).assertTrue();
      }
      // 日视图
      const dayMode: Component | null = await findText(driver, '日');
      expect(dayMode !== null).assertTrue();
      await dayMode?.click();
      await driver.delayMs(1200);
      const dayTitle: Component | null = await findTextPattern(
        driver, '日', MatchPattern.ENDS_WITH);
      expect(dayTitle !== null).assertTrue();
      // 月视图与展开/收起
      const monthMode: Component | null = await findText(driver, '月');
      expect(monthMode !== null).assertTrue();
      await monthMode?.click();
      await driver.delayMs(1200);
      const monthTitle: Component | null = await findTextPattern(
        driver, '月', MatchPattern.ENDS_WITH);
      expect(monthTitle !== null).assertTrue();
      const mondayHeader: Component | null = await findText(driver, '一');
      expect(mondayHeader !== null).assertTrue();
      // 动画完成后必须由目标月份的 current page 接管，不能卸载 incoming 后
      // 又露出旧 Builder 子树。向后、向前各走一次覆盖双向切换。
      const originalDate: DateParts = StrictDates.todayParts();
      const nextDate: DateParts = TeachingCalendarLogic.addMonths(
        originalDate, 1, originalDate.day);
      const size: Point = await driver.getDisplaySize();
      await driver.swipe(Math.round(size.x * 0.82), Math.round(size.y * 0.42),
        Math.round(size.x * 0.18), Math.round(size.y * 0.42), 1000);
      await driver.delayMs(700);
      expect(await driver.findComponent(ON.id(monthPageID(nextDate))) !== null).assertTrue();
      // 完整的月网格默认隐藏详情，先通过展开控件使日期摘要可见。
      const nextMonthHandle: Component | null = await calendarComponent(driver, 'calendar.mobile.month-handle.0');
      if (nextMonthHandle !== null) {
        await nextMonthHandle.click();
        await driver.delayMs(500);
      }
      expect(await driver.findComponent(ON.id('calendar.mobile.month-summary.' +
        StrictDates.formatDateParts(nextDate))) !== null).assertTrue();
      expect(await findText(driver,
        nextDate.year.toString() + '年' + nextDate.month.toString() + '月') !== null).assertTrue();
      if (nextMonthHandle !== null) {
        const detailsHandle: Component | null = await calendarComponent(driver, 'calendar.mobile.month-handle.1') ??
          await calendarComponent(driver, 'calendar.mobile.month-handle.2');
        expect(detailsHandle !== null).assertTrue();
        await detailsHandle?.click();
        await driver.delayMs(500);
      }
      await driver.swipe(Math.round(size.x * 0.18), Math.round(size.y * 0.42),
        Math.round(size.x * 0.82), Math.round(size.y * 0.42), 1000);
      await driver.delayMs(700);
      expect(await driver.findComponent(ON.id(monthPageID(originalDate))) !== null).assertTrue();
      // 短窗口直接露出选中周和详情，其余窗口保留原来的中间档位。
      const expandedHandle: Component = await driver.findComponent(
        ON.id('calendar.mobile.month-handle.0'));
      await expandedHandle.click();
      await driver.delayMs(500);
      const collapsedHandle: Component | null = await calendarComponent(driver, 'calendar.mobile.month-handle.1') ??
        await calendarComponent(driver, 'calendar.mobile.month-handle.2');
      expect(collapsedHandle !== null).assertTrue();
      await collapsedHandle?.click();
      await driver.delayMs(500);
      expect(await driver.findComponent(ON.id('calendar.mobile.month-handle.0')) !== null)
        .assertTrue();
      // 年视图
      const yearMode: Component | null = await findText(driver, '年');
      expect(yearMode !== null).assertTrue();
      await yearMode?.click();
      await driver.delayMs(1200);
      const yearHint: Component | null = await findText(driver, '颜色越深表示当天日程越多');
      expect(yearHint !== null).assertTrue();
      const januaryLabel: Component | null = await findText(driver, '1月');
      expect(januaryLabel !== null).assertTrue();
    });

    it('calendar_timeline_remains_visible_and_vertical_swipes_stay_in_the_week_after_rotation', 0, async () => {
      await launchApp(true);
      const driver: Driver = Driver.create();
      const original: DisplayRotation = await driver.getDisplayRotation();
      const today: DateParts = StrictDates.todayParts();
      const monday: DateParts = StrictDates.addDays(today, 1 - StrictDates.weekdayMonday1(today));
      const sunday: DateParts = StrictDates.addDays(monday, 6);
      const firstID: string = 'calendar.mobile.date-strip.' + StrictDates.formatDateParts(monday);
      const lastID: string = 'calendar.mobile.date-strip.' + StrictDates.formatDateParts(sunday);
      try {
        await (await driver.findComponent(ON.id('navigation.calendar'))).click();
        await driver.delayMs(600);
        const weekMode: Component | null = await findText(driver, '周');
        expect(weekMode !== null).assertTrue();
        await weekMode?.click();
        for (const rotation of [DisplayRotation.ROTATION_0, DisplayRotation.ROTATION_90]) {
          await driver.setDisplayRotation(rotation);
          await driver.delayMs(1000);
          const mobile: Component | null = await calendarComponent(driver, 'calendar.mobile.timeline-scroll');
          const timeline: Component | null = mobile ??
            await calendarComponent(driver, 'calendar.expanded.timeline-scroll');
          expect(timeline !== null).assertTrue();
          if (timeline === null) { continue; }
          const bounds = await timeline.getBounds();
          const screen: Point = await driver.getDisplaySize();
          expect(bounds.bottom > bounds.top).assertTrue();
          expect(bounds.right <= screen.x).assertTrue();
          if (mobile !== null) {
            const first: Component | null = await calendarComponent(driver, firstID);
            const last: Component | null = await calendarComponent(driver, lastID);
            expect(first !== null && last !== null).assertTrue();
            if (first !== null && last !== null) {
              const firstBounds = await first.getBounds();
              const lastBounds = await last.getBounds();
              expect(firstBounds.right <= lastBounds.left).assertTrue();
              expect(lastBounds.right <= screen.x).assertTrue();
            }
            const nav: Component | null = await calendarComponent(driver, 'phone_navigation');
            const visibleBottom: number = nav === null ? bounds.bottom : Math.min(bounds.bottom, (await nav.getBounds()).top);
            const visibleHeight: number = visibleBottom - bounds.top;
            expect(visibleHeight > 0).assertTrue();
            if (visibleHeight > 80) {
              const x: number = Math.round((bounds.left + bounds.right) / 2);
              await driver.swipe(x, Math.round(bounds.top + visibleHeight * 0.8),
                x, Math.round(bounds.top + visibleHeight * 0.25), 800);
              await driver.delayMs(350);
              expect(await calendarComponent(driver, firstID) !== null).assertTrue();
            }
          }
        }
      } finally {
        await driver.setDisplayRotation(original);
      }
    });

    it('query_page_is_a_primary_navigation_destination', 0, async () => {
      await launchApp(true);
      const driver: Driver = Driver.create();
      const queryTab: Component = await driver.findComponent(ON.id('navigation.query'));
      expect(queryTab !== null).assertTrue();
      await queryTab.click();
      await driver.delayMs(500);
      expect(await driver.findComponent(ON.id('query.tab.shuttle')) !== null).assertTrue();
      const eventsTab: Component = await driver.findComponent(ON.id('query.tab.events'));
      expect(eventsTab !== null).assertTrue();
      await eventsTab.click();
      await driver.delayMs(300);
      expect(await driver.findComponent(ON.id('query.events.show_ended')) !== null).assertTrue();
      expect(await driver.findComponent(ON.id('phone_navigation')) !== null).assertTrue();
      const settingsTab: Component = await driver.findComponent(ON.id('navigation.settings'));
      await settingsTab.click();
      await driver.delayMs(500);
      expect(await findText(driver, '个人账户') !== null).assertTrue();
      // 设置（包含语言）会卸载查询页；回到查询时仍停在原“重要事件”栏目，
      // 不能因新 QueryView 实例的默认 Shuttle tab 误发另一份公开请求。
      await (await driver.findComponent(ON.id('navigation.query'))).click();
      await driver.delayMs(500);
      expect(await (await driver.findComponent(ON.id('query.tab.events'))).isSelected()).assertTrue();
      expect(await driver.findComponent(ON.id('query.events.show_ended')) !== null).assertTrue();
    });

    it('courses_are_primary_with_private_grade_exam_assignment_tabs', 0, async () => {
      await launchApp(true);
      const driver: Driver = Driver.create();
      const courses: Component = await driver.findComponent(ON.id('navigation.courses'));
      expect(courses !== null).assertTrue();
      await courses.click();
      await driver.delayMs(500);
      const selector: Component = await driver.findComponent(ON.id('courses.tab_picker'));
      expect(selector !== null).assertTrue();
      for (const tab of CoursePageContract.tabs) {
        const item: Component = await driver.findComponent(ON.id(CoursePageContract.accessibilityID(tab)));
        expect(item !== null).assertTrue();
        const description: string = await item.getDescription();
        expect(description.length > 0 ? description : await item.getText()).assertEqual(CoursePageContract.title(tab));
      }
      expect(await (await driver.findComponent(ON.id(CoursePageContract.accessibilityID(CoursePageTab.current))))
        .isSelected()).assertTrue();
      await (await driver.findComponent(ON.id(CoursePageContract.accessibilityID(CoursePageTab.grades)))).click();
      await driver.delayMs(300);
      expect(await (await driver.findComponent(ON.id(CoursePageContract.accessibilityID(CoursePageTab.grades))))
        .isSelected()).assertTrue();
      await (await driver.findComponent(ON.id('navigation.query'))).click();
      await driver.delayMs(300);
      expect(await driver.findComponent(ON.id('query.tab.shuttle')) !== null).assertTrue();
      expect(await driver.findComponent(ON.id('query.tab.events')) !== null).assertTrue();
      await (await driver.findComponent(ON.id('navigation.courses'))).click();
      await driver.delayMs(300);
      expect(await (await driver.findComponent(ON.id(CoursePageContract.accessibilityID(CoursePageTab.grades))))
        .isSelected()).assertTrue();
    });

    it('query_tabs_stay_in_one_fixed_row_and_expose_selected_accessibility_state', 0, async () => {
      await launchApp(true);
      const driver: Driver = Driver.create();
      await (await driver.findComponent(ON.id('navigation.query'))).click();
      await driver.delayMs(500);
      const selector: Component = await driver.findComponent(ON.id('query.tab_picker'));
      const selectorBounds = await selector.getBounds();
      const first: Component = await driver.findComponent(ON.id('query.tab.shuttle'));
      const firstBounds = await first.getBounds();
      for (const tab of QueryPageContract.tabs) {
        const item: Component = await driver.findComponent(ON.id(QueryPageContract.tabAccessibilityID(tab)));
        const bounds = await item.getBounds();
        expect(bounds.left >= selectorBounds.left && bounds.right <= selectorBounds.right).assertTrue();
        expect(Math.abs(bounds.top - firstBounds.top) <= 1).assertTrue();
        expect(Math.abs((bounds.right - bounds.left) -
          (firstBounds.right - firstBounds.left)) <= 2).assertTrue();
        // UiTest exposes accessibilityText as node text on some SDK builds.
        const description: string = await item.getDescription();
        const accessibleLabel: string = description.length > 0 ? description : await item.getText();
        expect(accessibleLabel).assertEqual(QueryPageContract.tabTitle(tab));
        expect(await item.isSelected()).assertEqual(tab === QueryPageTab.shuttle);
      }
      const middle: number = Math.round((selectorBounds.top + selectorBounds.bottom) / 2);
      await driver.swipe(Math.round(selectorBounds.right - 8), middle,
        Math.round(selectorBounds.left + 8), middle, 800);
      const afterSwipe = await (await driver.findComponent(ON.id('query.tab.shuttle'))).getBounds();
      expect(afterSwipe.left).assertEqual(firstBounds.left);
      expect(afterSwipe.right).assertEqual(firstBounds.right);
      for (const tab of QueryPageContract.tabs) {
        await (await driver.findComponent(ON.id(QueryPageContract.tabAccessibilityID(tab)))).click();
        await driver.delayMs(200);
        expect(await (await driver.findComponent(ON.id(QueryPageContract.tabAccessibilityID(tab)))).isSelected())
          .assertTrue();
      }
    });

    it('language_setting_updates_static_ui_without_relaunch', 0, async () => {
      await launchApp(false);
      const driver: Driver = Driver.create();
      const settingsTab: Component | null = await findText(driver, '设置');
      expect(settingsTab !== null).assertTrue();
      await settingsTab?.click();
      await driver.delayMs(800);
      // ArkUI Scroll 会虚拟化屏幕外卡片，跨屏 isBefore 选择器会把正确布局
      // 误判为缺失；静态顺序由宿主契约测试覆盖，设备侧专注真实滚动和切换。
      const systemLanguage: Component | null = await findTextByScrollingDown(driver, '跟随系统');
      expect(systemLanguage !== null).assertTrue();
      const originalNavigationGeometry: string = (await phoneNavigationGeometry(driver)).join(',');
      await systemLanguage?.click();
      await driver.delayMs(500);
      const english: Component | null = await findText(driver, 'English');
      expect(english !== null).assertTrue();
      await english?.click();
      await driver.delayMs(800);
      const language: Component | null = await findText(driver, 'Language');
      expect(language !== null).assertTrue();
      const englishNavigation: Component | null = await findText(driver, 'Empty Rooms');
      expect(englishNavigation !== null).assertTrue();
      expect((await phoneNavigationGeometry(driver)).join(','))
        .assertEqual(originalNavigationGeometry);

      // 从语言卡片只向下滚动，依次验证 About、Local Data，覆盖真实
      // 虚拟化 Scroll 中的卡片顺序。
      expect(await findTextByScrollingDown(driver, 'About') !== null).assertTrue();
      expect(await driver.findComponent(ON.id('settings.app_filing')) !== null).assertTrue();
      expect(await findText(driver, 'App filing: 琼ICP备2026012322号-2A') !== null).assertTrue();
      expect(await findTextByScrollingDown(driver, 'Local Data') !== null).assertTrue();
    });
  });
}
