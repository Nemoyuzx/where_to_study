import { Classroom, SlotMetadata } from '../common/Models';
import { DateParts, SHANGHAI_OFFSET_MS, StrictDates } from '../common/StrictDates';
import { JsonUtil } from '../common/JsonUtil';
import { FixedPublicJsonTransport } from './CalendarDailyInfoClient';

export class ServicePeriod {
  readonly start: string;
  readonly end: string;
  readonly label: string;
  readonly days: number[];
  constructor(start: string, end: string, label: string, days: number[]) {
    this.start = start;
    this.end = end;
    this.label = label;
    this.days = days;
  }
}

export class CampusService {
  readonly campus: string;
  readonly category: string;
  readonly name: string;
  readonly place: string;
  readonly aliases: string;
  readonly periods: ServicePeriod[];
  readonly weekdaysOnly: boolean;
  readonly selfService: boolean;
  readonly reference: boolean;
  readonly note: string;
  readonly source: string;

  constructor(campus: string, category: string, name: string, place: string, aliases: string,
    periods: ServicePeriod[], weekdaysOnly: boolean, selfService: boolean, reference: boolean,
    note: string, source: string) {
    this.campus = campus;
    this.category = category;
    this.name = name;
    this.place = place;
    this.aliases = aliases;
    this.periods = periods;
    this.weekdaysOnly = weekdaysOnly;
    this.selfService = selfService;
    this.reference = reference;
    this.note = note;
    this.source = source;
  }

  periodsOn(date: string): ServicePeriod[] {
    const parts: DateParts | null = StrictDates.parseDateString(date);
    if (parts === null) { return []; }
    const weekday: number = StrictDates.weekdayMonday1(parts);
    if (this.weekdaysOnly && weekday > 5) { return []; }
    return this.periods.filter((period: ServicePeriod): boolean =>
      period.days.length === 0 || period.days.includes(weekday % 7));
  }
}

export class CampusServiceNotice {
  readonly campus: string;
  readonly start: string;
  readonly end: string;
  constructor(campus: string, start: string, end: string) {
    this.campus = campus;
    this.start = start;
    this.end = end;
  }
}

export class CampusServicesSnapshot {
  readonly entries: CampusService[];
  readonly status: string;
  readonly serverTime: number;
  readonly checkedAt: number;
  readonly published: string;
  readonly notices: CampusServiceNotice[] | null;
  constructor(entries: CampusService[], status: string, serverTime: number, checkedAt: number, published: string,
    notices: CampusServiceNotice[] | null) {
    this.entries = entries;
    this.status = status;
    this.serverTime = serverTime;
    this.checkedAt = checkedAt;
    this.published = published;
    this.notices = notices;
  }
}

export class CampusServiceHours {
  static readonly categories: string[] = ['全部', '食堂', '商铺', '体育场馆', '生活场馆'];

  static minutes(time: string): number {
    return Number(time.substring(0, 2)) * 60 + Number(time.substring(3, 5));
  }

  static currentMinute(epoch: number): number {
    const local: Date = new Date(epoch + SHANGHAI_OFFSET_MS);
    return local.getUTCHours() * 60 + local.getUTCMinutes();
  }

  static currentDate(epoch: number): string {
    return StrictDates.formatFetchedAt(epoch).substring(0, 10);
  }

  static clock(minute: number): string {
    return Math.floor(minute / 60).toString().padStart(2, '0') + ':' + (minute % 60).toString().padStart(2, '0');
  }

  private static searchKey(value: string): string {
    return value.normalize('NFKC').toLowerCase().replace(/浴室/g, '澡堂')
      .replace(/([一二三四五六七八九0-9])(?:层|楼|f)/g, (_: string, number: string): string =>
        (number >= '0' && number <= '9' ? number : '〇一二三四五六七八九'.indexOf(number).toString()) + '层');
  }

  static matches(entry: CampusService, search: string): boolean {
    const query: string[] = CampusServiceHours.searchKey(search).trim().split(/\s+/).filter((word: string) => word.length > 0);
    const text: string = CampusServiceHours.searchKey(
      [entry.campus, entry.category, entry.place, entry.name, entry.aliases].join(' '));
    return query.every((word: string): boolean => text.includes(word));
  }

  private static regularDay(date: string): boolean {
    // 和官网的北邮校历常规供餐窗口一致。
    const term: boolean = (date >= '2026-09-14' && date <= '2027-01-15') ||
      (date >= '2027-03-01' && date <= '2027-07-16');
    return term && !date.endsWith('-01-01') &&
      !(date >= '2026-09-25' && date <= '2026-09-27') && !(date >= '2026-10-01' && date <= '2026-10-07');
  }

