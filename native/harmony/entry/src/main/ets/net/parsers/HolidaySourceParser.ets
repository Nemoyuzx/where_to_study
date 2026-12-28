// 节假日数据源响应解析与离线兜底（纯模块，无平台依赖，可被主机侧单元测试引用）。
// 与 iOS 端 HolidaySourceParser / HolidayOfflineFallback 一一对应。
import { HolidayDefaults, HolidayItem, HolidaysSnapshot } from '../../common/Models';
import { StrictDates, DateParts } from '../../common/StrictDates';
import { JsonUtil } from '../../common/JsonUtil';
import { HolidayClientError, HolidaySourceLimits, HolidayYearUnpublishedError } from '../SjdErrors';
import { Utf8 } from '../../common/Utf8';

export class HolidaySourceParser {
  static parse(data: string, year: number, source: string, fetchedAt: string): HolidaysSnapshot {
    if (!HolidayDefaults.supportsYear(year)) {
      throw HolidayClientError.service('节假日年份不在支持范围内。');
    }
    if (Utf8.bytes(data).length > HolidaySourceLimits.maximumPayloadBytes) {
      throw HolidayClientError.service('节假日数据响应过大。');
    }
    const payload: Record<string, Object> | null = JsonUtil.parseObject(data);
    if (payload === null) {
      throw HolidayClientError.service('节假日数据格式不正确。');
    }
    const payloadYear: number = JsonUtil.number(payload['year']);
    if (payloadYear !== year) {
      throw HolidayClientError.service('节假日数据年份与请求不一致。');
    }
    const region: string = JsonUtil.string(payload['region']);
    if (region !== 'CN') {
      throw HolidayClientError.service('节假日数据区域不正确。');
    }
    if (!Array.isArray(payload['dates'])) {
      throw HolidayClientError.service('节假日数据格式不正确。');
    }
    const dates: Object[] = JsonUtil.array(payload['dates']);
    if (dates.length > HolidaySourceLimits.maximumRecords) {
      throw HolidayClientError.service('节假日数据记录过多。');
    }
    const items: HolidayItem[] = [];
    const seen: Set<string> = new Set<string>();
    for (const rawItem of dates) {
      const item: Record<string, Object> = JsonUtil.record(rawItem);
      // date 与 type 为必填字段（对应 Swift Codable 的非可选属性）。
      if (item['date'] === undefined || item['type'] === undefined) {
        throw HolidayClientError.service('节假日数据格式不正确。');
      }
      let name: string = JsonUtil.string(item['name_cn']).trim();
      if (name.length === 0) {
        name = JsonUtil.string(item['name']).trim();
      }
      if (name.length === 0) {
        throw HolidayClientError.service('节假日名称不能为空。');
      }
      if (HolidaySourceParser.codePointLength(name) > HolidaySourceLimits.maximumNameLength) {
        throw HolidayClientError.service('节假日名称过长。');
      }
      const dateParts: DateParts | null = StrictDates.parseDateString(JsonUtil.string(item['date']));
      if (dateParts === null) {
        throw HolidayClientError.service('节假日数据日期格式不正确。');
      }
      if (dateParts.year !== year) {
        throw HolidayClientError.service('节假日数据包含其他年份的日期。');
      }
      const date: string = StrictDates.formatDateParts(dateParts);
      if (year >= HolidayDefaults.firstLatestYear && seen.has(date)) {
        throw HolidayClientError.service('节假日数据格式不正确。');
      }
      seen.add(date);
      const type: string | null = HolidaySourceParser.normalizedType(JsonUtil.string(item['type']));
      if (type === null) {
        continue;
      }
      if (items.length >= HolidaySourceLimits.maximumExpandedItems) {
        throw HolidayClientError.service('节假日展开记录过多。');
      }
      items.push(new HolidayItem(date, name, type));
    }
    if (items.length === 0) {
      if (year >= HolidayDefaults.firstLatestYear) { throw new HolidayYearUnpublishedError(); }
      throw HolidayClientError.service('节假日数据没有可识别的法定节假日或调休记录。');
    }
    items.sort((lhs: HolidayItem, rhs: HolidayItem) => {
      if (lhs.date !== rhs.date) {
        return lhs.date < rhs.date ? -1 : 1;
      }
      if (lhs.type !== rhs.type) {
        return lhs.type < rhs.type ? -1 : 1;
      }
      return lhs.name < rhs.name ? -1 : (lhs.name > rhs.name ? 1 : 0);
    });
    return new HolidaysSnapshot(year, source, fetchedAt, items);
  }

  // 按 Unicode 码点计数（代理对算 1 个），对齐 Swift unicodeScalars.count（BUG-019 修复）。
  static codePointLength(value: string): number {
    let count: number = 0;
    for (let i = 0; i < value.length; i++) {
      count++;
      const code: number = value.charCodeAt(i);
      if (code >= 0xD800 && code <= 0xDBFF && i + 1 < value.length &&
        value.charCodeAt(i + 1) >= 0xDC00 && value.charCodeAt(i + 1) <= 0xDFFF) {
        i++;
      }
    }
    return count;
  }

  private static normalizedType(value: string): string | null {
    if (value === 'public_holiday') {
      return 'holiday';
    }
    if (value === 'transfer_workday') {
      return 'workday';
    }
    return null;
  }
}

class FallbackRange {
  readonly name: string;
  readonly startDate: string;
  readonly endDate: string;
  readonly type: string;

