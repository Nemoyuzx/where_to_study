import { describe, it, expect } from '@ohos/hypium';
import { CampusPublicClient, CampusService, CampusServiceHours, CampusServicesSnapshot, RoomForecast } from
  '../main/ets/net/CampusPublicClient';
import { DateParts, StrictDates } from '../main/ets/common/StrictDates';
import { ClassroomsCache, Course, ScheduleSnapshot } from '../main/ets/common/Models';
import { AppModel } from '../main/ets/model/AppModel';
import { RecordingFavoritePreferences, testModel } from './FavoriteDeadlineLimit.test';
import { classroomsText } from './fixtures/classrooms';
import { CampusServicesSession } from '../main/ets/view/CampusServicesSession';

const baseServiceTime: string = '2026-12-14T15:59:30.250Z';
const serviceFixture: string = '{"schema_version":"1.0","timeZone":"Asia/Shanghai","status":"healthy",' +
  '"serverTime":"' + baseServiceTime + '","published":"2026-08-19",' +
  '"checkedAt":"2026-12-14T01:00:00Z","noticeReview":{"candidates":[{"campus":"西土城",' +
  '"published":"2026-12-17","end":"2026-12-18"}]},"campuses":[{"campus":"西土城","rows":[' +
  '{"hall":"学生食堂","room":"一层","weekdaysOnly":true,"periods":[{"meal":"早餐","start":"07:00","end":"09:00"}]}],' +
  '"services":[{"category":"生活场馆","location":"综合服务楼二层","place":"澡堂","aliases":"洗浴",' +
  '"hours":[{"days":[1,2,3,4,5],"start":"12:00","end":"22:00"},{"days":[0,6],"start":"10:00","end":"22:00"}]},' +
  '{"category":"商铺","place":"物美","hours":[{"start":"07:00","end":"23:30"}],"selfService":true}]}]}';

function forecastFixture(campus: string, date: string, holiday: boolean = false): RoomForecast {
  return CampusPublicClient.parseForecast('{"campus_name":"' + campus + '","date":"' + date +
    '","is_holiday":' + holiday.toString() + ',"observed_at":null,"observed_slots":[],' +
    '"sample_dates":["2026-12-01"],"rooms":[{"building":"教1","room":"101","size":100,' +
    '"available_slots":[0,3,14,4],"unavailable_slots":[1,3],"predicted_slots":[0,1,2,3]}]}', campus, date);
}

class ForecastResponse {
  private finish: (result: RoomForecast) => void = () => {};
  private fail: (error: Error) => void = () => {};
  readonly promise: Promise<RoomForecast> = new Promise<RoomForecast>((resolve, reject) => {
    this.finish = resolve;
    this.fail = reject;
  });
  readonly campus: string;
  readonly date: string;
  constructor(campus: string, date: string) {
    this.campus = campus;
    this.date = date;
  }
  respond(): void { this.finish(forecastFixture(this.campus, this.date)); }
  reject(): void { this.fail(new Error('offline forecast fixture')); }
}

class ServiceResponse {
  private finish: (snapshot: CampusServicesSnapshot) => void = () => {};
  private fail: (error: Error) => void = () => {};
  readonly promise: Promise<CampusServicesSnapshot> = new Promise<CampusServicesSnapshot>((resolve, reject) => {
    this.finish = resolve;
    this.fail = reject;
  });

  respond(serverTime: string = baseServiceTime): void {
    this.finish(CampusPublicClient.parseServices(serviceFixture.replace(baseServiceTime, serverTime)));
  }

  reject(): void { this.fail(new Error('service hours offline')); }
}

