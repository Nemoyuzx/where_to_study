import { describe, expect, it } from '@ohos/hypium';
import { Course, ScheduleSnapshot } from '../main/ets/common/Models';
import { DateParts } from '../main/ets/common/StrictDates';
import { ScheduleShareCodec, ScheduleShareDocument, ScheduleShareError, ScheduleShareErrorCode } from '../main/ets/common/ScheduleShare';
import { SharedScheduleRecord, SharedScheduleStorage, SharedScheduleStore } from '../main/ets/store/SharedScheduleStore';

const fixture: string = 'WTS1:{"v":1,"start":"2026-09-07","courses":' +
  '[{"n":"数学","t":"张老师","r":"教1","d":1,"s":0,"e":1,"w":[1,3]}]}';

function ordinaryCourse(eventKind: string = ''): Course {
  return new Course('private-id', '数学', '张老师', '教1', 'private-week-text', [3, 1, 3], [6],
    1, 0, 1, 'private-section', 'private-time', 'private-source-id', eventKind);
}

function rejected(input: string): string {
  try {
    ScheduleShareCodec.decode(input);
    return '';
  } catch (e) {
    return e instanceof ScheduleShareError ? e.code : 'unexpected';
  }
}

class MemorySharedScheduleStorage implements SharedScheduleStorage {
  contents: string | null = null;
  reads: number = 0;
  writes: number = 0;
  failWrites: boolean = false;

  async read(): Promise<string | null> {
    this.reads++;
    return this.contents;
  }

  async write(text: string): Promise<void> {
    if (this.failWrites) { throw new Error('synthetic storage write failed'); }
    this.contents = text;
    this.writes++;
  }

  async clear(): Promise<void> {
    this.contents = null;
  }
}

