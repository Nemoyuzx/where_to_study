import { util } from '@kit.ArkTS';
import { http } from '@kit.NetworkKit';
import { ClassroomsCache } from '../common/Models';
import { StrictDates } from '../common/StrictDates';
import { Credentials } from '../store/CredentialStore';
import { SessionInvalidatedError } from './AuthenticatedSession';
import { ClassroomFetching, SJDClassroomClient } from './SjdClassroomClient';
import { ClassroomClientError } from './SjdErrors';
import { PublicClassroomParser } from './parsers/PublicClassroomParser';

class PublicClassroomFlight {
  readonly day: string;
  readonly result: Promise<ClassroomsCache>;
  private readonly requesters: Array<() => boolean> = [];

  constructor(day: string, result: Promise<ClassroomsCache>, requester: () => boolean) {
    this.day = day;
    this.result = result;
    this.requesters.push(requester);
  }

  canJoin(day: string): boolean {
    return this.day === day && this.requesters.some((requester: () => boolean): boolean => requester());
  }

  join(requester: () => boolean): void {
    this.requesters.push(requester);
  }
}

export class TodayClassroomClient implements ClassroomFetching {
  static readonly publicURL: string = 'https://where-to-study.cn/api/classrooms';
  private static readonly maximumPublicBytes: number = 2 * 1024 * 1024;

  private readonly school: (credentials: Credentials, date: string, campusID?: string) => Promise<ClassroomsCache>;
  private readonly website: (date: string) => Promise<ClassroomsCache>;
  private readonly today: () => string;
  private publicFlight: PublicClassroomFlight | null = null;

  constructor(
    school: (credentials: Credentials, date: string, campusID?: string) => Promise<ClassroomsCache> =
      (credentials: Credentials, date: string, campusID?: string): Promise<ClassroomsCache> =>
        new SJDClassroomClient().fetch(credentials, date, campusID),
    website: (date: string) => Promise<ClassroomsCache> = TodayClassroomClient.fromWebsite,
    today: () => string = (): string => StrictDates.formatDateParts(StrictDates.todayParts())
  ) {
    this.school = school;
    this.website = website;
    this.today = today;
  }

  async fetch(credentials: Credentials | null, targetDate: string, isCurrent: () => boolean,
    campusID?: string): Promise<ClassroomsCache> {
    TodayClassroomClient.requireCurrent(isCurrent);
    if (targetDate !== this.today()) {
      throw ClassroomClientError.service('空教室实时接口仅支持当天查询。');
    }
    const requestCurrent: () => boolean = (): boolean => isCurrent() && targetDate === this.today();

    if (credentials !== null && credentials.account.trim().length > 0 && credentials.password.length > 0) {
      try {
        const cache: ClassroomsCache = await this.school(credentials, targetDate, campusID);
        TodayClassroomClient.requireCurrent(requestCurrent);
        return cache;
      } catch (e) {
        if (e instanceof SessionInvalidatedError) { throw e; }
        TodayClassroomClient.requireCurrent(requestCurrent);
      }
    }

    try {
      const cache: ClassroomsCache = await this.publicResult(targetDate, requestCurrent);
      TodayClassroomClient.requireCurrent(requestCurrent);
      return cache;
    } catch (e) {
      TodayClassroomClient.requireCurrent(requestCurrent);
      throw ClassroomClientError.service('空教室暂时无法获取，请稍后重试。');
    }
  }

  private publicResult(day: string, isCurrent: () => boolean): Promise<ClassroomsCache> {
    TodayClassroomClient.requireCurrent(isCurrent);
    const active: PublicClassroomFlight | null = this.publicFlight;
    // Only the anonymous complete snapshot is shared. A retired request cannot
    // become the source for a new request after the last current caller leaves.
    if (active !== null && active.canJoin(day)) {
      active.join(isCurrent);
      return active.result;
    }
    const flight: PublicClassroomFlight = new PublicClassroomFlight(day, this.website(day), isCurrent);
    this.publicFlight = flight;
    const release: () => void = (): void => {
      if (this.publicFlight === flight) { this.publicFlight = null; }
    };
    flight.result.then(release, release);
    return flight.result;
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
