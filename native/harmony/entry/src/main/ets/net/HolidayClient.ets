// 与 iOS 端 HolidayClient.swift 对应的节假日数据源客户端：
// 严格校验响应年份、区域、日期、名称与类型，映射 public_holiday/transfer_workday
// 到本地契约，未知类型不写入；另含 2026 年离线兜底数据。
import { http } from '@kit.NetworkKit';
import { HolidayDefaults, HolidaysSnapshot } from '../common/Models';
import { StrictDates } from '../common/StrictDates';
import { AppMeta } from '../common/AppMeta';
import { HolidayClientError, HolidaySourceLimits, HolidayYearUnpublishedError } from './SjdErrors';
import { HttpRequestSpec, HttpResult, HttpUtil } from './HttpUtil';
import { HolidayAnnualCoverage, HolidaySourceParser } from './parsers/HolidaySourceParser';
export interface HolidayFetching {
  fetch(year: number): Promise<HolidaysSnapshot>;
}

export class HolidayClient implements HolidayFetching {
  private readonly source: string | null;

  constructor(source: string | null = null) {
    this.source = source;
  }

  async fetch(year: number): Promise<HolidaysSnapshot> {
    if (!HolidayDefaults.supportsYear(year)) {
      throw HolidayClientError.service('节假日年份不在支持范围内。');
    }
    const source: string = this.source ?? HolidayDefaults.sourceForYear(year);
    const url: string = source + '/' + year.toString() + '.json';
    const spec: HttpRequestSpec = new HttpRequestSpec();
    spec.method = http.RequestMethod.GET;
    spec.connectTimeoutMs = 20000;
    spec.readTimeoutMs = 20000;
    spec.maxBytes = HolidaySourceLimits.maximumPayloadBytes;
    spec.maxRedirects = 2;
    spec.headers['Accept'] = 'application/json';
    spec.headers['User-Agent'] = AppMeta.holidayUserAgent;
    const result: HttpResult = await HttpUtil.perform(url, spec, HolidayClient.sourceHost);
    if (result.statusCode === 404 && year >= HolidayDefaults.firstLatestYear) {
      throw new HolidayYearUnpublishedError();
    }
    if (result.statusCode < 200 || result.statusCode > 299) {
      throw HolidayClientError.service('节假日数据源返回错误，HTTP ' + result.statusCode.toString() + '。');
    }
    const snapshot: HolidaysSnapshot = HolidaySourceParser.parse(
      result.body, year, source, StrictDates.formatFetchedAt(Date.now()));
    if (!HolidayAnnualCoverage.isComplete(snapshot)) {
      if (year >= HolidayDefaults.firstLatestYear) { throw new HolidayYearUnpublishedError(); }
      throw HolidayClientError.service('节假日数据暂不可用');
    }
    return snapshot;
  }

  // unpkg resolves @latest with a same-host relative redirect; HttpUtil validates every hop.
  private static readonly sourceHost: string = 'unpkg.com';
}
