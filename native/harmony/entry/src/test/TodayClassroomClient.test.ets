import { describe, expect, it } from '@ohos/hypium';
import { CampusClassrooms, ClassroomsCache } from '../main/ets/common/Models';
import { DateParts, StrictDates } from '../main/ets/common/StrictDates';
import { SessionInvalidatedError } from '../main/ets/net/AuthenticatedSession';
import { PublicClassroomParser } from '../main/ets/net/parsers/PublicClassroomParser';
import { SJDClassroomParser } from '../main/ets/net/parsers/SjdClassroomParser';
import { TodayClassroomClient } from '../main/ets/net/TodayClassroomClient';
import { ClassroomCacheLogic, ClassroomPersistenceCoordinator, ClassroomStoring } from '../main/ets/store/ClassroomStore';
import { ClassroomFetching, SJDClassroomClient } from '../main/ets/net/SjdClassroomClient';
import { SJDAPIClient } from '../main/ets/net/SjdApi';
import { RoomForecast } from '../main/ets/net/CampusPublicClient';
import { AppModel } from '../main/ets/model/AppModel';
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
  saved: ClassroomsCache | null = null;
  async load(): Promise<ClassroomsCache | null> { return this.saved; }
  async save(cache: ClassroomsCache): Promise<void> { this.saves++; this.saved = cache; }
  async clear(): Promise<void> { this.saved = null; }
}

function campusCache(day: string, campusID: string, time: string): ClassroomsCache {
  const fetchedAt: string = day + 'T' + time + '+08:00';
  return new ClassroomsCache(2, day, fetchedAt, true, 'sjd', [
    new CampusClassrooms(campusID, campusID === '01' ? '西土城' : '沙河', day, fetchedAt, true, 'sjd', [])
  ]);
}

class RecordingSchoolAPI extends SJDAPIClient {
  calls: string[] = [];
  async login(credentials: Credentials): Promise<string> { return 'synthetic-token'; }
  async classrooms(token: string, campusID: string): Promise<string> {
    this.calls.push(campusID);
    return '{"code":1,"data":[{"NODENAME":"1","CLASSROOMS":"教3-201(60)"}]}';
  }
}

class ClassroomResponse {
  private finish: (result: ClassroomsCache) => void = () => {};
  private fail: (error: Error) => void = () => {};
  readonly promise: Promise<ClassroomsCache> = new Promise<ClassroomsCache>((resolve, reject) => {
    this.finish = resolve;
    this.fail = reject;
  });
  readonly campusID: string;
  readonly day: string;

  constructor(campusID: string, day: string) {
    this.campusID = campusID;
    this.day = day;
  }
  respond(time: string): void { this.finish(campusCache(this.day, this.campusID, time)); }
  respondFull(time: string): void {
    this.finish(ClassroomCacheLogic.merge(campusCache(this.day, '01', time), campusCache(this.day, '04', time)));
  }
  reject(): void { this.fail(new Error('offline classroom fixture')); }
}

class DeferredWebsite {
  requests: ClassroomResponse[] = [];
  fetch(day: string): Promise<ClassroomsCache> {
    const response: ClassroomResponse = new ClassroomResponse('', day);
    this.requests.push(response);
    return response.promise;
  }
}

class DeferredClassroomClient implements ClassroomFetching {
  requests: ClassroomResponse[] = [];
  fetch(credentials: Credentials | null, targetDate: string, isCurrent: () => boolean,
    campusID?: string): Promise<ClassroomsCache> {
    const response: ClassroomResponse = new ClassroomResponse(campusID ?? '', targetDate);
    this.requests.push(response);
    return response.promise;
  }
}

