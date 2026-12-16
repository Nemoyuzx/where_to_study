import { util } from '@kit.ArkTS';
import { http } from '@kit.NetworkKit';
import { ClassroomsCache } from '../common/Models';
import { StrictDates } from '../common/StrictDates';
import { Credentials } from '../store/CredentialStore';
import { SessionInvalidatedError } from './AuthenticatedSession';
import { ClassroomFetching, SJDClassroomClient } from './SjdClassroomClient';
import { ClassroomClientError } from './SjdErrors';
import { PublicClassroomParser } from './parsers/PublicClassroomParser';

export class TodayClassroomClient implements ClassroomFetching {
  static readonly publicURL: string = 'https://where-to-study.cn/api/classrooms';
  private static readonly maximumPublicBytes: number = 2 * 1024 * 1024;

  private readonly school: (credentials: Credentials, date: string) => Promise<ClassroomsCache>;
  private readonly website: (date: string) => Promise<ClassroomsCache>;

  constructor(
    school: (credentials: Credentials, date: string) => Promise<ClassroomsCache> =
      (credentials: Credentials, date: string): Promise<ClassroomsCache> => new SJDClassroomClient().fetch(credentials, date),
    website: (date: string) => Promise<ClassroomsCache> = TodayClassroomClient.fromWebsite
  ) {
    this.school = school;
    this.website = website;
  }

  async fetch(credentials: Credentials | null, targetDate: string, isCurrent: () => boolean): Promise<ClassroomsCache> {
    TodayClassroomClient.requireCurrent(isCurrent);
    if (targetDate !== StrictDates.formatDateParts(StrictDates.todayParts())) {
      throw ClassroomClientError.service('空教室实时接口仅支持当天查询。');
    }

    if (credentials !== null && credentials.account.trim().length > 0 && credentials.password.length > 0) {
      try {
        const cache: ClassroomsCache = await this.school(credentials, targetDate);
        TodayClassroomClient.requireCurrent(isCurrent);
        return cache;
      } catch (e) {
        if (e instanceof SessionInvalidatedError) { throw e; }
        TodayClassroomClient.requireCurrent(isCurrent);
      }
    }

    try {
      const cache: ClassroomsCache = await this.website(targetDate);
      TodayClassroomClient.requireCurrent(isCurrent);
      return cache;
    } catch (e) {
      TodayClassroomClient.requireCurrent(isCurrent);
      throw ClassroomClientError.service('空教室暂时无法获取，请稍后重试。');
    }
  }

  private static requireCurrent(isCurrent: () => boolean): void {
    if (!isCurrent()) { throw new SessionInvalidatedError(); }
  }

  private static async fromWebsite(targetDate: string): Promise<ClassroomsCache> {
    const client: http.HttpRequest = http.createHttp();
    try {
      const response: http.HttpResponse = await client.request(TodayClassroomClient.publicURL, {
        method: http.RequestMethod.GET,
        header: { 'Accept': 'application/json' },
        usingCache: false,
        connectTimeout: 8000,
        readTimeout: 12000,
        expectDataType: http.HttpDataType.ARRAY_BUFFER,
        maxRedirects: 0,
        maxLimit: TodayClassroomClient.maximumPublicBytes
      });
      const data: Object | undefined = response.result;
      if (response.responseCode !== 200 || !(data instanceof ArrayBuffer) ||
        data.byteLength > TodayClassroomClient.maximumPublicBytes) {
        throw ClassroomClientError.service('空教室服务返回的数据格式不正确。');
      }
      const body: string = util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(data));
      return PublicClassroomParser.parse(body, targetDate);
    } finally {
      client.destroy();
    }
  }
}
