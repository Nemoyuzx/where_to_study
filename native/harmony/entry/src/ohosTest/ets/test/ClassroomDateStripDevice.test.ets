import { describe, expect, it } from '@ohos/hypium';
import { Driver, ON, Component, Rect } from '@ohos.UiTest';
import AbilityDelegatorRegistry from '@ohos.app.ability.abilityDelegatorRegistry';
import { StrictDates } from '../../../main/ets/common/StrictDates';
import { ClassroomForecastCalendar } from '../../../main/ets/net/CampusPublicClient';

async function dateTarget(driver: Driver, id: string): Promise<Component> {
  const target: Component = await driver.waitForComponent(ON.id(id), 6000);
  if (!target) { throw new Error('Missing classroom date target ' + id); }
  return target;
}

export default function classroomDateStripDeviceTest() {
  // The live date strip intentionally appears only during an eligible teaching
  // period. Run this device test only on an isolated eligible-date simulator.
  const parameters = AbilityDelegatorRegistry.getArguments().parameters;
  if (parameters['-s runClassroomWeekdayLayout'] !== 'true') { return; }
  describe('ClassroomDateStripDevice', () => {
    it('fits_all_current_dates_and_can_select_the_last_without_swiping', 0, async () => {
      await AbilityDelegatorRegistry.getAbilityDelegator().startAbility({ bundleName: 'com.nemoyu.wheretostudy',
        abilityName: 'EntryAbility', parameters: { 'uiTestingLive': true, 'privacyConsentAcceptedForTesting': true } });
      const driver: Driver = Driver.create();
      const expected: string[] = ClassroomForecastCalendar.dates(StrictDates.todayParts());
      if (expected.length < 2) { throw new Error('This date does not expose classroom forecasts; use an eligible teaching day.'); }
      const strip: Component = await dateTarget(driver, 'planner.classrooms.date');
      const viewport: Rect = await strip.getBounds();
      const rowTops: Set<number> = new Set<number>();
      for (const date of expected) {
        const item: Component = await dateTarget(driver, 'planner.date.' + date);
        const bounds: Rect = await item.getBounds();
        expect(bounds.left >= viewport.left && bounds.right <= viewport.right &&
          bounds.top >= viewport.top && bounds.bottom <= viewport.bottom &&
          bounds.right > bounds.left && bounds.bottom > bounds.top).assertTrue();
        expect(await item.isEnabled()).assertTrue();
        expect((await item.getDescription()).length > 0).assertTrue();
        if (parameters['-s requireCompactChineseWeekdays'] === 'true' && date !== expected[0]) {
          expect((await item.getText()).length).assertEqual(1);
          const description: string = await item.getDescription();
          expect(description.startsWith('周') || description.startsWith('週')).assertTrue();
        }
        rowTops.add(bounds.top);
      }
      if (parameters['-s requireSingleWeekdayRow'] === 'true') { expect(rowTops.size).assertEqual(1); }
      if (parameters['-s requireMultipleWeekdayRows'] === 'true') { expect(rowTops.size > 1).assertTrue(); }
      const lastID: string = 'planner.date.' + expected[expected.length - 1];
      await (await dateTarget(driver, lastID)).click();
      expect(await driver.waitForComponent(ON.id(lastID).selected(true), 6000) !== null).assertTrue();
      expect(await (await dateTarget(driver, 'planner.date.' + expected[0])).isSelected()).assertFalse();
    });
    it('weather_chevron_is_centered_and_the_whole_header_toggles_without_shifting', 0, async () => {
      await AbilityDelegatorRegistry.getAbilityDelegator().startAbility({ bundleName: 'com.nemoyu.wheretostudy',
        abilityName: 'EntryAbility', parameters: { 'uiTestingLive': true, 'privacyConsentAcceptedForTesting': true } });
      const driver: Driver = Driver.create();
      const headerID: string = 'planner.weather.toggle';
      const iconID: string = 'planner.weather.chevron';
      const header: Component = await dateTarget(driver, headerID);
      if (await header.isSelected()) { await header.click(); }
      const frame: Rect = await (await dateTarget(driver, headerID)).getBounds();
      const icon: Rect = await (await dateTarget(driver, iconID)).getBounds();
      const y: number = Math.round((frame.top + frame.bottom) / 2);
      expect(icon.left > (frame.left + frame.right) / 2 && icon.right < frame.right).assertTrue();
      expect(icon.bottom > icon.top && icon.right > icon.left).assertTrue();
      expect(Math.abs(icon.top + icon.bottom - frame.top - frame.bottom) <= 2).assertTrue();
      for (const x of [Math.round((icon.left + icon.right) / 2), frame.left + 5, frame.right - 5,
        Math.round((frame.left + frame.right) / 2)]) {
        const before: boolean = await (await dateTarget(driver, headerID)).isSelected();
        await driver.click(x, y);
        const changed: Component = await driver.waitForComponent(ON.id(headerID).selected(!before), 3000);
        expect(changed !== null).assertTrue();
        await driver.delayMs(250);
        const after: Rect = await (await dateTarget(driver, iconID)).getBounds();
        expect(Math.abs(icon.left - after.left) <= 1 && Math.abs(icon.right - after.right) <= 1 &&
          Math.abs(icon.top - after.top) <= 1 && Math.abs(icon.bottom - after.bottom) <= 1).assertTrue();
        const details: Component = await driver.findComponent(ON.id('planner.weather.details'));
        expect(details !== null).assertEqual(!before);
      }
    });

    it('retains_expanded_weather_and_scroll_offset_during_weekday_revisits', 0, async () => {
      await AbilityDelegatorRegistry.getAbilityDelegator().startAbility({ bundleName: 'com.nemoyu.wheretostudy',
        abilityName: 'EntryAbility', parameters: { 'uiTestingLive': true, 'privacyConsentAcceptedForTesting': true } });
      const driver: Driver = Driver.create();
      const expected: string[] = ClassroomForecastCalendar.dates(StrictDates.todayParts());
      if (expected.length < 3) { throw new Error('Use an eligible teaching date with at least two forecasts.'); }
      const weather: Component = await dateTarget(driver, 'planner.weather.toggle');
      if (!await weather.isSelected()) { await weather.click(); }
      const details: Component = await dateTarget(driver, 'planner.weather.details');
      expect((await details.getBounds()).bottom > (await details.getBounds()).top).assertTrue();
      const strip: Component = await dateTarget(driver, 'planner.classrooms.date');
      const before: Rect = await strip.getBounds();
      for (const date of [expected[1], expected[2], expected[1], expected[0]]) {
        const id: string = 'planner.date.' + date;
        await (await dateTarget(driver, id)).click();
        expect(await driver.waitForComponent(ON.id(id).selected(true), 6000) !== null).assertTrue();
        expect(await (await dateTarget(driver, 'planner.weather.toggle')).isSelected()).assertTrue();
        const expanded: Rect = await (await dateTarget(driver, 'planner.weather.details')).getBounds();
        expect(expanded.bottom > expanded.top).assertTrue();
        const current: Rect = await (await dateTarget(driver, 'planner.classrooms.date')).getBounds();
        expect(Math.abs(current.top - before.top) <= 3).assertTrue();
      }
    });
  });
}