  static state(snapshot: CampusServicesSnapshot, entry: CampusService, date: string, minute: number, now: number): string {
    if (!CampusServiceHours.regularDay(date) || minute < 0 || minute >= 1440 || entry.periods.length === 0) {
      return '待确认';
    }
    if (entry.category === '食堂') {
      const age: number = now - snapshot.checkedAt;
      if (snapshot.status !== 'healthy' || !Number.isFinite(age) || age < -300000 || age > 10800000 ||
        date < snapshot.published || snapshot.notices === null ||
        snapshot.notices.some((notice: CampusServiceNotice): boolean =>
          (notice.campus.length === 0 || notice.campus === entry.campus) && date >= notice.start &&
          (notice.end.length === 0 || date <= notice.end))) {
        return '待确认';
      }
    }
    const periods: ServicePeriod[] = entry.periodsOn(date);
    if (periods.length === 0 && !entry.weekdaysOnly) { return '待确认'; }
    return entry.selfService || periods.some((period: ServicePeriod): boolean =>
      minute >= CampusServiceHours.minutes(period.start) && minute < CampusServiceHours.minutes(period.end)) ?
      '开放中' : '未开放';
  }
}

export class ClassroomForecastCalendar {
  private static readonly teachingWindows: string[][] = [
    ['2026-09-21', '2027-01-03'], ['2027-03-01', '2027-06-20']
  ];
  // 仅用于教室预测。国务院公布的 2026、2027 年放假安排中落在教学窗口内的日期。
  private static readonly holidays: string[][] = [
    ['2026-09-25', '2026-09-27'], ['2026-10-01', '2026-10-07'],
    ['2027-01-01', '2027-01-03'], ['2027-04-03', '2027-04-05'],
    ['2027-05-01', '2027-05-05'], ['2027-06-09', '2027-06-09']
  ];

  static dates(today: DateParts, serverHolidays: Set<string> = new Set<string>()): string[] {
    const first: string = StrictDates.formatDateParts(today);
    const dates: string[] = [first];
    const window: string[] | undefined = ClassroomForecastCalendar.teachingWindows.find(
      (range: string[]): boolean => first >= range[0] && first <= range[1]);
    if (window === undefined || ClassroomForecastCalendar.isHoliday(first, serverHolidays)) { return dates; }
    for (let offset = 1; offset <= 7; offset++) {
      const date: string = StrictDates.formatDateParts(StrictDates.addDays(today, offset));
      if (date > window[1]) { break; }
      if (!ClassroomForecastCalendar.isHoliday(date, serverHolidays)) { dates.push(date); }
    }
    return dates;
  }

  private static isHoliday(date: string, serverHolidays: Set<string>): boolean {
    return serverHolidays.has(date) || ClassroomForecastCalendar.holidays.some(
      (range: string[]): boolean => date >= range[0] && date <= range[1]);
  }
}

export class RoomForecast {
  readonly campus: string;
  readonly date: string;
  readonly holiday: boolean;
  readonly rooms: Classroom[];
  constructor(campus: string, date: string, holiday: boolean, rooms: Classroom[]) {
    this.campus = campus;
    this.date = date;
    this.holiday = holiday;
    this.rooms = rooms;
  }
}

export class CampusPublicClient {
  private static readonly host: string = 'where-to-study.cn';
  static readonly origin: string = 'https://where-to-study.cn';
  static readonly servicePage: string = 'https://where-to-study.cn/dining';

  static async services(): Promise<CampusServicesSnapshot> {
    const body: string = await FixedPublicJsonTransport.fetch(
      CampusPublicClient.origin + '/api/dining-hours', 'https', CampusPublicClient.host, 512 * 1024);
    return CampusPublicClient.parseServices(body);
  }

  static async forecast(campus: string, date: string): Promise<RoomForecast> {
    if ((campus !== '西土城' && campus !== '沙河') ||
      !ClassroomForecastCalendar.dates(StrictDates.todayParts()).slice(1).includes(date)) {
      throw new Error('空教室预测暂不可用');
    }
    const body: string = await FixedPublicJsonTransport.fetch(CampusPublicClient.origin +
      '/api/classrooms/forecast?campus=' + encodeURIComponent(campus) + '&date=' + encodeURIComponent(date),
      'https', CampusPublicClient.host, 2 * 1024 * 1024);
    return CampusPublicClient.parseForecast(body, campus, date);
  }

