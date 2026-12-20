import { describe, expect, it } from '@ohos/hypium';
import { CampusClassrooms, ClassroomsCache } from '../main/ets/common/Models';
import { StrictDates } from '../main/ets/common/StrictDates';
import { ClassroomCacheLogic, ClassroomPersistenceCoordinator, ClassroomStoring } from '../main/ets/store/ClassroomStore';
import { ClassroomFetching, SJDClassroomClient } from '../main/ets/net/SjdClassroomClient';
import { SJDAPIClient } from '../main/ets/net/SjdApi';
import { AppModel } from '../main/ets/model/AppModel';
import { Credentials, CredentialStoring } from '../main/ets/store/CredentialStore';
import { RecordingFavoritePreferences, testModel } from './FavoriteDeadlineLimit.test';

const fixtureDay: string = '2026-12-16';
const current: () => boolean = (): boolean => true;

class ClassroomCredentials implements CredentialStoring {
  async load(): Promise<Credentials | null> { return new Credentials('campus-scope-fixture', 'synthetic-only'); }
  async save(credentials: Credentials): Promise<void> {}
  async clear(): Promise<void> {}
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
  reject(): void { this.fail(new Error('offline classroom fixture')); }
}

class DeferredClassroomClient implements ClassroomFetching {
  requests: ClassroomResponse[] = [];
  fetch(credentials: Credentials, targetDate: string, campusID?: string): Promise<ClassroomsCache> {
    const response: ClassroomResponse = new ClassroomResponse(campusID ?? '', targetDate);
    this.requests.push(response);
    return response.promise;
  }
}

async function settle(): Promise<void> {
  for (let step: number = 0; step < 20; step++) { await Promise.resolve(); }
}

export default function classroomRefreshTest() {
  describe('ClassroomRefreshTest', () => {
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

    it('switching_missing_campus_loads_independently_and_noncurrent_failure_does_not_override', 0, async () => {
      const persistence: RecordingClassrooms = new RecordingClassrooms();
      const client: DeferredClassroomClient = new DeferredClassroomClient();
      const model: AppModel = testModel(new RecordingFavoritePreferences('classroom-scope-tests'),
        undefined, undefined, new ClassroomCredentials(), undefined,
        persistence, client, (): string => fixtureDay);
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
      expect(model.currentCampusClassroom()).assertNull();
      client.requests[1].respond('09:00:00');
      await settle();
      expect(model.currentCampusClassroom()?.campusID).assertEqual('04');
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
      let today: string = fixtureDay;
      const persistence: RecordingClassrooms = new RecordingClassrooms();
      const client: DeferredClassroomClient = new DeferredClassroomClient();
      const model: AppModel = testModel(new RecordingFavoritePreferences('classroom-day-tests'),
        undefined, undefined, new ClassroomCredentials(), undefined,
        persistence, client, (): string => today);
      const previous: Promise<void> = model.refreshClassrooms(false);
      await settle();
      today = '2026-12-17';
      expect(model.classroomResultsAvailable()).assertFalse();
      expect(model.classroomFetchedAt()).assertEqual('');
      const next: Promise<void> = model.refreshClassrooms(false);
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

    it('no_saved_credentials_skip_automatic_classroom_network', 0, async () => {
      const client: DeferredClassroomClient = new DeferredClassroomClient();
      const store: RecordingClassrooms = new RecordingClassrooms();
      const model: AppModel = testModel(new RecordingFavoritePreferences('classroom-no-account-tests'),
        undefined, undefined, undefined, undefined, store, client, (): string => fixtureDay);
      await model.refreshClassrooms(false);
      model.selectQueryCampus('04');
      await settle();
      expect(client.requests.length).assertEqual(0);
      expect(store.saves).assertEqual(0);
    });

  });
}