  constructor(name: string, startDate: string, endDate: string, type: string) {
    this.name = name;
    this.startDate = startDate;
    this.endDate = endDate;
    this.type = type;
  }
}

// 国务院办公厅公布的年度放假和调休日期。
export class HolidayOfflineFallback {
  static readonly source: string = 'https://www.gov.cn/yaowen/liebiao/202511/content_7047099.htm';
  static readonly source2027: string = 'https://www.gov.cn/zhengce/zhengceku/202611/content_7085102.htm';

  static snapshot(year: number, fetchedAt?: string): HolidaysSnapshot | null {
    if (year !== 2026 && year !== 2027) {
      return null;
    }
    const at: string = fetchedAt ?? (year === 2026 ? '2025-11-04T00:00:00+08:00' : '2026-11-05T00:00:00+08:00');
    const ranges: FallbackRange[] = year === 2026 ? [
      new FallbackRange('元旦', '2026-01-01', '2026-01-03', 'holiday'),
      new FallbackRange('元旦补班', '2026-01-04', '2026-01-04', 'workday'),
      new FallbackRange('春节补班', '2026-02-14', '2026-02-14', 'workday'),
      new FallbackRange('春节', '2026-02-15', '2026-02-23', 'holiday'),
      new FallbackRange('春节补班', '2026-02-28', '2026-02-28', 'workday'),
      new FallbackRange('清明节', '2026-04-04', '2026-04-06', 'holiday'),
      new FallbackRange('劳动节', '2026-05-01', '2026-05-05', 'holiday'),
      new FallbackRange('劳动节补班', '2026-05-09', '2026-05-09', 'workday'),
      new FallbackRange('端午节', '2026-06-19', '2026-06-21', 'holiday'),
      new FallbackRange('中秋节', '2026-09-25', '2026-09-27', 'holiday'),
      new FallbackRange('国庆节补班', '2026-09-20', '2026-09-20', 'workday'),
      new FallbackRange('国庆节', '2026-10-01', '2026-10-07', 'holiday'),
      new FallbackRange('国庆节补班', '2026-10-10', '2026-10-10', 'workday')
    ] : [
      new FallbackRange('元旦', '2027-01-01', '2027-01-03', 'holiday'),
      new FallbackRange('春节补班', '2027-01-31', '2027-01-31', 'workday'),
      new FallbackRange('春节', '2027-02-05', '2027-02-13', 'holiday'),
      new FallbackRange('春节补班', '2027-02-14', '2027-02-14', 'workday'),
      new FallbackRange('清明节', '2027-04-03', '2027-04-05', 'holiday'),
      new FallbackRange('劳动节', '2027-05-01', '2027-05-05', 'holiday'),
      new FallbackRange('劳动节补班', '2027-05-08', '2027-05-08', 'workday'),
      new FallbackRange('端午节', '2027-06-09', '2027-06-09', 'holiday'),
      new FallbackRange('中秋节', '2027-09-15', '2027-09-15', 'holiday'),
      new FallbackRange('国庆节补班', '2027-09-26', '2027-09-26', 'workday'),
      new FallbackRange('国庆节', '2027-10-01', '2027-10-07', 'holiday'),
      new FallbackRange('国庆节补班', '2027-10-09', '2027-10-09', 'workday')
    ];
    const items: HolidayItem[] = [];
    for (const range of ranges) {
      const start: DateParts | null = StrictDates.parseDateString(range.startDate);
      const end: DateParts | null = StrictDates.parseDateString(range.endDate);
      if (start === null || end === null) {
        return null;
      }
      const startDay: number = StrictDates.epochDay(start.year, start.month, start.day);
      const endDay: number = StrictDates.epochDay(end.year, end.month, end.day);
      if (startDay > endDay) {
        return null;
      }
      for (let day = startDay; day <= endDay; day++) {
        const parts: DateParts = StrictDates.partsFromEpochDay(day);
        items.push(new HolidayItem(StrictDates.formatDateParts(parts), range.name, range.type));
      }
    }
    return new HolidaysSnapshot(year, year === 2026 ? HolidayOfflineFallback.source : HolidayOfflineFallback.source2027,
      at, items);
  }
}

export class HolidayAnnualCoverage {
  static isComplete(snapshot: HolidaysSnapshot): boolean {
    if (!HolidayDefaults.supportsYear(snapshot.year) || snapshot.items.length === 0) { return false; }
    if (snapshot.year < 2026) { return true; }
    const types: Map<string, string> = new Map<string, string>();
    let holidays: number = 0;
    for (const item of snapshot.items) {
      const day: DateParts | null = StrictDates.parseDateString(item.date);
      if (day === null || day.year !== snapshot.year || types.has(item.date) ||
        (item.type !== 'holiday' && item.type !== 'workday')) { return false; }
      types.set(item.date, item.type);
      if (item.type === 'holiday') { holidays++; }
    }
    const baseline: HolidaysSnapshot | null = HolidayOfflineFallback.snapshot(snapshot.year);
    if (baseline !== null) {
      return types.size === baseline.items.length && baseline.items.every((item: HolidayItem): boolean =>
        types.get(item.date) === item.type);
    }
    const prefix: string = snapshot.year.toString() + '-';
    return holidays >= 11 && ['01-01', '05-01', '10-01'].every((day: string): boolean =>
      types.get(prefix + day) === 'holiday');
  }
}
