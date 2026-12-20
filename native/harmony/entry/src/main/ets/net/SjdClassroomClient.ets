// 与 iOS 端 ClassroomClient.swift 的 SJDClassroomClient + SJDClassroomParser 对应：
// 当天实时空教室获取与解析。
import { CampusInfo, ClassroomDefaults, ClassroomsCache } from '../common/Models';
import { StrictDates } from '../common/StrictDates';
import { Credentials } from '../store/CredentialStore';
import { ClassroomClientError } from './SjdErrors';
import { SJDAPIClient } from './SjdApi';
import { SJDClassroomParser } from './parsers/SjdClassroomParser';

export interface ClassroomFetching {
  fetch(credentials: Credentials | null, targetDate: string, isCurrent: () => boolean, campusID?: string): Promise<ClassroomsCache>;
}
export class SJDClassroomClient {
  private readonly api: SJDAPIClient;

  constructor(api: SJDAPIClient = new SJDAPIClient()) {
    this.api = api;
  }

  async fetch(credentials: Credentials, targetDate: string, campusID?: string): Promise<ClassroomsCache> {
    const today: string = StrictDates.formatDateParts(StrictDates.todayParts());
    if (targetDate !== today) {
      throw ClassroomClientError.service('空教室实时接口仅支持当天查询。');
    }
    const campuses: CampusInfo[] = ClassroomDefaults.campuses.filter((campus: CampusInfo): boolean =>
      campusID === undefined || campus.id === campusID);
    if (campuses.length === 0) {
      throw ClassroomClientError.service('未找到指定的校区信息。');
    }
    return await this.api.withSession(credentials, async (token: string): Promise<ClassroomsCache> => {
      const results: string[] = await Promise.all(campuses.map((campus: CampusInfo): Promise<string> =>
        this.api.classrooms(token, campus.id)));
      const payloads: Map<string, string> = new Map<string, string>();
      campuses.forEach((campus: CampusInfo, index: number): void => {
        payloads.set(campus.id, results[index]);
      });
      return SJDClassroomParser.parse(payloads, targetDate, StrictDates.formatFetchedAt(Date.now()), campusID);
    });
  }
}