async function settle(): Promise<void> {
  for (let step: number = 0; step < 20; step++) { await Promise.resolve(); }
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

    it('concurrent_guest_and_school_fallback_share_anonymous_snapshot_with_independent_invalidation', 0, async () => {
      const website: DeferredWebsite = new DeferredWebsite();
      let firstCurrent: boolean = true;
      let followerCurrent: boolean = true;
      const client: TodayClassroomClient = new TodayClassroomClient(
        async (_credentials: Credentials, _date: string): Promise<ClassroomsCache> => {
          throw new Error('synthetic school failure');
        }, (day: string): Promise<ClassroomsCache> => website.fetch(day), (): string => fixtureDay);
      const first: Promise<boolean> = client.fetch(null, fixtureDay, () => firstCurrent, '01')
        .then((): boolean => false, (e: Error): boolean => e instanceof SessionInvalidatedError);
      const second: Promise<ClassroomsCache> = client.fetch(new Credentials('demo', 'synthetic'), fixtureDay,
        current, '04');
      const follower: Promise<boolean> = client.fetch(null, fixtureDay, () => followerCurrent, '04')
        .then((): boolean => false, (e: Error): boolean => e instanceof SessionInvalidatedError);
      await settle();
      expect(website.requests.length).assertEqual(1);
      firstCurrent = false;
      followerCurrent = false;
      website.requests[0].respondFull('09:00:00');
      expect(await first).assertTrue();
      expect(await follower).assertTrue();
      expect((await second).campuses.length).assertEqual(2);
      const fresh: Promise<ClassroomsCache> = client.fetch(null, fixtureDay, current, '01');
      expect(website.requests.length).assertEqual(2);
      website.requests[1].respondFull('09:15:00');
      expect((await fresh).fetchedAt).assertEqual(fixtureDay + 'T09:15:00+08:00');
    });

    it('same_day_public_request_after_invalidation_does_not_join_retired_flight', 0, async () => {
      const website: DeferredWebsite = new DeferredWebsite();
      let oldCurrent: boolean = true;
      const client: TodayClassroomClient = new TodayClassroomClient(undefined,
        (day: string): Promise<ClassroomsCache> => website.fetch(day), (): string => fixtureDay);
      const old: Promise<boolean> = client.fetch(null, fixtureDay, () => oldCurrent, '01')
        .then((): boolean => false, (e: Error): boolean => e instanceof SessionInvalidatedError);
      oldCurrent = false;
      const fresh: Promise<ClassroomsCache> = client.fetch(null, fixtureDay, current, '04');
      expect(website.requests.length).assertEqual(2);
      website.requests[0].respondFull('09:00:00');
      expect(await old).assertTrue();
      const following: Promise<ClassroomsCache> = client.fetch(null, fixtureDay, current, '01');
      expect(website.requests.length).assertEqual(2);
      website.requests[1].respondFull('09:20:00');
      expect((await fresh).fetchedAt).assertEqual(fixtureDay + 'T09:20:00+08:00');
      expect((await following).fetchedAt).assertEqual(fixtureDay + 'T09:20:00+08:00');
    });

    it('public_flight_releases_on_failure_and_new_day_never_joins_previous_day', 0, async () => {
      const website: DeferredWebsite = new DeferredWebsite();
      let today: string = fixtureDay;
      const client: TodayClassroomClient = new TodayClassroomClient(undefined,
        (day: string): Promise<ClassroomsCache> => website.fetch(day), (): string => today);
      const one: Promise<boolean> = client.fetch(null, today, current, '01')
        .then((): boolean => false, (e: Error): boolean => !(e instanceof SessionInvalidatedError));
      const two: Promise<boolean> = client.fetch(null, today, current, '04')
        .then((): boolean => false, (e: Error): boolean => !(e instanceof SessionInvalidatedError));
      expect(website.requests.length).assertEqual(1);
      website.requests[0].reject();
      expect(await one).assertTrue();
      expect(await two).assertTrue();
      const old: Promise<boolean> = client.fetch(null, today, current, '01')
        .then((): boolean => false, (e: Error): boolean => e instanceof SessionInvalidatedError);
      expect(website.requests.length).assertEqual(2);
      today = '2026-12-17';
      const next: Promise<ClassroomsCache> = client.fetch(null, today, current, '04');
      expect(website.requests.length).assertEqual(3);
      website.requests[1].respondFull('09:00:00');
      expect(await old).assertTrue();
      website.requests[2].respondFull('09:00:00');
      expect((await next).targetDate).assertEqual('2026-12-17');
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

    it('queries_only_requested_school_campus_and_keeps_default_full_scope', 0, async () => {
      const day: string = StrictDates.formatDateParts(StrictDates.todayParts());
      const api: RecordingSchoolAPI = new RecordingSchoolAPI();
      const client: SJDClassroomClient = new SJDClassroomClient(api);
      const credentials: Credentials = new Credentials('campus-scope-fixture', 'synthetic-only');
      SJDAPIClient.resetSession();
      try {
        const selected: ClassroomsCache = await client.fetch(credentials, day, '04');
        expect(api.calls.join(',')).assertEqual('04');
        expect(selected.campuses.length).assertEqual(1);
        expect(selected.campuses[0].campusID).assertEqual('04');
        const full: ClassroomsCache = await client.fetch(credentials, day);
        expect(api.calls.join(',')).assertEqual('04,01,04');
        expect(full.campuses.length).assertEqual(2);
      } finally { SJDAPIClient.resetSession(); }
    });

    it('sends_selected_scope_to_school_and_preserves_full_anonymous_fallback', 0, async () => {
      const day: string = StrictDates.formatDateParts(StrictDates.todayParts());
      const scopes: string[] = [];
      let websiteCalls: number = 0;
      const full: ClassroomsCache = ClassroomCacheLogic.merge(campusCache(day, '01', '09:00:00'),
        campusCache(day, '04', '09:00:00'));
      const client: TodayClassroomClient = new TodayClassroomClient(
        async (_credentials: Credentials, date: string, campusID?: string): Promise<ClassroomsCache> => {
          scopes.push(campusID ?? '');
          if (campusID === '04') { throw new Error('synthetic school failure'); }
          return campusCache(date, campusID ?? '01', '10:00:00');
        },
        async (_date: string): Promise<ClassroomsCache> => { websiteCalls++; return full; });
      const credentials: Credentials = new Credentials('demo-account', 'test-password');
      expect((await client.fetch(credentials, day, current, '01')).campuses.length).assertEqual(1);
      expect((await client.fetch(credentials, day, current, '04')).campuses.length).assertEqual(2);
      expect((await client.fetch(null, day, current, '01')).campuses.length).assertEqual(2);
      expect(scopes.join(',')).assertEqual('01,04');
      expect(websiteCalls).assertEqual(2);
    });

    it('same_day_merging_keeps_newer_campus_timestamp_and_discards_earlier_days', 0, () => {
      const selected: ClassroomsCache = campusCache(fixtureDay, '01', '09:30:00');
      const earlierPublic: ClassroomsCache = ClassroomCacheLogic.merge(campusCache(fixtureDay, '01', '09:00:00'),
        campusCache(fixtureDay, '04', '09:00:00'));
      const merged: ClassroomsCache = ClassroomCacheLogic.merge(selected, earlierPublic);
      expect(merged.campuses.length).assertEqual(2);
      expect(merged.campuses[0].fetchedAt).assertEqual(selected.fetchedAt);
      expect(merged.campuses[1].fetchedAt).assertEqual(earlierPublic.fetchedAt);
      expect(merged.fetchedAt).assertEqual(selected.fetchedAt);
      const next: ClassroomsCache = ClassroomCacheLogic.merge(merged, campusCache('2026-12-17', '04', '09:00:00'));
      expect(next.campuses.length).assertEqual(1);
      expect(next.campuses[0].campusID).assertEqual('04');
      expect(ClassroomCacheLogic.merge(next, merged) === next).assertTrue();
    });

    it('today_request_finishes_while_forecasting_and_revisit_needs_no_repeat_request', 0, async () => {
      const client: DeferredClassroomClient = new DeferredClassroomClient();
      const storage: RecordingClassrooms = new RecordingClassrooms();
      const model: AppModel = testModel(new RecordingFavoritePreferences('today-forecast-switch'),
        undefined, undefined, undefined, undefined, undefined,
        async (campus: string, date: string): Promise<RoomForecast> => new RoomForecast(campus, date, false, []),
        (): DateParts => new DateParts(2026, 12, 16), undefined, storage, client);
      model.queryCampusID = '01';
      const today: Promise<void> = model.refreshClassrooms(true);
      await settle();
      expect(client.requests.length).assertEqual(1);
      const dates: string[] = model.classroomDateOptions();
      model.selectClassroomDate(dates[1]);
      await settle();
      expect(model.currentClassroomForecast()?.date).assertEqual(dates[1]);
      client.requests[0].respond('09:00:00');
      await today;
      expect(model.currentClassroomForecast()?.date).assertEqual(dates[1]);
      model.selectClassroomDate(dates[0]);
      await settle();
      expect(client.requests.length).assertEqual(1);
      expect(model.currentCampusClassroom()?.targetDate).assertEqual(dates[0]);
      expect(model.isRefreshingClassrooms).assertFalse();
      expect(model.classroomStatusMessage).assertEqual('当天空教室已更新');
    });

    it('today_background_failure_preserves_same_campus_error_without_leaking_to_another_campus', 0, async () => {
      const client: DeferredClassroomClient = new DeferredClassroomClient();
      const storage: RecordingClassrooms = new RecordingClassrooms();
      const model: AppModel = testModel(new RecordingFavoritePreferences('today-forecast-status'),
        undefined, undefined, undefined, undefined, undefined,
        async (campus: string, date: string): Promise<RoomForecast> => new RoomForecast(campus, date, false, []),
        (): DateParts => new DateParts(2026, 12, 16), undefined, storage, client);
      model.classroomsCache = ClassroomCacheLogic.merge(campusCache(fixtureDay, '01', '09:00:00'),
        campusCache(fixtureDay, '04', '09:00:00'));
      model.queryCampusID = '01';
      const dates: string[] = model.classroomDateOptions();
      const first: Promise<void> = model.refreshClassrooms(true);
      await settle();
      expect(model.classroomStatusMessage).assertEqual('正在获取当天空教室…');
      model.selectClassroomDate(dates[1]);
      client.requests[0].reject();
      await first;
      model.selectClassroomDate(dates[0]);
      await settle();
      expect(client.requests.length).assertEqual(1);
      expect(model.currentCampusClassroom()?.campusID).assertEqual('01');
      expect(model.isRefreshingClassrooms).assertFalse();
      expect(model.classroomStatusMessage).assertEqual('offline classroom fixture');

      const second: Promise<void> = model.refreshClassrooms(true);
      await settle();
      model.selectClassroomDate(dates[1]);
      model.selectQueryCampus('04');
      expect(model.classroomStatusMessage).assertEqual('');
      client.requests[1].reject();
      await second;
      model.selectClassroomDate(dates[0]);
      await settle();
      expect(client.requests.length).assertEqual(2);
      expect(model.currentCampusClassroom()?.campusID).assertEqual('04');
      expect(model.isRefreshingClassrooms).assertFalse();
      expect(model.classroomStatusMessage).assertEqual('');
    });

    it('switching_missing_campus_loads_independently_and_noncurrent_failure_does_not_override', 0, async () => {
      const persistence: RecordingClassrooms = new RecordingClassrooms();
      const client: DeferredClassroomClient = new DeferredClassroomClient();
      const model: AppModel = testModel(new RecordingFavoritePreferences('classroom-scope-tests'),
        undefined, undefined, undefined, undefined, undefined, undefined,
        (): DateParts => new DateParts(2026, 12, 16), undefined, persistence, client);
      expect(model.classroomResultsAvailable()).assertFalse();
      expect(model.classroomFetchedAt()).assertEqual('');
      const initial: Promise<void> = model.refreshClassrooms(false);
      await settle();
      expect(model.classroomResultsAvailable()).assertFalse();
      expect(client.requests.length).assertEqual(1);
      expect(client.requests[0].campusID).assertEqual('01');
      model.selectQueryCampus('04');
      await settle();
      expect(client.requests.length).assertEqual(2);
      expect(client.requests[1].campusID).assertEqual('04');
      expect(model.classroomResultsAvailable()).assertFalse();
      expect(model.classroomFetchedAt()).assertEqual('');
      expect(model.classroomResultSource()).assertEqual('');
      client.requests[1].respond('09:00:00');
      await settle();
      expect(model.classroomResultSource()).assertEqual('真实数据');
      expect(model.isRefreshingClassrooms).assertFalse();
      expect(model.classroomResultsAvailable()).assertTrue();
      expect(model.matchingRooms().length).assertEqual(0);
      expect(model.classroomFetchedAt()).assertEqual('2026-12-16 09:00:00+08:00');
      client.requests[0].reject();
      await initial;
      expect(model.classroomStatusMessage).assertEqual('当天空教室已更新');
      model.selectQueryCampus('01');
      await settle();
      expect(client.requests.length).assertEqual(3);
      expect(model.currentCampusClassroom()).assertNull();
      expect(model.classroomResultsAvailable()).assertFalse();
      expect(model.classroomFetchedAt()).assertEqual('');
      client.requests[2].respond('09:15:00');
      await settle();
      expect(model.classroomsCache?.campuses.length).assertEqual(2);
      expect(persistence.saved?.campuses.length).assertEqual(2);
      expect(model.classroomResultsAvailable()).assertTrue();
      expect(model.matchingRooms().length).assertEqual(0);
      expect(model.classroomFetchedAt()).assertEqual('2026-12-16 09:15:00+08:00');
      model.selectQueryCampus('04');
      await settle();
      expect(client.requests.length).assertEqual(3);
      expect(model.currentCampusClassroom()?.fetchedAt).assertEqual('2026-12-16T09:00:00+08:00');
      expect(model.classroomFetchedAt()).assertEqual('2026-12-16 09:00:00+08:00');
    });

    it('an_older_day_response_cannot_overwrite_the_current_day', 0, async () => {
      let today: DateParts = new DateParts(2026, 12, 16);
      const persistence: RecordingClassrooms = new RecordingClassrooms();
      const client: DeferredClassroomClient = new DeferredClassroomClient();
      const model: AppModel = testModel(new RecordingFavoritePreferences('classroom-day-tests'),
        undefined, undefined, undefined, undefined, undefined, undefined, (): DateParts => today,
        undefined, persistence, client);
      const previous: Promise<void> = model.refreshClassrooms();
      await settle();
      today = new DateParts(2026, 12, 17);
      expect(model.classroomResultsAvailable()).assertFalse();
      expect(model.classroomFetchedAt()).assertEqual('');
      const next: Promise<void> = model.refreshClassrooms();
      await settle();
      expect(client.requests.length).assertEqual(2);
      client.requests[1].respond('09:00:00');
      await next;
      client.requests[0].respond('09:30:00');
      await previous;
      expect(persistence.saves).assertEqual(1);
      expect(model.currentCampusClassroom()?.targetDate).assertEqual('2026-12-17');
    });

    it('invalidation_and_clear_cannot_be_reversed_by_a_queued_save', 0, async () => {
      let active: boolean = true;
      let published: ClassroomsCache | null = null;
      const store: RecordingClassrooms = new RecordingClassrooms();
      const queue: ClassroomPersistenceCoordinator = new ClassroomPersistenceCoordinator(store);
      const old: Promise<void> = queue.mergeIfCurrent(campusCache(fixtureDay, '01', '09:00:00'), () => active,
        (): ClassroomsCache | null => published, (cache: ClassroomsCache): void => { published = cache; });
      active = false;
      const clearing: Promise<void> = queue.clear();
      const fresh: Promise<void> = queue.mergeIfCurrent(campusCache(fixtureDay, '04', '09:00:00'), current,
        (): ClassroomsCache | null => published, (cache: ClassroomsCache): void => { published = cache; });
      await Promise.all([old, clearing, fresh]);
      expect(store.saves).assertEqual(1);
      expect(store.saved?.campuses.length).assertEqual(1);
      expect(store.saved?.campuses[0].campusID).assertEqual('04');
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
