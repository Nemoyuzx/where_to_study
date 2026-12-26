import { describe, expect, it } from '@ohos/hypium';
import { CalendarCourseSelection, CalendarSelectionEntry, CalendarSelectionKind } from '../main/ets/common/CalendarCourseSelection';
import { PersonalActivity, PersonalActivityDraft, PersonalActivityValidation } from '../main/ets/common/PersonalActivity';
import { DateParts } from '../main/ets/common/StrictDates';
import { PersonalActivityStorage, PersonalActivityStore } from '../main/ets/store/PersonalActivityStore';
import { CalendarTimelineDay } from '../main/ets/view/calendar/CalendarLogic';
import { MobileCalendarTimelineLayout } from '../main/ets/view/calendar/MobileCalendarTimelineView';

class ActivityTestStorage implements PersonalActivityStorage {
  text: string | null = null;
  failWrite: boolean = false;

  async read(): Promise<string | null> { return this.text; }
  async write(value: string): Promise<void> {
    if (this.failWrite) { throw new Error('failed write'); }
    this.text = value;
  }
  async clear(): Promise<void> { this.text = null; }
}

function validationError(draft: PersonalActivityDraft): string {
  try {
    PersonalActivityValidation.normalize(draft);
  } catch (e) {
    return (e as Error).message;
  }
  return '';
}