  static parseServices(body: string): CampusServicesSnapshot {
    const root: Record<string, Object> | null = JsonUtil.parseObject(body);
    if (root === null || !Array.isArray(root['campuses']) || root['schema_version'] !== '1.0' ||
      root['timeZone'] !== 'Asia/Shanghai') {
      throw new Error('服务时间暂不可用');
    }
    const serverTime: string = JsonUtil.string(root['serverTime']);
    const clock: number | null = StrictDates.parseFetchedAt(
      serverTime.replace(/(\d{2})\.\d{1,3}(Z|[+-]\d{2}:\d{2})$/, '$1$2'));
    const serverEpoch: number = Date.parse(serverTime);
    if (clock === null || !Number.isFinite(serverEpoch)) { throw new Error('服务时间暂不可用'); }
    const entries: CampusService[] = [];
    for (const raw of JsonUtil.array(root['campuses'])) {
      const row: Record<string, Object> = JsonUtil.record(raw);
      const campus: string = JsonUtil.string(row['campus']);
      if (campus !== '西土城' && campus !== '沙河') { continue; }
      for (const meal of JsonUtil.array(row['rows'])) {
        const item: Record<string, Object> = JsonUtil.record(meal);
        const name: string = JsonUtil.string(item['room']);
        if (name.length === 0) { continue; }
        entries.push(new CampusService(campus, '食堂', name, JsonUtil.string(item['hall']), '',
          CampusPublicClient.periods(item['periods']), JsonUtil.bool(item['weekdaysOnly']), false,
          false, '', ''));
      }
      for (const service of JsonUtil.array(row['services'])) {
        const item: Record<string, Object> = JsonUtil.record(service);
        const category: string = JsonUtil.string(item['category']);
        const place: string = JsonUtil.string(item['place']);
        if (!CampusServiceHours.categories.slice(2).includes(category) || place.length === 0) { continue; }
        entries.push(new CampusService(campus, category, JsonUtil.string(item['name'], place),
          [place, JsonUtil.string(item['location'])].filter((part: string): boolean => part.length > 0).join(' · '),
          JsonUtil.string(item['aliases']), CampusPublicClient.periods(item['hours']),
          false, JsonUtil.bool(item['selfService']), JsonUtil.bool(item['reference']),
          JsonUtil.string(item['note']), JsonUtil.string(JsonUtil.record(item['source'])['label'])));
      }
    }
    const review: Record<string, Object> = JsonUtil.record(root['noticeReview']);
    const notices: CampusServiceNotice[] | null = Array.isArray(review['candidates']) ?
      JsonUtil.array(review['candidates']).map((raw: Object): CampusServiceNotice => {
        const row: Record<string, Object> = JsonUtil.record(raw);
        return new CampusServiceNotice(JsonUtil.string(row['campus']),
          JsonUtil.string(row['start'], JsonUtil.string(row['published'])), JsonUtil.string(row['end']));
      }) : null;
    return new CampusServicesSnapshot(entries, JsonUtil.string(root['status']), serverEpoch,
      Date.parse(JsonUtil.string(root['checkedAt'])), JsonUtil.string(root['published']), notices);
  }

  private static periods(raw: Object | undefined): ServicePeriod[] {
    const result: ServicePeriod[] = [];
    for (const value of JsonUtil.array(raw)) {
      const row: Record<string, Object> = JsonUtil.record(value);
      const start: string = JsonUtil.string(row['start']);
      const end: string = JsonUtil.string(row['end']);
      const time: RegExp = /^(?:[01]\d|2[0-3]):[0-5]\d$/;
      if (!time.test(start) || !time.test(end) || start >= end) { continue; }
      const days: number[] = JsonUtil.numberArray(row['days']);
      if (row['days'] !== undefined && (days.length === 0 ||
        days.some((day: number): boolean => !Number.isInteger(day) || day < 0 || day > 6))) { continue; }
      result.push(new ServicePeriod(start, end, JsonUtil.string(row['meal'], JsonUtil.string(row['label'])),
        days));
    }
    return result;
  }

  static parseForecast(body: string, campus: string, date: string): RoomForecast {
    const root: Record<string, Object> | null = JsonUtil.parseObject(body);
    if (root === null || root['campus_name'] !== campus || root['date'] !== date ||
      !Array.isArray(root['rooms']) || !Array.isArray(root['sample_dates']) ||
      !Array.isArray(root['observed_slots']) || (root['observed_slots'] as Object[]).length !== 0 ||
      root['observed_at'] !== null || typeof root['is_holiday'] !== 'boolean') {
      throw new Error('空教室预测暂不可用');
    }
    const holiday: boolean = JsonUtil.bool(root['is_holiday']);
    const rooms: Classroom[] = [];
    const hasSamples: boolean = JsonUtil.array(root['sample_dates']).some((raw: Object): boolean => {
      const sample: string = JsonUtil.string(raw);
      return sample < date && StrictDates.parseDateString(sample) !== null;
    });
    const seen: Set<string> = new Set<string>();
    if (!holiday && hasSamples) {
      for (const raw of JsonUtil.array(root['rooms'])) {
        const row: Record<string, Object> = JsonUtil.record(raw);
        const building: string = JsonUtil.string(row['building']).trim();
        const room: string = JsonUtil.string(row['room']).trim();
        const id: string = building + '/' + room;
        if (building.length === 0 || room.length === 0 || seen.has(id)) { continue; }
        seen.add(id);
        const predicted: number[] = CampusPublicClient.slots(row['predicted_slots']);
        const available: number[] = CampusPublicClient.slots(row['available_slots']);
        const unavailable: number[] = CampusPublicClient.slots(row['unavailable_slots']);
        const free: number[] = predicted.filter((slot: number): boolean =>
          available.includes(slot) && !unavailable.includes(slot));
        rooms.push(new Classroom(id, building, room, building + ' ' + room,
          JsonUtil.nullableNumber(row['size']), '', free, 'forecast'));
      }
    }
    return new RoomForecast(campus, date, holiday, rooms);
  }

  private static slots(raw: Object | undefined): number[] {
    return JsonUtil.numberArray(raw)
      .filter((slot: number): boolean => Number.isInteger(slot) && slot >= 0 && slot < SlotMetadata.defaults.length);
  }
}
