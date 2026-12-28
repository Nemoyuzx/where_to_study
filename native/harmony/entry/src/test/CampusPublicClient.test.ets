import { describe, it, expect } from '@ohos/hypium';
import { CampusPublicClient, CampusService, CampusServiceHours, CampusServicesSnapshot, ClassroomForecastCalendar,
  RoomForecast } from
  '../main/ets/net/CampusPublicClient';
import { DateParts, StrictDates } from '../main/ets/common/StrictDates';
import { CampusClassrooms, ClassroomsCache, Course, HolidayDayState, ScheduleSnapshot } from '../main/ets/common/Models';
import { AppModel } from '../main/ets/model/AppModel';
import { RecordingFavoritePreferences, testModel } from './FavoriteDeadlineLimit.test';
import { classroomsText } from './fixtures/classrooms';
import { CampusServicesSession } from '../main/ets/view/CampusServicesSession';
import { CampusServiceTimeline } from '../main/ets/view/CampusServiceTimeline';
import { CampusWeather, CampusWeatherDay, WeatherFetching } from '../main/ets/net/DailyInfoClient';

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
  const target: DateParts = StrictDates.parseDateString(date) as DateParts;
  const today: string = StrictDates.formatDateParts(StrictDates.addDays(target, -1));
  return CampusPublicClient.parseForecast('{"campus_name":"' + campus + '","date":"' + date + '","today":"' + today +
    '","is_holiday":' + holiday.toString() + ',"observed_at":null,"observed_slots":[],' +
    '"sample_dates":["2026-12-01"],"rooms":[{"building":"教1","room":"101","size":100,' +
    '"available_slots":[0,3,14,4],"unavailable_slots":[1,3],"predicted_slots":[0,1,2,3]}]}', campus, date, today);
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
  respond(holiday: boolean = false): void { this.finish(forecastFixture(this.campus, this.date, holiday)); }
  respondWithoutData(): void { this.finish(new RoomForecast(this.campus, this.date, false, [])); }
  reject(): void { this.fail(new Error('offline forecast fixture')); }
}

function weatherForDay(campusID: string, day: DateParts, degrees: number = 2): CampusWeather {
  const days: CampusWeatherDay[] = [0, 1].map((offset: number): CampusWeatherDay =>
    new CampusWeatherDay(StrictDates.formatDateParts(StrictDates.addDays(day, offset)),
      '', '晴', '多云', degrees + 3, degrees - 4, null));
  return new CampusWeather(campusID, campusID === '01' ? '西土城' : '沙河',
    campusID === '01' ? '海淀区' : '昌平区', '晴', degrees, '12:00', days);
}

class PendingWeatherClient implements WeatherFetching {
  requests: Array<(value: CampusWeather) => void> = [];
  fetchWeather(campusID: string): Promise<CampusWeather> {
    return new Promise<CampusWeather>((resolve) => { this.requests.push(resolve); });
  }
}