export default function personalActivityTest(): void {
  describe('PersonalActivity', () => {
    const date: DateParts = new DateParts(2028, 2, 29);
    const original: PersonalActivityDraft = new PersonalActivityDraft(' 私人活动 ', '2028-02-29', false, '06:30', '07:01',
      ' 科研楼 ', ' 仅自己可见 ');
    const id: string = 'b'.repeat(32);
    it('validates Shanghai civil dates and same-day times', 0, () => {
      expect(PersonalActivityValidation.date('2028-02-29')?.day).assertEqual(29);
      expect(PersonalActivityValidation.date('2027-02-29') === null).assertTrue();
      expect(PersonalActivityValidation.date('1999-12-31') === null).assertTrue();
      expect(PersonalActivityValidation.date('2100-01-01') === null).assertTrue();
      expect(PersonalActivityValidation.minute('00:00')).assertEqual(0);
      expect(PersonalActivityValidation.minute('23:59')).assertEqual(1439);
      expect(PersonalActivityValidation.minute('24:00') === null).assertTrue();
      expect(PersonalActivityValidation.minute('09:00\n') === null).assertTrue();
      expect(validationError(new PersonalActivityDraft('a', original.date, false, '7:00', '07:01', '', '')))
        .assertEqual('请检查活动时间');
      expect(validationError(new PersonalActivityDraft('a', original.date, false, '07:00', '07:00', '', '')))
        .assertEqual('结束时间须晚于开始时间');
      expect(validationError(new PersonalActivityDraft(' ', original.date, true, '', '', '', '')))
        .assertEqual('请输入活动名称');
      expect(validationError(new PersonalActivityDraft('a', original.date, false, '23:59', '00:00', '', '')))
        .assertEqual('结束时间须晚于开始时间');
    });

    it('limits each field by Unicode code points and drops unused all-day times', 0, () => {
      const emoji: string = '🙂';
      const accepted: PersonalActivityDraft = PersonalActivityValidation.normalize(new PersonalActivityDraft(
        emoji.repeat(80), original.date, true, 'invalid', '09:01', emoji.repeat(120), emoji.repeat(500)));
      expect(accepted.title.length).assertEqual(160);
      expect(accepted.start).assertEqual('');
      expect(accepted.end).assertEqual('');
      expect(validationError(new PersonalActivityDraft(emoji.repeat(81), original.date, true, '', '', '', '')))
        .assertEqual('活动内容过长');
      expect(validationError(new PersonalActivityDraft('a', original.date, true, '', '', emoji.repeat(121), '')))
        .assertEqual('活动内容过长');
      expect(validationError(new PersonalActivityDraft('a', original.date, true, '', '', '', emoji.repeat(501))))
        .assertEqual('活动内容过长');
    });

    it('persists additions and edits, then removes and clears local activities', 0, async () => {
      const storage: ActivityTestStorage = new ActivityTestStorage();
      const store: PersonalActivityStore = new PersonalActivityStore(storage, () => id);
      const saved: PersonalActivity = await store.save(null, original);
      expect(saved.id).assertEqual(id);
      expect(saved.title).assertEqual('私人活动');
      expect(saved.location).assertEqual('科研楼');
      const restarted: PersonalActivityStore = new PersonalActivityStore(storage);
      await restarted.load();
      expect(restarted.on(date)[0].notes).assertEqual('仅自己可见');
      const movedDate: DateParts = new DateParts(2028, 3, 1);
      await restarted.save(saved.id, new PersonalActivityDraft('Moved', '2028-03-01', true, '', '', '', ''));
      expect(restarted.on(date).length).assertEqual(0);
      expect(restarted.on(movedDate)[0].id).assertEqual(saved.id);
      await restarted.remove(saved.id);
      expect(restarted.on(movedDate).length).assertEqual(0);
      await store.clear();
      expect(storage.text === null).assertTrue();
      expect(store.on(date).length).assertEqual(0);
    });

    it('serializes writes with clearing and preserves data after a write failure', 0, async () => {
      const storage: ActivityTestStorage = new ActivityTestStorage();
      const store: PersonalActivityStore = new PersonalActivityStore(storage, () => id);
      const save: Promise<PersonalActivity> = store.save(null, original);
      const clear: Promise<void> = store.clear();
      await save;
      await clear;
      expect(storage.text === null).assertTrue();
      expect(store.on(date).length).assertEqual(0);
      await store.save(null, original);
      storage.failWrite = true;
      try {
        await store.remove(id);
      } catch (e) {
        expect((e as Error).message).assertEqual('failed write');
      }
      expect(store.on(date)[0].title).assertEqual('私人活动');
      storage.failWrite = false;
      await store.remove(id);
      expect(store.on(date).length).assertEqual(0);
    });

    it('shares text alone with title, date and time plus any mixed selection', 0, () => {
      const activity: PersonalActivity = new PersonalActivity(id, original);
      const selection: CalendarCourseSelection = new CalendarCourseSelection();
      selection.toggleEntry(null, CalendarCourseSelection.fromActivity(activity, 'All day'));
      selection.toggleEntry(null, new CalendarSelectionEntry('custom.1', CalendarSelectionKind.custom,
        'Submission', original.date, '09:00'));
      const payload = selection.preview(null, 'Selected', (): string => 'Deadline', 'No time');
      expect(payload?.document === null).assertTrue();
      expect(payload?.count).assertEqual(2);
      expect(payload?.text.includes('2028-02-29 06:30–07:01 · 私人活动')).assertTrue();
      expect(payload?.text.includes('09:00 · Deadline · Submission')).assertTrue();
      expect(payload?.text.includes('科研楼')).assertFalse();
      expect(payload?.text.includes('仅自己可见')).assertFalse();
    });

    it('adds footer space for short cards at midnight without shifting their time', 0, () => {
      const early: PersonalActivity = new PersonalActivity(id, new PersonalActivityDraft(
        'First', original.date, false, '23:38', '23:39', '', ''));
      const late: PersonalActivity = new PersonalActivity('c'.repeat(32), new PersonalActivityDraft(
        'Last', original.date, false, '23:58', '23:59', '', ''));
      const day: CalendarTimelineDay = new CalendarTimelineDay(date, [], [], [], [early, late]);
      expect(day.activityTracks).assertEqual(1);
      expect(MobileCalendarTimelineLayout.activityFooterHeight([day], 1440, 64)).assertEqual(19);
      expect(MobileCalendarTimelineLayout.activityFooterHeight([day], 1440, 72)).assertEqual(19);
      expect(MobileCalendarTimelineLayout.activityFooterHeight([day], 1500, 72)).assertEqual(0);
    });

    it('extends the timeline for timed activities and projects overlaps into separate tracks', 0, () => {
      const first: PersonalActivity = new PersonalActivity(id, original);
      const second: PersonalActivity = new PersonalActivity('c'.repeat(32), new PersonalActivityDraft(
        'Overlap', original.date, false, '06:45', '23:59', '', ''));
      const allDay: PersonalActivity = new PersonalActivity('d'.repeat(32), new PersonalActivityDraft(
        'All day', original.date, true, '', '', '', ''));
      const day: CalendarTimelineDay = new CalendarTimelineDay(date, [], [], [], [second, first, allDay]);
      expect(day.timedActivities.length).assertEqual(2);
      expect(day.timedActivities[0].activity.id).assertEqual(id);
      expect(day.activityTracks).assertEqual(2);
      expect(day.activityLaneNeeded).assertFalse();
      expect(MobileCalendarTimelineLayout.timeBounds([day])[0]).assertEqual(360);
      expect(MobileCalendarTimelineLayout.timeBounds([day])[1]).assertEqual(1440);
    });
  });
}
