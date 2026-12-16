import { describe, expect, it } from '@ohos/hypium';
import { ClassroomsCache } from '../main/ets/common/Models';
import { StrictDates } from '../main/ets/common/StrictDates';
import { SessionInvalidatedError } from '../main/ets/net/AuthenticatedSession';
import { PublicClassroomParser } from '../main/ets/net/parsers/PublicClassroomParser';
import { SJDClassroomParser } from '../main/ets/net/parsers/SjdClassroomParser';
import { TodayClassroomClient } from '../main/ets/net/TodayClassroomClient';
import { ClassroomStoring } from '../main/ets/store/ClassroomStore';
import { Credentials } from '../main/ets/store/CredentialStore';
import { RecordingFavoritePreferences, testModel } from './FavoriteDeadlineLimit.test';

const current: () => boolean = (): boolean => true;
const fixtureDay: string = '2026-12-16';
const fixtureNow: number = Date.parse('2026-12-15T19:00:00Z');

function fixture(): string {
  const state: string = '"target_date":"2026-12-16","fetched_at":"2026-12-15T17:00:33.913Z","realtime":true,"provider":"sjd"';
  return '{"cache_version":2,' + state + ',"campuses":[' +
    '{"campus_id":"01","campus_name":"西土城",' + state + ',"observed_slots":[0,13],"rooms":[' +
    '{"id":"教1-101","building":"教1","room":"101","name":"教1-101","size":null,"available_slots":[0,13],"source":"sjd"}]},' +
    '{"campus_id":"04","campus_name":"沙河",' + state + ',"observed_slots":[2],"rooms":[' +
    '{"id":"综合教学楼N-101","building":"综合教学楼N","room":"101","name":"综合教学楼N-101",' +
    '"size":60,"available_slots":[2],"source":"sjd"}]}]}';
}

function cacheFor(day: string): ClassroomsCache {
  return new ClassroomsCache(2, day, day + 'T01:00:00+08:00', true, 'sjd', []);
}

class RecordingClassrooms implements ClassroomStoring {
  saves: number = 0;
  async load(): Promise<ClassroomsCache | null> { return null; }
  async save(cache: ClassroomsCache): Promise<void> { this.saves++; }
  async clear(): Promise<void> {}
}

