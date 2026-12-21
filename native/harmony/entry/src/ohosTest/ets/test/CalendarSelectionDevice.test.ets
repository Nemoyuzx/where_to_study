import { describe, expect, it } from '@ohos/hypium';
import { Driver, ON, Component, DisplayRotation } from '@ohos.UiTest';
import AbilityDelegatorRegistry from '@ohos.app.ability.abilityDelegatorRegistry';
import { DateParts, StrictDates } from '../../../main/ets/common/StrictDates';

async function required(driver: Driver, id: string): Promise<Component> {
  const component: Component = await driver.waitForComponent(ON.id(id), 5000);
  if (!component) { throw new Error('Missing calendar selection control ' + id); }
  return component;
}

function courseSummaryID(date: DateParts): string {
  return 'calendar.selection.summary.' + StrictDates.formatDateParts(date) + '.sample-data-mining';
}

export default function calendarSelectionDeviceTest() {
  describe('CalendarSelectionDevice', () => {
    it('selects_occurrences_across_week_pages_and_keeps_selection_when_preview_closes', 0, async () => {
      await AbilityDelegatorRegistry.getAbilityDelegator().startAbility({ bundleName: 'com.nemoyu.wheretostudy',
        abilityName: 'EntryAbility', parameters: { 'reviewDemo': true, 'privacyConsentAcceptedForTesting': true } });
      const driver: Driver = Driver.create();
      await (await required(driver, 'navigation.calendar')).click();
      const today: DateParts = StrictDates.todayParts();
      await (await required(driver, courseSummaryID(today))).longClick();
      expect(await (await required(driver, 'calendar.selection.count')).getText()).assertEqual('已选 1 项');
      const next: Component = await driver.waitForComponent(ON.text('›'), 5000);
      if (!next) { throw new Error('Missing next calendar period'); }
      await next.click();
      const nextWeek: DateParts = StrictDates.addDays(today, 7);
      // The incoming animation also renders the next week's rows, but they
      // deliberately cannot consume selection until the current page commits.
      await required(driver, 'calendar.mobile.current-page.周.' + StrictDates.formatDateParts(nextWeek));
      const nextOccurrence: Component = await required(driver, courseSummaryID(nextWeek));
      expect(await nextOccurrence.isSelected()).assertFalse();
      await nextOccurrence.click();
      expect(await (await required(driver, 'calendar.selection.count')).getText()).assertEqual('已选 2 项');
      const rotation: DisplayRotation = await driver.getDisplayRotation();
      try {
        await driver.setDisplayRotation(DisplayRotation.ROTATION_90);
        await driver.delayMs(900);
        expect(await (await required(driver, 'calendar.selection.count')).getText()).assertEqual('已选 2 项');
      } finally {
        await driver.setDisplayRotation(rotation);
        await driver.delayMs(900);
      }
      await (await required(driver, 'calendar.selection.share')).click();
      expect(await driver.waitForComponent(ON.text('上课周：1'), 5000) !== null).assertTrue();
      expect(await driver.waitForComponent(ON.text('上课周：2'), 5000) !== null).assertTrue();
      await (await required(driver, 'schedule-sharing.edit')).click();
      expect(await (await required(driver, 'calendar.selection.count')).getText()).assertEqual('已选 2 项');
      await (await required(driver, 'calendar.selection.cancel')).click();
      expect(await driver.findComponent(ON.id('calendar.selection.count'))).assertNull();
    });
  });
}