class RecordingForecastWeather implements WeatherFetching {
  requests: string[] = [];
  async fetchWeather(campusID: string): Promise<CampusWeather> {
    this.requests.push(campusID);
    return weatherForDay(campusID, new DateParts(2026, 12, 14));
  }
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
    it('timeline_uses_a_common_scale_with_midnight_extension_and_adaptive_ticks', 0, () => {
      const snapshot: CampusServicesSnapshot = CampusPublicClient.parseServices(serviceFixture);
      const dining: CampusService = snapshot.entries[0];
      const earlier: CampusServicesSnapshot = CampusPublicClient.parseServices(serviceFixture.replace('07:00', '05:30'));
      expect(CampusServiceTimeline.start(snapshot.entries, [dining])).assertEqual(360);
      expect(CampusServiceTimeline.start(earlier.entries, [earlier.entries[1]])).assertEqual(300);
      expect(CampusServiceTimeline.start(snapshot.entries, snapshot.entries)).assertEqual(0);
      expect(CampusServiceTimeline.position(360, 360, 216)).assertEqual(0);
      expect(CampusServiceTimeline.position(900, 360, 216)).assertEqual(108);
      expect(CampusServiceTimeline.position(1440, 360, 216)).assertEqual(216);
      expect(CampusServiceTimeline.position(720, 0, 800)).assertEqual(400);
      expect(CampusServiceTimeline.position(0, 360, 216)).assertEqual(0);
      expect(CampusServiceTimeline.ticks(300, 320).join(',')).assertEqual('300,600,840,1080,1440');
      expect(CampusServiceTimeline.ticks(0, 160).join(',')).assertEqual('0,720,1440');
      expect(CampusServiceTimeline.ticks(360, 120).join(',')).assertEqual('360,1440');
      expect(CampusServiceTimeline.clock(0)).assertEqual('00:00');
      expect(CampusServiceTimeline.clock(1440)).assertEqual('24:00');
    });
    it('timeline_highlights_start_inclusively_end_exclusively_and_mutes_reference_hours', 0, () => {
      const snapshot: CampusServicesSnapshot = CampusPublicClient.parseServices(serviceFixture);
      const dining: CampusService = snapshot.entries[0];
      const shower: CampusService = snapshot.entries[1];
      expect(CampusServiceTimeline.meal(dining, dining.periods[0])).assertTrue();
      expect(CampusServiceTimeline.meal(shower, shower.periods[0])).assertFalse();
      expect(CampusServiceTimeline.active(dining.periods[0], 419, '开放中', false)).assertFalse();
      expect(CampusServiceTimeline.active(dining.periods[0], 420, '开放中', false)).assertTrue();
      expect(CampusServiceTimeline.active(dining.periods[0], 539, '开放中', false)).assertTrue();
      expect(CampusServiceTimeline.active(dining.periods[0], 540, '开放中', false)).assertFalse();
      expect(CampusServiceTimeline.active(dining.periods[0], 480, '待确认', true)).assertFalse();
      expect(CampusServiceTimeline.muted(dining, '2026-12-19', '未开放')).assertTrue();
      expect(CampusServiceTimeline.muted(dining, '2026-12-17', '待确认')).assertTrue();
      expect(CampusServiceTimeline.muted(dining, '2026-12-14', '未开放')).assertFalse();
      expect(CampusServiceTimeline.displayPeriods(dining, '2026-12-19').length).assertEqual(1);
      expect(CampusServiceTimeline.displayPeriods(shower, '2026-12-19')[0].start).assertEqual('10:00');
      const weekdayFacility: CampusService = new CampusService('西土城', '生活场馆', '设施', '场馆', '',
        [shower.periods[0]], false, false, false, '', '');
      expect(CampusServiceTimeline.displayPeriods(weekdayFacility, '2026-12-19').length).assertEqual(0);
      const locationOnly: CampusService = new CampusService('西土城', '商铺', '位置待确认', '商店', '',
        [], false, false, true, '', '');
      expect(CampusServiceTimeline.hasPeriods([locationOnly], '2026-12-14')).assertFalse();
      expect(CampusServiceTimeline.hasPeriods([locationOnly, dining], '2026-12-14')).assertTrue();
      expect(CampusServiceTimeline.hasPeriods([dining], '2026-12-19')).assertTrue();
      expect(CampusServiceTimeline.hasPeriods([weekdayFacility], '2026-12-19')).assertFalse();
      expect(CampusServiceTimeline.mealColor(false)).assertEqual('#228568');
      expect(CampusServiceTimeline.continuousColor(true)).assertEqual('#82B1EC');
      expect(CampusServiceTimeline.momentColor(true)).assertEqual('#FFB46D');
    });
    it('service_clock_ticks_align_with_the_next_server_minute', 0, () => {
      expect(CampusServicesSession.millisUntilNextMinute(Date.parse('2026-12-14T15:59:30.250Z')))
        .assertEqual(29750);
      expect(CampusServicesSession.millisUntilNextMinute(Date.parse('2026-12-14T16:00:00Z')))
        .assertEqual(60000);
      expect(CampusServicesSession.millisUntilNextMinute(Date.parse('2026-12-14T15:59:59.999Z')))
        .assertEqual(1);
    });
    it('library_service_rows_keep_their_continuous_hours_and_category', 0, () => {
      const fixture: string = serviceFixture.replace('"selfService":true}',
        '"selfService":true},{"category":"图书馆","place":"图书馆","name":"自习室",' +
        '"location":"图书馆二层","hours":[{"start":"07:00","end":"23:00"}]}');
      const snapshot: CampusServicesSnapshot = CampusPublicClient.parseServices(fixture);
      const library: CampusService = snapshot.entries[3];
      expect(CampusServiceHours.categories.includes('图书馆')).assertTrue();
      expect(library.category).assertEqual('图书馆');
      expect(library.name).assertEqual('自习室');
      expect(library.periods[0].start).assertEqual('07:00');
      expect(CampusServiceTimeline.meal(library, library.periods[0])).assertFalse();
      const now: number = Date.parse('2026-12-14T01:10:00Z');
      expect(CampusServiceHours.state(snapshot, library, '2026-12-14', 420, now, HolidayDayState.ordinary)).assertEqual('开放中');
      expect(CampusServiceHours.state(snapshot, library, '2026-12-14', 1380, now, HolidayDayState.ordinary)).assertEqual('未开放');
    });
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
      expect(CampusServiceHours.state(snapshot, dining, '2026-12-14', 480, now, HolidayDayState.ordinary)).assertEqual('开放中');
      expect(CampusServiceHours.state(snapshot, dining, '2026-12-14', 540, now, HolidayDayState.ordinary)).assertEqual('未开放');
      expect(CampusServiceHours.state(snapshot, dining, '2026-12-19', 480, now, HolidayDayState.ordinary)).assertEqual('未开放');
      expect(CampusServiceHours.state(snapshot, dining, '2026-12-17', 480, now, HolidayDayState.ordinary)).assertEqual('待确认');
      expect(CampusServiceHours.state(snapshot, dining, '2026-12-14', 480, now + 14400000, HolidayDayState.ordinary)).assertEqual('待确认');
      expect(CampusServiceHours.state(snapshot, store, '2026-12-14', 360, now, HolidayDayState.ordinary)).assertEqual('开放中');
      expect(CampusServiceHours.state(snapshot, store, '2027-01-01', 480, now, HolidayDayState.holiday)).assertEqual('待确认');
      expect(CampusServiceHours.state(snapshot, store, '2026-12-14', 480, now, HolidayDayState.unknown))
        .assertEqual('待确认');
      expect(CampusServiceHours.state(snapshot, store, '2026-12-14', 480, now, HolidayDayState.holiday))
        .assertEqual('待确认');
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
      const dates: string[] = ClassroomForecastCalendar.dates(new DateParts(2026, 12, 14));
      expect(dates.join(',')).assertEqual(
        '2026-12-14,2026-12-15,2026-12-16,2026-12-17,2026-12-18,2026-12-19,2026-12-20,2026-12-21');
      const future: RoomForecast = forecastFixture('西土城', '2026-12-15');
      expect(future.rooms[0].availableSlots.join(',')).assertEqual('0');
      expect(forecastFixture('西土城', '2026-12-15', true).rooms.length).assertEqual(0);
      let rejected: boolean = false;
      try {
        await CampusPublicClient.forecast('西土城&unsafe=1', dates[1]);
      } catch (e) { rejected = true; }
      expect(rejected).assertTrue();
      const empty: RoomForecast = CampusPublicClient.parseForecast('{"campus_name":"沙河","date":"2026-12-15",' +
        '"today":"2026-12-14","is_holiday":false,"observed_at":null,"observed_slots":[],"sample_dates":[],"rooms":[]}',
        '沙河', '2026-12-15', '2026-12-14');
      expect(empty.rooms.length).assertEqual(0);
    });
    it('forecast_response_must_match_the_captured_beijing_day', 0, () => {
      const body: string = '{"campus_name":"沙河","date":"2026-12-16","today":"2026-12-14",' +
        '"is_holiday":false,"observed_at":null,"observed_slots":[],"sample_dates":[],"rooms":[]}';
      expect(CampusPublicClient.parseForecast(body, '沙河', '2026-12-16', '2026-12-14').date)
        .assertEqual('2026-12-16');
      for (const invalid of [body, body.replace('"today":"2026-12-14",', '')]) {
        let rejected: boolean = false;
        try { CampusPublicClient.parseForecast(invalid, '沙河', '2026-12-16', '2026-12-15'); }
        catch (e) { rejected = true; }
        expect(rejected).assertTrue();
      }
    });
    it('forecast_calendar_excludes_out_of_term_holidays_and_dates_outside_the_same_window', 0, () => {
      expect(ClassroomForecastCalendar.dates(new DateParts(2026, 9, 20)).join(',')).assertEqual('2026-09-20');
      expect(ClassroomForecastCalendar.dates(new DateParts(2026, 9, 21)).join(',')).assertEqual(
        '2026-09-21,2026-09-22,2026-09-23,2026-09-24,2026-09-28');
      expect(ClassroomForecastCalendar.dates(new DateParts(2026, 10, 1)).join(',')).assertEqual('2026-10-01');
      expect(ClassroomForecastCalendar.dates(new DateParts(2026, 12, 28)).join(',')).assertEqual(
        '2026-12-28,2026-12-29,2026-12-30,2026-12-31');
      expect(ClassroomForecastCalendar.dates(new DateParts(2027, 4, 2)).join(',')).assertEqual(
        '2027-04-02,2027-04-06,2027-04-07,2027-04-08,2027-04-09');
      expect(ClassroomForecastCalendar.dates(new DateParts(2027, 5, 4)).join(',')).assertEqual('2027-05-04');
      expect(ClassroomForecastCalendar.dates(new DateParts(2027, 6, 8)).includes('2027-06-09')).assertFalse();
      expect(ClassroomForecastCalendar.dates(new DateParts(2027, 6, 19)).join(',')).assertEqual(
        '2027-06-19,2027-06-20');
      expect(ClassroomForecastCalendar.dates(new DateParts(2028, 4, 2)).join(',')).assertEqual('2028-04-02');
    });
    it('planner_skips_periods_at_the_end_minute_and_keeps_ongoing_periods', 0, async () => {
      let minute: number = 8 * 60 + 44;
      const model: AppModel = testModel(new RecordingFavoritePreferences('past-periods-boundary'),
        undefined, undefined, undefined, undefined, undefined, undefined,
        (): DateParts => new DateParts(2026, 12, 14), (): number => minute);
      model.usePersonalSchedule = false;
      model.selectedSlots = new Set<number>([0, 1, 2]);
      expect(model.excludePastClassroomSlots).assertFalse();
      model.setExcludePastClassroomSlots(true);
      expect(model.selectedSlots.has(0)).assertTrue();

      minute++;
      model.synchronizePastClassroomSlots();
      expect(model.isPastClassroomSlot(0)).assertTrue();
      expect(model.selectedSlots.has(0)).assertFalse();
      model.toggleSlot(0);
      expect(model.selectedSlots.has(0)).assertFalse();

      minute = 9 * 60;
      model.selectFreeSlots();
      expect(model.selectedSlots.has(0)).assertFalse();
      expect(model.selectedSlots.has(1)).assertTrue();
      minute = 9 * 60 + 35;
      await model.refreshClassrooms();
      expect(model.selectedSlots.has(1)).assertFalse();
      expect(model.selectedSlots.has(2)).assertTrue();
      model.setExcludePastClassroomSlots(false);
      expect(model.isPastClassroomSlot(1)).assertFalse();
      model.toggleSlot(1);
      expect(model.selectedSlots.has(1)).assertTrue();
    });
    it('planner_keeps_the_past_period_filter_on_today_and_allows_every_future_period', 0, async () => {
      let day: DateParts = new DateParts(2026, 12, 14);
      let minute: number = 9 * 60 + 40;
      const model: AppModel = testModel(new RecordingFavoritePreferences('past-periods-future'),
        undefined, undefined, undefined, undefined, undefined, (campus: string, date: string): Promise<RoomForecast> =>
          Promise.resolve(forecastFixture(campus, date)), (): DateParts => day, (): number => minute);
      model.usePersonalSchedule = false;
      model.setExcludePastClassroomSlots(true);
      model.selectFreeSlots();
      expect(model.selectedSlots.has(0)).assertFalse();
      model.selectClassroomDate('2026-12-15');
      expect(model.isPastClassroomSlot(0)).assertFalse();
      expect(model.selectedSlots.has(0)).assertTrue();
      model.toggleSlot(0);
      expect(model.selectedSlots.has(0)).assertFalse();
      model.selectFreeSlots();
      expect(model.selectedSlots.size).assertEqual(model.slots.length);
      model.selectClassroomDate('2026-12-14');
      expect(model.selectedSlots.has(0)).assertFalse();
      expect(model.isPastClassroomSlot(0)).assertTrue();
      day = new DateParts(2026, 12, 15);
      minute = 0;
      model.synchronizeClassroomQueryDay();
      expect(model.isPastClassroomSlot(0)).assertFalse();
      expect(model.selectedSlots.has(0)).assertTrue();
    });
    it('planner_keeps_today_cache_and_ignores_an_old_forecast_when_campus_changes', 0, async () => {
      const today: DateParts = new DateParts(2026, 12, 14);
      const requests: ForecastResponse[] = [];
      const model: AppModel = testModel(new RecordingFavoritePreferences('campus-public-tests'),
        undefined, undefined, undefined, undefined, undefined, (campus: string, date: string): Promise<RoomForecast> => {
          const response: ForecastResponse = new ForecastResponse(campus, date);
          requests.push(response);
          return response.promise;
        }, (): DateParts => today);
      const original: ClassroomsCache = ClassroomsCache.fromJson(JSON.parse(classroomsText) as Record<string, Object>);
      model.classroomsCache = original;
      model.queryCampusID = '01';
      model.selectedBuildings = new Set<string>(['教1']);
      model.selectedSlots = new Set<number>([0]);
      const dates: string[] = model.classroomDateOptions();
      const tomorrow: DateParts = StrictDates.addDays(today, 1);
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
      expect(model.selectedBuildings.size).assertEqual(0);
      model.toggleBuilding('教1');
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
    it('planner_distinguishes_missing_forecast_from_zero_matches_and_hides_live_timestamp', 0, async () => {
      const today: DateParts = new DateParts(2026, 12, 14);
      const requests: ForecastResponse[] = [];
      const model: AppModel = testModel(new RecordingFavoritePreferences('forecast-summary-tests'),
        undefined, undefined, undefined, undefined, undefined,
        (campus: string, date: string): Promise<RoomForecast> => {
          const response: ForecastResponse = new ForecastResponse(campus, date);
          requests.push(response);
          return response.promise;
        }, (): DateParts => today);
      const target: string = model.classroomDateOptions()[1];
      model.selectClassroomDate(target);
      expect(model.classroomResultsAvailable()).assertFalse();
      expect(model.classroomFetchedAt()).assertEqual('');
      requests[0].respondWithoutData();
      await requests[0].promise;
      expect(model.classroomResultsAvailable()).assertFalse();
      const retry: Promise<void> = model.refreshClassroomForecast();
      requests[1].respond();
      await retry;
      model.selectedBuildings.clear();
      expect(model.classroomResultsAvailable()).assertTrue();
      expect(model.matchingRooms().length).assertEqual(0);
      expect(model.classroomFetchedAt()).assertEqual('');
      model.selectedBuildings.add('教1');
      model.selectedSlots = new Set<number>([0]);
      expect(model.classroomResultsAvailable()).assertTrue();
      expect(model.matchingRooms().length).assertEqual(1);
    });

    it('weather_uses_beijing_day_and_rejects_late_or_outdated_responses', 0, async () => {
      const before: DateParts = new DateParts(2026, 12, 31);
      const after: DateParts = new DateParts(2027, 1, 1);
      let day: DateParts = before;
      const weather: PendingWeatherClient = new PendingWeatherClient();
      const model: AppModel = testModel(new RecordingFavoritePreferences('weather-rollover'),
        undefined, undefined, undefined, undefined, undefined, undefined, (): DateParts => day,
        undefined, undefined, undefined, undefined, weather);
      model.weatherEnabled = true;
      model.loadWeather('01');
      model.loadWeather('04');
      weather.requests[0](weatherForDay('01', before));
      await Promise.resolve();
      model.loadWeather('01');
      expect(weather.requests.length).assertEqual(2);
      day = after;
      model.loadWeather('04');
      expect(model.weatherByCampus.has('01')).assertFalse();
      expect(weather.requests.length).assertEqual(3);
      weather.requests[1](weatherForDay('04', before));
      await Promise.resolve();
      expect(model.loadingWeatherCampuses.has('04')).assertTrue();
      expect(model.weatherByCampus.has('04')).assertFalse();
      weather.requests[2](weatherForDay('04', after, 8));
      await Promise.resolve();
      expect(model.weatherByCampus.get('04')?.currentTemperature).assertEqual(8);
      model.loadWeather('01');
      weather.requests[3](weatherForDay('01', before));
      await Promise.resolve();
      expect(model.weatherErrors.has('01')).assertTrue();
      expect(model.weatherByCampus.has('01')).assertFalse();
      model.loadWeather('01', true);
      weather.requests[4](weatherForDay('01', after, 11));
      await Promise.resolve();
      expect(model.weatherByCampus.get('01')?.currentTemperature).assertEqual(11);
      expect(model.weatherErrors.has('01')).assertFalse();
    });

    it('planner_reuses_fresh_forecasts_and_same_inflight_request_across_dates_without_weather_reload', 0, async () => {
      const requests: ForecastResponse[] = [];
      let now: number = 1000;
      const weather: RecordingForecastWeather = new RecordingForecastWeather();
      const today: DateParts = new DateParts(2026, 12, 14);
      const model: AppModel = testModel(new RecordingFavoritePreferences('forecast-revisit'),
        undefined, undefined, undefined, undefined, undefined,
        (campus: string, date: string): Promise<RoomForecast> => {
          const response: ForecastResponse = new ForecastResponse(campus, date);
          requests.push(response);
          return response.promise;
        }, (): DateParts => today, undefined, undefined, undefined, (): number => now, weather);
      model.queryCampusID = '01';
      model.weatherEnabled = true;
      model.loadWeather('01');
      await Promise.resolve();
      const weatherBefore: CampusWeather | undefined = model.weatherByCampus.get('01');
      expect(weatherBefore !== undefined).assertTrue();
      const dates: string[] = model.classroomDateOptions();
      model.selectClassroomDate(dates[1]);
      model.selectClassroomDate(dates[2]);
      model.selectClassroomDate(dates[1]);
      expect(requests.length).assertEqual(2);
      requests[1].respond();
      await requests[1].promise;
      expect(model.currentClassroomForecast()).assertNull();
      expect(model.classroomForecastLoading).assertTrue();
      requests[0].respond();
      await requests[0].promise;
      expect(model.currentClassroomForecast()?.date).assertEqual(dates[1]);
      expect(model.classroomForecastLoading).assertFalse();
      model.selectClassroomDate(dates[2]);
      expect(model.currentClassroomForecast()?.date).assertEqual(dates[2]);
      expect(model.classroomForecastLoading).assertFalse();
      model.selectClassroomDate(dates[0]);
      model.selectClassroomDate(dates[1]);
      expect(model.currentClassroomForecast()?.date).assertEqual(dates[1]);
      expect(requests.length).assertEqual(2);
      expect(weather.requests.join(',')).assertEqual('01');
      expect(model.weatherByCampus.get('01') === weatherBefore).assertTrue();

      now += 299999;
      model.selectClassroomDate(dates[2]);
      expect(requests.length).assertEqual(2);
      now += 1;
      model.selectClassroomDate(dates[1]);
      expect(requests.length).assertEqual(3);
      expect(model.currentClassroomForecast()?.date).assertEqual(dates[1]);
      requests[2].respond();
      await requests[2].promise;
      const force: Promise<void> = model.refreshClassroomForecast(true);
      expect(requests.length).assertEqual(4);
      requests[3].reject();
      await force;
      expect(model.classroomForecastFailed).assertTrue();
      expect(model.currentClassroomForecast()?.date).assertEqual(dates[1]);
      model.selectQueryCampus('04');
      expect(requests.length).assertEqual(5);
      expect(model.currentClassroomForecast()).assertNull();
      requests[4].respond();
      await requests[4].promise;
      expect(model.currentClassroomForecast()?.campus).assertEqual('沙河');
      model.selectQueryCampus('01');
      expect(requests.length).assertEqual(5);
      expect(model.currentClassroomForecast()?.campus).assertEqual('西土城');
    });

    it('server_holiday_from_an_unselected_request_removes_only_that_date', 0, async () => {
      const requests: ForecastResponse[] = [];
      const model: AppModel = testModel(new RecordingFavoritePreferences('holiday-unselected'),
        undefined, undefined, undefined, undefined, undefined,
        (campus: string, date: string): Promise<RoomForecast> => {
          const response: ForecastResponse = new ForecastResponse(campus, date);
          requests.push(response);
          return response.promise;
        }, (): DateParts => new DateParts(2026, 12, 14));
      const dates: string[] = model.classroomDateOptions();
      model.selectClassroomDate(dates[1]);
      model.selectClassroomDate(dates[2]);
      requests[0].respond(true);
      await requests[0].promise;
      expect(model.classroomDateOptions().includes(dates[1])).assertFalse();
      expect(model.classroomForecastDate).assertEqual(dates[2]);
      expect(model.classroomForecastLoading).assertTrue();
      requests[1].respond();
      await requests[1].promise;
      expect(model.currentClassroomForecast()?.date).assertEqual(dates[2]);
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
      const observedAt: string = '2026-12-14T09:00:00+08:00';
      model.classroomsCache = new ClassroomsCache(original.cacheVersion, '2026-12-14',
        observedAt, original.realtime, original.provider, original.campuses.map((campus: CampusClassrooms):
          CampusClassrooms => new CampusClassrooms(campus.campusID, campus.campusName,
          '2026-12-14', observedAt, campus.realtime, campus.provider, campus.rooms)));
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
    it('planner_skips_holiday_and_non_teaching_requests_and_returns_to_today_on_server_holiday', 0, async () => {
      const requests: ForecastResponse[] = [];
      let today: DateParts = new DateParts(2026, 12, 28);
      const model: AppModel = testModel(new RecordingFavoritePreferences('forecast-teaching-window'),
        undefined, undefined, undefined, undefined, undefined, (campus: string, date: string): Promise<RoomForecast> => {
          const response: ForecastResponse = new ForecastResponse(campus, date);
          requests.push(response);
          return response.promise;
        }, (): DateParts => today);
      model.selectClassroomDate('2027-01-01');
      model.selectClassroomDate('2027-01-04');
      expect(requests.length).assertEqual(0);
      model.selectClassroomDate('2026-12-29');
      expect(requests.length).assertEqual(1);
      requests[0].respond(true);
      await requests[0].promise;
      expect(model.classroomForecastDate).assertEqual('');
      expect(model.currentClassroomForecast()).assertNull();
      expect(model.classroomDateOptions().includes('2026-12-29')).assertFalse();
      model.selectClassroomDate('2026-12-29');
      expect(requests.length).assertEqual(1);
      today = new DateParts(2027, 1, 4);
      model.synchronizeClassroomQueryDay();
      model.selectClassroomDate('2027-01-05');
      expect(model.classroomDateOptions().join(',')).assertEqual('2027-01-04');
      expect(requests.length).assertEqual(1);
    });
  });
}