export default function todayClassroomClientTest() {
  describe('TodayClassroomClientTest', () => {
    it('normalizes_public_timestamp_and_preserves_optional_type_and_slots', 0, () => {
      const cache: ClassroomsCache = PublicClassroomParser.parse(fixture(), fixtureDay, fixtureNow);
      expect(cache.fetchedAt).assertEqual('2026-12-16T01:00:33+08:00');
      expect(cache.campuses[0].fetchedAt).assertEqual(cache.fetchedAt);
      expect(cache.campuses[0].rooms[0].type).assertEqual('');
      expect(cache.campuses[0].rooms[0].availableSlots[1]).assertEqual(13);
      expect(cache.campuses[1].campusID).assertEqual('04');
    });

    it('rejects_bad_dates_disagreeing_timestamps_and_incomplete_observations', 0, () => {
      const bad: string[] = [
        fixture().replace('"campus_id":"04"', '"campus_id":"01"'),
        fixture().replace(/17:00:33.913Z/g, '15:59:59.999Z'),
        fixture().replace(/17:00:33.913Z/g, '19:06:00.000Z'),
        fixture().replace('17:00:33.913Z', '17:00:33.914Z'),
        fixture().replace('"observed_slots":[0,13]', '"observed_slots":[]'),
        fixture().replace('"observed_slots":[0,13]', '"observed_slots":[0,0]'),
        fixture().replace('"observed_slots":[0,13]', '"observed_slots":[0,14]'),
        fixture().replace('"observed_slots":[0,13]', '"observed_slots":[0]'),
        fixture().replace('"available_slots":[0,13]', '"available_slots":[]'),
        fixture().replace(/"rooms":\[\{[^}]+}\]/, '"rooms":[]'),
        fixture().replace('"available_slots":[0,13]', '"available_slots":[0,"13"]'),
        fixture().replace('"available_slots":[0,13]', '"available_slots":[0,14]'),
        fixture().replace('"size":null', '"size":-10'),
        fixture().replace('"realtime":true', '"realtime":false')
      ];
      for (const body of bad) {
        let rejected: boolean = false;
        try { PublicClassroomParser.parse(body, fixtureDay, fixtureNow); } catch (e) { rejected = true; }
        expect(rejected).assertTrue();
      }
    });

    it('queries_public_without_credentials_and_prefers_school_with_credentials', 0, async () => {
      const calls: string[] = [];
      const day: string = StrictDates.formatDateParts(StrictDates.todayParts());
      const client: TodayClassroomClient = new TodayClassroomClient(
        async (_credentials: Credentials, date: string): Promise<ClassroomsCache> => {
          calls.push('school');
          return cacheFor(date);
        },
        async (date: string): Promise<ClassroomsCache> => {
          calls.push('website');
          return cacheFor(date);
        });
      await client.fetch(null, day, current);
      await client.fetch(new Credentials('demo-account', ''), day, current);
      await client.fetch(new Credentials('demo-account', 'test-password'), day, current);
      expect(calls.join(',')).assertEqual('website,website,school');
    });

    it('uses_public_once_after_failure_and_skips_it_after_invalidation', 0, async () => {
      let active: boolean = true;
      let cancelSchool: boolean = false;
      let websiteCalls: number = 0;
      const day: string = StrictDates.formatDateParts(StrictDates.todayParts());
      const client: TodayClassroomClient = new TodayClassroomClient(
        async (_credentials: Credentials, _date: string): Promise<ClassroomsCache> => {
          if (cancelSchool) { active = false; }
          throw new Error('synthetic school failure');
        },
        async (date: string): Promise<ClassroomsCache> => {
          websiteCalls++;
          return cacheFor(date);
        });
      const credentials: Credentials = new Credentials('demo-account', 'test-password');
      await client.fetch(credentials, day, () => active);
      expect(websiteCalls).assertEqual(1);
      cancelSchool = true;
      let cancelled: boolean = false;
      try { await client.fetch(credentials, day, () => active); } catch (e) { cancelled = e instanceof SessionInvalidatedError; }
      expect(cancelled).assertTrue();
      expect(websiteCalls).assertEqual(1);
    });

    it('falls_back_for_missing_school_observations_and_accepts_verified_empty_campuses', 0, async () => {
      const day: string = StrictDates.formatDateParts(StrictDates.todayParts());
      const noAvailability: string[] = [];
      for (let period: number = 1; period <= 14; period++) {
        noAvailability.push('{"NODENAME":"' + period.toString() + '","CLASSROOMS":""}');
      }
      const observedEmpty: string = '{"code":1,"data":[' + noAvailability.join(',') + ']}';
      const official: Map<string, string> = new Map<string, string>();
      official.set('04', observedEmpty);
      let websiteCalls: number = 0;
      const client: TodayClassroomClient = new TodayClassroomClient(
        async (_credentials: Credentials, date: string): Promise<ClassroomsCache> =>
          SJDClassroomParser.parse(official, date, date + 'T01:00:00+08:00'),
        async (date: string): Promise<ClassroomsCache> => {
          websiteCalls++;
          return cacheFor(date);
        });
      const credentials: Credentials = new Credentials('demo-account', 'test-password');
      for (const unusable of ['{"code":1,"data":[]}', '{"code":1,"data":{}}',
        '{"code":1,"data":[{"NODENAME":"1","CLASSROOMS":null}]}',
        '{"code":1,"data":[{"NODENAME":"1","CLASSROOMS":""}]}']) {
        official.set('01', unusable);
        await client.fetch(credentials, day, current);
      }
      expect(websiteCalls).assertEqual(4);
      official.set('01', observedEmpty);
      const fromSchool: ClassroomsCache = await client.fetch(credentials, day, current);
      expect(fromSchool.campuses.length).assertEqual(2);
      expect(fromSchool.campuses[0].rooms.length).assertEqual(0);
      expect(fromSchool.campuses[1].rooms.length).assertEqual(0);
      expect(websiteCalls).assertEqual(4);
    });

    it('discards_a_public_response_after_account_invalidation', 0, async () => {
      let active: boolean = true;
      const day: string = StrictDates.formatDateParts(StrictDates.todayParts());
      const client: TodayClassroomClient = new TodayClassroomClient(
        async (_credentials: Credentials, _date: string): Promise<ClassroomsCache> => {
          throw new Error('synthetic school failure');
        },
        async (date: string): Promise<ClassroomsCache> => {
          active = false;
          return cacheFor(date);
        });
      let cancelled: boolean = false;
      try { await client.fetch(null, day, () => active); } catch (e) { cancelled = e instanceof SessionInvalidatedError; }
      expect(cancelled).assertTrue();
    });

    it('preserves_last_good_cache_when_refresh_fails', 0, async () => {
      const persistence: RecordingClassrooms = new RecordingClassrooms();
      const client: TodayClassroomClient = new TodayClassroomClient(
        async (_credentials: Credentials, _date: string): Promise<ClassroomsCache> => {
          throw new Error('synthetic school failure');
        },
        async (_date: string): Promise<ClassroomsCache> => { throw new Error('synthetic website failure'); });
      const model = testModel(new RecordingFavoritePreferences('classroom-route-tests'), undefined, undefined,
        undefined, undefined, undefined, undefined, undefined, undefined, persistence, client);
      const cache: ClassroomsCache = cacheFor(StrictDates.formatDateParts(StrictDates.todayParts()));
      model.classroomsCache = cache;
      await model.refreshClassrooms(true);
      expect(model.currentClassroomsCache() === cache).assertTrue();
      expect(persistence.saves).assertEqual(0);
      expect(model.classroomStatusMessage).assertEqual('空教室暂时无法获取，请稍后重试。');
    });
  });
}