export default function campusPublicClientTest() {
  describe('CampusPublicClientTest', () => {
    it('service_schedule_uses_shanghai_dates_split_hours_and_notice_uncertainty', 0, () => {
      const snapshot: CampusServicesSnapshot = CampusPublicClient.parseServices(serviceFixture);
      expect(snapshot.entries.length).assertEqual(3);
      const dining: CampusService = snapshot.entries[0];
      const shower: CampusService = snapshot.entries[1];
      const store: CampusService = snapshot.entries[2];
      const now: number = Date.parse('2026-12-14T01:10:00Z');
      expect(CampusServiceHours.matches(shower, '2F 浴室')).assertTrue();
      expect(CampusServiceHours.matches(shower, '沙河')).assertFalse();
      expect(shower.periodsOn('2026-12-14')[0].start).assertEqual('12:00');
      expect(shower.periodsOn('2026-12-19')[0].start).assertEqual('10:00');
      expect(CampusServiceHours.state(snapshot, dining, '2026-12-14', 480, now)).assertEqual('开放中');
      expect(CampusServiceHours.state(snapshot, dining, '2026-12-14', 540, now)).assertEqual('未开放');
      expect(CampusServiceHours.state(snapshot, dining, '2026-12-19', 480, now)).assertEqual('未开放');
      expect(CampusServiceHours.state(snapshot, dining, '2026-12-17', 480, now)).assertEqual('待确认');
      expect(CampusServiceHours.state(snapshot, dining, '2026-12-14', 480, now + 14400000)).assertEqual('待确认');
      expect(CampusServiceHours.state(snapshot, store, '2026-12-14', 360, now)).assertEqual('开放中');
      expect(CampusServiceHours.state(snapshot, store, '2027-01-01', 480, now)).assertEqual('待确认');
      const midnight: number = Date.parse('2026-12-14T16:00:00Z');
      expect(CampusServiceHours.currentDate(midnight - 1000)).assertEqual('2026-12-14');
      expect(CampusServiceHours.currentMinute(midnight - 1000)).assertEqual(1439);
      expect(CampusServiceHours.currentDate(midnight)).assertEqual('2026-12-15');
      expect(CampusServiceHours.currentMinute(midnight)).assertEqual(0);
      expect(snapshot.serverTime).assertEqual(Date.parse(baseServiceTime));
      let rejected: boolean = false;
      try {
        CampusPublicClient.parseServices(serviceFixture.replace(baseServiceTime, '2026-02-30T15:59:30.250Z'));
      } catch (e) { rejected = true; }
      expect(rejected).assertTrue();
    });
    it('service_session_uses_a_monotonic_server_clock_and_polls_only_one_request_when_visible', 0, async () => {
      let uptime: number = 1000;
      let wall: number = Date.parse('2026-10-09T05:00:00Z');
      const responses: ServiceResponse[] = [];
      const session: CampusServicesSession = new CampusServicesSession((): Promise<CampusServicesSnapshot> => {
        const response: ServiceResponse = new ServiceResponse();
        responses.push(response);
        return response.promise;
      }, (): number => uptime, (): number => wall);
      const serverTime: number = Date.parse(baseServiceTime);
      try {
        session.attach(false, false);
        await session.refresh(true);
        expect(responses.length).assertEqual(0);
        session.setEnvironment(true, false);
        const initial: Promise<void> = session.refresh(true);
        expect(initial === session.refresh(true)).assertTrue();
        await Promise.resolve();
        expect(responses.length).assertEqual(1);
        responses[0].respond();
        await initial;
        expect(session.now).assertEqual(serverTime);

        uptime += 30_000;
        wall -= 86_400_000;
        await session.refresh();
        expect(responses.length).assertEqual(1);
        expect(CampusServiceHours.currentDate(session.now)).assertEqual('2026-12-15');
        expect(session.now).assertEqual(serverTime + 30_000);

        session.setEnvironment(false, false);
        uptime += CampusServicesSession.pollIntervalMillis;
        await session.refresh(true);
        expect(responses.length).assertEqual(1);
        session.setEnvironment(true, false);
        const resumed: Promise<void> = session.refresh();
        await Promise.resolve();
        expect(responses.length).assertEqual(2);
        session.detach();
        session.attach(true, false);
        expect(resumed === session.refresh(true)).assertTrue();
        responses[1].respond('2026-12-14T15:59:29.000Z');
        await resumed;
        expect(session.now).assertEqual(serverTime + 30_000 + CampusServicesSession.pollIntervalMillis);

        uptime += CampusServicesSession.pollIntervalMillis - 1;
        await session.refresh();
        expect(responses.length).assertEqual(2);
        uptime++;
        const nextPoll: Promise<void> = session.refresh();
        await Promise.resolve();
        expect(responses.length).assertEqual(3);
        responses[2].reject();
        await nextPoll;
        expect(session.failed).assertTrue();
        expect(session.snapshot !== null).assertTrue();
        session.detach();
        uptime += CampusServicesSession.pollIntervalMillis;
        await session.refresh();
        expect(responses.length).assertEqual(3);
      } finally {
        session.dispose();
      }
    });
    it('service_session_skips_queued_work_after_detach_and_rejects_late_demo_results', 0, async () => {
      const responses: ServiceResponse[] = [];
      const session: CampusServicesSession = new CampusServicesSession((): Promise<CampusServicesSnapshot> => {
        const response: ServiceResponse = new ServiceResponse();
        responses.push(response);
        return response.promise;
      }, (): number => 1000);
      try {
        session.attach(true, false);
        const queued: Promise<void> = session.refresh(true);
        session.detach();
        await queued;
        expect(responses.length).assertEqual(0);

        session.attach(true, false);
        const live: Promise<void> = session.refresh();
        await Promise.resolve();
        expect(responses.length).assertEqual(1);
        session.setEnvironment(true, true);
        responses[0].respond();
        await live;
        expect(session.snapshot).assertNull();
        expect(responses.length).assertEqual(1);
      } finally {
        session.dispose();
      }
    });
    it('forecast_dates_addresses_and_unknown_slots_respect_the_public_contract', 0, async () => {
      const dates: string[] = CampusPublicClient.forecastDates(new DateParts(2026, 12, 28));
      expect(dates.length).assertEqual(8);
      expect(dates[0]).assertEqual('2026-12-28');
      expect(dates[7]).assertEqual('2027-01-04');
      const future: RoomForecast = forecastFixture('西土城', '2026-12-15');
      expect(future.rooms[0].room.availableSlots.join(',')).assertEqual('0');
      expect(future.rooms[0].state(0)).assertEqual('空闲');
      expect(future.rooms[0].state(1)).assertEqual('占用');
      expect(future.rooms[0].state(2)).assertEqual('未知');
      expect(future.rooms[0].state(3)).assertEqual('未知');
      expect(forecastFixture('西土城', '2026-12-15', true).rooms.length).assertEqual(0);
      let rejected: boolean = false;
      try {
        await CampusPublicClient.forecast('西土城&unsafe=1', dates[1]);
      } catch (e) { rejected = true; }
      expect(rejected).assertTrue();
      const empty: RoomForecast = CampusPublicClient.parseForecast('{"campus_name":"沙河","date":"2026-12-15",' +
        '"is_holiday":false,"observed_at":null,"observed_slots":[],"sample_dates":[],"rooms":[]}', '沙河', '2026-12-15');
      expect(empty.rooms.length).assertEqual(0);
    });
    it('planner_keeps_today_cache_and_ignores_an_old_forecast_when_campus_changes', 0, async () => {
      const requests: ForecastResponse[] = [];
      const model: AppModel = testModel(new RecordingFavoritePreferences('campus-public-tests'),
        undefined, undefined, undefined, undefined, undefined, (campus: string, date: string): Promise<RoomForecast> => {
          const response: ForecastResponse = new ForecastResponse(campus, date);
          requests.push(response);
          return response.promise;
        });
      const original: ClassroomsCache = ClassroomsCache.fromJson(JSON.parse(classroomsText) as Record<string, Object>);
      model.classroomsCache = original;
      model.queryCampusID = '01';
      model.selectedBuildings = new Set<string>(['教1']);
      model.selectedSlots = new Set<number>([0]);
      const dates: string[] = CampusPublicClient.forecastDates(StrictDates.todayParts());
      const tomorrow: DateParts = StrictDates.addDays(StrictDates.todayParts(), 1);
      const weekday: number = StrictDates.weekdayMonday1(tomorrow);
      const termStart: string = StrictDates.formatDateParts(StrictDates.addDays(tomorrow, 1 - weekday));
      model.schedule = new ScheduleSnapshot('fixture-term', termStart, '', [
        new Course('fixture-course', 'Future course', '', '', '', [1], [], weekday, 2, 2, '', '')
      ]);
      model.selectClassroomDate(dates[1]);
      expect(model.classroomsCache === original).assertTrue();
      expect(model.classroomForecastLoading).assertTrue();
      expect(model.campusRooms().length).assertEqual(0);
      model.selectQueryCampus('04');
      expect(requests.length).assertEqual(2);
      requests[1].respond();
      await requests[1].promise;
      requests[0].respond();
      await requests[0].promise;
      expect(model.classroomForecast?.campus).assertEqual('沙河');
      expect(model.matchingRooms().length).assertEqual(1);
      expect(model.personalBusySlots().has(2)).assertTrue();
      model.toggleSlot(2);
      expect(model.selectedSlots.has(2)).assertFalse();
      model.toggleSlot(3);
      expect(model.matchingRooms().length).assertEqual(0);
      model.selectClassroomDate(dates[2]);
      requests[2].reject();
      await requests[2].promise.catch(() => {});
      expect(model.classroomForecastFailed).assertTrue();
      expect(model.classroomForecast).assertNull();
      model.selectClassroomDate(dates[0]);
      expect(model.classroomForecast).assertNull();
      expect(model.classroomsCache === original).assertTrue();
      expect(Array.from(model.selectedSlots).join(',')).assertEqual('0');
    });
    it('planner_coalesces_same_day_refreshes_and_restarts_future_forecast_at_shanghai_midnight', 0, async () => {
      const requests: ForecastResponse[] = [];
      let today: DateParts = new DateParts(2026, 12, 14);
      const model: AppModel = testModel(new RecordingFavoritePreferences('campus-clock-tests'),
        undefined, undefined, undefined, undefined, undefined, (campus: string, date: string): Promise<RoomForecast> => {
          const response: ForecastResponse = new ForecastResponse(campus, date);
          requests.push(response);
          return response.promise;
        }, (): DateParts => today);
      const original: ClassroomsCache = ClassroomsCache.fromJson(JSON.parse(classroomsText) as Record<string, Object>);
      model.classroomsCache = new ClassroomsCache(original.cacheVersion, '2026-12-14',
        original.fetchedAt, original.realtime, original.provider, original.campuses);
      expect(model.currentClassroomsCache()?.targetDate).assertEqual('2026-12-14');
      expect(model.classroomResultSource()).assertEqual('真实数据');

      model.selectClassroomDate('2026-12-21');
      expect(model.classroomResultSource()).assertEqual('');
      await model.refreshClassroomForecast();
      expect(requests.length).assertEqual(1);
      requests[0].respond();
      await requests[0].promise;
      expect(model.currentClassroomForecast()?.date).assertEqual('2026-12-21');
      expect(model.classroomResultSource()).assertEqual('推测');

      const firstRetry: Promise<void> = model.refreshClassroomForecast();
      requests[1].reject();
      await firstRetry;
      expect(model.classroomForecastFailed).assertTrue();
      expect(model.currentClassroomForecast()?.date).assertEqual('2026-12-21');

      const beforeMidnight: Promise<void> = model.refreshClassroomForecast();
      today = new DateParts(2026, 12, 15);
      expect(model.currentClassroomsCache()).assertNull();
      expect(model.currentClassroomForecast()).assertNull();
      expect(model.classroomResultSource()).assertEqual('');
      model.synchronizeClassroomQueryDay();
      expect(requests.length).assertEqual(4);
      requests[2].respond();
      await beforeMidnight;
      expect(model.currentClassroomForecast()).assertNull();
      expect(model.classroomForecastLoading).assertTrue();
      requests[3].respond();
      await requests[3].promise;
      expect(model.currentClassroomForecast()?.date).assertEqual('2026-12-21');
      expect(model.classroomResultSource()).assertEqual('推测');
      expect(model.classroomForecastFailed).assertFalse();

      today = new DateParts(2026, 12, 21);
      model.synchronizeClassroomQueryDay();
      expect(model.classroomForecastDate).assertEqual('');
      expect(model.currentClassroomForecast()).assertNull();
      expect(model.campusRooms().length).assertEqual(0);
    });
  });
}
