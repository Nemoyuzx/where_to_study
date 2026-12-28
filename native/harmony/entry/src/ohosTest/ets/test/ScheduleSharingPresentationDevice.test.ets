import { describe, expect, it } from '@ohos/hypium';
import { Component, Driver, ON, Rect } from '@ohos.UiTest';
import AbilityDelegatorRegistry from '@ohos.app.ability.abilityDelegatorRegistry';

async function sharingControl(driver: Driver, id: string): Promise<Component> {
  const component: Component = await driver.waitForComponent(ON.id('schedule-sharing.' + id), 3000);
  if (!component) { throw new Error('Missing schedule sharing control ' + id); }
  return component;
}

async function sharingSelection(driver: Driver, id: string, selected: boolean): Promise<Component> {
  const component: Component = await driver.waitForComponent(ON.id('schedule-sharing.' + id).selected(selected), 3000);
  if (!component) { throw new Error('Unexpected selection state for schedule sharing control ' + id); }
  return component;
}

async function sharingScrollControl(driver: Driver, id: string): Promise<Component> {
  const scroll: Component = await sharingControl(driver, 'scroll');
  const viewport: Rect = await scroll.getBounds();
  const target: Component | null = await driver.findComponent(ON.id('schedule-sharing.' + id));
  if (target) {
    const bounds: Rect = await target.getBounds();
    const centerY: number = (bounds.top + bounds.bottom) / 2;
    if (centerY > viewport.top && centerY < viewport.bottom) { return target; }
  }
  return scroll.scrollSearch(ON.id('schedule-sharing.' + id));
}

async function openSharing(reviewDemo: boolean): Promise<Driver> {
  const delegator = AbilityDelegatorRegistry.getAbilityDelegator();
  await delegator.startAbility({ bundleName: 'com.nemoyu.wheretostudy', abilityName: 'EntryAbility',
    parameters: reviewDemo ? { 'reviewDemo': true, 'privacyConsentAcceptedForTesting': true } :
      { 'uiTestingLive': true, 'privacyConsentAcceptedForTesting': true } });
  const driver: Driver = Driver.create();
  await (await driver.waitForComponent(ON.id('navigation.calendar'), 5000)).click();
  const more: Component | null = await driver.findComponent(ON.id('calendar.more'));
  if (more) {
    expect(await driver.findComponent(ON.id('calendar.share')) === null).assertTrue();
    await more.click();
  }
  await (await driver.waitForComponent(ON.id('calendar.share'), 3000)).click();
  return driver;
}

export default function scheduleSharingPresentationDeviceTest() {
  describe('ScheduleSharingPresentationDevice', () => {
    it('the_three_sections_are_equal_width_and_follow_selection', 0, async () => {
      const driver: Driver = await openSharing(false);
      const close: Component = await sharingControl(driver, 'close');
      try {
        const share: Component = await sharingControl(driver, 'tab.export');
        const importTab: Component = await sharingControl(driver, 'tab.import');
        const friends: Component = await sharingControl(driver, 'tab.saved');
        expect(await share.getDescription() || await share.getText()).assertEqual('分享');
        expect(await importTab.getDescription() || await importTab.getText()).assertEqual('导入');
        expect(await friends.getDescription() || await friends.getText()).assertEqual('好友');
        const shareBounds: Rect = await share.getBounds();
        const importBounds: Rect = await importTab.getBounds();
        const friendsBounds: Rect = await friends.getBounds();
        const width: number = shareBounds.right - shareBounds.left;
        expect(Math.abs(importBounds.right - importBounds.left - width) <= 2).assertTrue();
        expect(Math.abs(friendsBounds.right - friendsBounds.left - width) <= 2).assertTrue();
        const inOrder: boolean = shareBounds.right < importBounds.left && importBounds.right < friendsBounds.left;
        const inReverse: boolean = friendsBounds.right < importBounds.left && importBounds.right < shareBounds.left;
        expect(inOrder || inReverse).assertTrue();
        await friends.click();
        await sharingSelection(driver, 'tab.saved', true);
        expect(await importTab.isSelected()).assertFalse();
        await importTab.click();
        expect(await (await sharingControl(driver, 'paste')).isEnabled()).assertTrue();
        expect(await (await sharingControl(driver, 'manual-input')).isEnabled()).assertTrue();
        expect(await importTab.isSelected()).assertTrue();
        expect(await friends.isSelected()).assertFalse();
      } finally {
        await close.click();
      }
    });

    it('sample_class_selection_controls_preview_and_qr', 0, async () => {
      const driver: Driver = await openSharing(true);
      const close: Component = await sharingControl(driver, 'close');
      try {
        await (await sharingControl(driver, 'scope.partial')).click();
        await (await sharingSelection(driver, 'course.0', false)).click();
        await sharingSelection(driver, 'course.0', true);
        const clear: Component = await driver.waitForComponent(ON.id('schedule-sharing.clear-selection').enabled(true), 3000);
        if (!clear) { throw new Error('Clear selection remained disabled after choosing a course'); }
        await clear.click();
        await (await sharingSelection(driver, 'course.0', false)).click();
        await (await sharingScrollControl(driver, 'generate')).click();
        expect(await (await sharingControl(driver, 'copy')).isEnabled()).assertTrue();
        await (await sharingControl(driver, 'show-qr')).click();
        const qr: Component = await sharingControl(driver, 'qr');
        const viewport: Rect = await (await sharingControl(driver, 'scroll')).getBounds();
        const deadline: number = Date.now() + 2000;
        let box: Rect = await qr.getBounds();
        while (Date.now() < deadline && (box.bottom > viewport.bottom || box.top < viewport.top ||
          Math.abs((box.right - box.left) - (box.bottom - box.top)) > 2)) {
          await driver.delayMs(80);
          box = await qr.getBounds();
        }
        expect(Math.abs((box.right - box.left) - (box.bottom - box.top)) <= 2).assertTrue();
        expect(box.top >= viewport.top && box.bottom <= viewport.bottom).assertTrue();
      } finally {
        await close.click();
      }
    });
  });

  // Run on a dedicated emulator with a configured software keyboard.
  describe('ScheduleSharingKeyboardDevice', () => {
    it('import_editor_and_preview_stay_inside_the_keyboard_viewport', 0, async () => {
      const driver: Driver = await openSharing(false);
      await (await sharingControl(driver, 'tab.import')).click();
      const initial: Rect = await (await sharingControl(driver, 'manual-input')).getBounds();
      const expanded: Rect = await (await sharingControl(driver, 'scroll')).getBounds();
      await (await sharingControl(driver, 'manual-input')).click();
      try {
        const deadline: number = Date.now() + 4000;
        let viewport: Rect = expanded;
        while (Date.now() < deadline && viewport.bottom >= expanded.bottom) {
          await driver.delayMs(100);
          viewport = await (await sharingControl(driver, 'scroll')).getBounds();
        }
        expect(viewport.bottom < expanded.bottom).assertTrue();
        const editor: Rect = await (await sharingControl(driver, 'manual-input')).getBounds();
        const preview: Rect = await (await sharingControl(driver, 'preview')).getBounds();
        expect(editor.top > viewport.top && editor.bottom <= preview.top).assertTrue();
        expect(preview.bottom <= viewport.bottom && preview.bottom > preview.top).assertTrue();
        expect(editor.bottom - editor.top >= (initial.bottom - initial.top) / 2).assertTrue();
      } finally {
        await driver.pressBack();
        await (await sharingControl(driver, 'close')).click();
      }
    });
  });
}