export default function scheduleShareTest() {
  describe('ScheduleShareTest', () => {
    it('uses_the_shared_wire_format_and_only_exports_ordinary_course_fields', 0, () => {
      const snapshot: ScheduleSnapshot = new ScheduleSnapshot('private-term-id', '2026-09-07',
        '2026-12-14T00:00:00+08:00', [ordinaryCourse(), ordinaryCourse('exam')], null, 'private-account');
      expect(ScheduleShareCodec.encode(snapshot)).assertEqual(fixture);
      expect(ScheduleShareCodec.isShareableCourse(ordinaryCourse())).assertTrue();
      expect(ScheduleShareCodec.isShareableCourse(ordinaryCourse('course'))).assertTrue();
      expect(ScheduleShareCodec.isShareableCourse(ordinaryCourse('exam'))).assertFalse();
      expect(ScheduleShareCodec.isShareableCourse(ordinaryCourse('assignment'))).assertFalse();
      expect(ScheduleShareCodec.encodeDocument(ScheduleShareCodec.decode('\n' + fixture + '\n'))).assertEqual(fixture);
    });

    it('counts_members_outside_quoted_course_names', 0, () => {
      const title: string = '实验 "对象": \\A';
      const value: string = fixture.replace('"数学"', JSON.stringify(title));
      expect(ScheduleShareCodec.decode(value).courses[0].name).assertEqual(title);
      expect(rejected(value.replace('"n":', '"\\u006e":"first","n":'))).assertEqual(ScheduleShareErrorCode.invalid);
    });

    it('rejects_unknown_shapes_missing_fields_controls_bad_dates_and_week_bounds', 0, () => {
      const invalid: string[] = [
        fixture.replace('WTS1:', 'WTS2:'),
        fixture.replace('"v":1', '"v":2'),
        fixture.replace('"v":1', '"v":1,"account":"private"'),
        fixture.replace('"n":"数学"', '"n":"数学","id":"private"'),
        fixture.replace('"d":1', '"d":"1"'),
        fixture.replace('"d":1', '"d":0'),
        fixture.replace('"s":0', '"s":2'),
        fixture.replace('"e":1', '"e":14'),
        fixture.replace('"v":1', '"v":2,"v":1'),
        fixture.replace('"n":', '"\\u006e":"first","n":'),
        fixture.replace('"t":"张老师"', '"t":null'),
        fixture.replace('"数学"', '"   "'),
        fixture.replace('"数学"', '"学\\u0000"'),
        fixture.replace('"数学"', '"学\\uD800"'),
        fixture.replace('"数学"', '"学\\u2028"'),
        fixture.replace('2026-09-07', '2026-09-08'),
        fixture.replace('2026-09-07', '2026-02-29'),
        fixture.replace('2026-09-07', '1999-09-06'),
        fixture.replace('2026-09-07', '2100-01-04'),
        fixture.replace('[1,3]', '[1,54]'),
        fixture.replace('[1,3]', '[1.25,3]'),
        fixture.replace('[1,3]', '[]'),
        fixture.replace('[1,3]', '[' + '1,'.repeat(53) + '1]'),
        fixture.replace(',"courses"', ',\n"courses"')
      ];
      for (const candidate of invalid) {
        expect(rejected(candidate)).assertEqual(ScheduleShareErrorCode.invalid);
      }
      expect(rejected('WTS1:{"v":1,"start":"2026-09-07","courses":[]}')).assertEqual(ScheduleShareErrorCode.empty);
      const reorderedWeeks: string = fixture.replace('[1,3]', '[3,1,3]');
      expect(ScheduleShareCodec.encodeDocument(ScheduleShareCodec.decode(reorderedWeeks))).assertEqual(fixture);
    });

    it('bounds_course_rows_utf16_fields_and_the_complete_utf8_payload', 0, () => {
      expect(ScheduleShareCodec.isValidField('课'.repeat(128))).assertTrue();
      expect(ScheduleShareCodec.isValidField('😀'.repeat(64))).assertTrue();
      expect(ScheduleShareCodec.isValidField('😀'.repeat(65))).assertFalse();
      const row: string = '{"n":"数学","t":"","r":"","d":1,"s":0,"e":1,"w":[1]}';
      const header: string = 'WTS1:{"v":1,"start":"2026-09-07","courses":[';
      const tooMany: string = header + (row + ',').repeat(ScheduleShareCodec.maximumCourses) + row + ']}';
      expect(rejected(tooMany)).assertEqual(ScheduleShareErrorCode.tooLarge);
      const longChinese: string = '课'.repeat(128);
      const longRow: string = '{"n":"' + longChinese + '","t":"' + longChinese + '","r":"' + longChinese +
        '","d":1,"s":0,"e":1,"w":[1]}';
      const multibyte: string = header + (longRow + ',').repeat(128) + longRow + ']}';
      expect(multibyte.length < ScheduleShareCodec.maximumTextLength).assertTrue();
      expect(rejected(multibyte)).assertEqual(ScheduleShareErrorCode.tooLarge);
    });

    it('projects_by_absolute_dates_with_stable_local_ids_and_no_course_outside_shared_weeks', 0, () => {
      const document: ScheduleShareDocument = ScheduleShareCodec.decode(fixture);
      expect(ScheduleShareCodec.coursesOn(document, new DateParts(2026, 9, 6), 'friend').length).assertEqual(0);
      expect(ScheduleShareCodec.coursesOn(document, new DateParts(2026, 9, 14), 'friend').length).assertEqual(0);
      expect(ScheduleShareCodec.coursesOn(document, new DateParts(2026, 9, 22), 'friend').length).assertEqual(0);
      const projected: Course = ScheduleShareCodec.coursesOn(document, new DateParts(2026, 9, 21), 'friend')[0];
      expect(projected.id).assertEqual('shared.friend.0');
      expect(projected.name).assertEqual('数学');
      expect(projected.timeRange).assertEqual('08:00-09:35');
      expect(projected.eventKind).assertEqual('shared-course');
      expect(projected.eventDate).assertEqual('2026-09-21');
      expect(ScheduleShareCodec.isShareableCourse(projected)).assertFalse();
      expect(ScheduleShareCodec.coursesOn(document, new DateParts(2026, 9, 21), 'other')[0].id)
        .assertEqual('shared.other.0');
    });

    it('serializes_persistence_and_rejects_order_independent_duplicates_after_restart', 0, async () => {
      const disk: MemorySharedScheduleStorage = new MemorySharedScheduleStorage();
      const id: string = '0123456789abcdef0123456789abcdef';
      const store: SharedScheduleStore = new SharedScheduleStore(disk, (): string => id, (): number => 1788748800000);
      const twoCourses: string = fixture.replace('}]}',
        '},{"n":"英语","t":"","r":"","d":3,"s":0,"e":1,"w":[2]}]}');
      const first: ScheduleShareDocument = ScheduleShareCodec.decode(twoCourses);
      const reordered: ScheduleShareDocument = new ScheduleShareDocument(first.termStartDate, first.courses.slice().reverse());
      const a: Promise<SharedScheduleRecord> = store.add(first, '朋友的课表');
      const same: Promise<string> = store.add(reordered, '不同标题').then(
        (): string => '', (error: Error): string => error.message);
      expect((await a).id).assertEqual(id);
      expect(await same).assertEqual(ScheduleShareErrorCode.duplicate);
      expect(disk.writes).assertEqual(1);
      expect(disk.reads).assertEqual(1);
      const previous: SharedScheduleRecord[] = store.records;
      await store.setEnabled(id, true);
      expect(previous === store.records).assertFalse();
      expect(previous[0].enabled).assertFalse();
      const reloaded: SharedScheduleStore = new SharedScheduleStore(disk);
      await reloaded.load();
      expect(reloaded.records.length).assertEqual(1);
      expect(reloaded.records[0].title).assertEqual('朋友的课表');
      expect(reloaded.records[0].enabled).assertTrue();
      expect(await reloaded.add(reordered).then(
        (): string => '', (error: Error): string => error.message)).assertEqual(ScheduleShareErrorCode.duplicate);
      await reloaded.remove(id);
      expect(reloaded.records.length).assertEqual(0);
      await reloaded.clear();
      expect(disk.contents).assertNull();
    });

    it('a_failed_write_leaves_the_saved_schedule_state_available_and_clear_recovers_a_damaged_file', 0, async () => {
      const disk: MemorySharedScheduleStorage = new MemorySharedScheduleStorage();
      const store: SharedScheduleStore = new SharedScheduleStore(disk, (): string => 'a'.repeat(32));
      const document: ScheduleShareDocument = ScheduleShareCodec.decode(fixture);
      const record: SharedScheduleRecord = await store.add(document);
      const original: string | null = disk.contents;
      disk.failWrites = true;
      expect(await store.setEnabled(record.id, true).then(
        (): string => '', (error: Error): string => error.message)).assertEqual(ScheduleShareErrorCode.storageFailed);
      expect(store.records[0].enabled).assertFalse();
      expect(disk.contents).assertEqual(original);
      disk.contents = 'corrupted data';
      const damaged: SharedScheduleStore = new SharedScheduleStore(disk);
      expect(await damaged.load().then(
        (): string => '', (error: Error): string => error.message)).assertEqual(ScheduleShareErrorCode.storageFailed);
      await damaged.clear();
      expect(damaged.records.length).assertEqual(0);
      expect(disk.contents).assertNull();
    });

    it('captures_the_explicit_import_before_disk_work_and_does_not_repopulate_after_queued_clear', 0, async () => {
      const disk: MemorySharedScheduleStorage = new MemorySharedScheduleStorage();
      const store: SharedScheduleStore = new SharedScheduleStore(disk, (): string => 'b'.repeat(32));
      const document: ScheduleShareDocument = ScheduleShareCodec.decode(fixture);
      const add: Promise<SharedScheduleRecord> = store.add(document);
      document.courses[0].weekNumbers.push(5);
      const clear: Promise<void> = store.clear();
      expect((await add).document.courses[0].weekNumbers.join(',')).assertEqual('1,3');
      await clear;
      expect(store.records.length).assertEqual(0);
      expect(disk.contents).assertNull();
      await store.load();
      expect(store.records.length).assertEqual(0);
      expect(disk.reads).assertEqual(1);
    });
  });
}
