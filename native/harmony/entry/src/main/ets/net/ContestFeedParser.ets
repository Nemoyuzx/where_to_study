// Pure Contest DDL validation and indexing, shared by the UI client and the task pool.
import { JsonUtil } from '../common/JsonUtil';
import { StrictDates } from '../common/StrictDates';

export enum PublicDeadlineKind {
  competition = 'competition',
  conference = 'conference',
  journalSpecialIssue = 'journal_special_issue',
  summerCamp = 'summer_camp',
  hackathon = 'hackathon',
  preAdmission = 'pre_admission',
  custom = 'custom'
}

export enum PublicDeadlineSource {
  contestDDL = 'contest_ddl',
  schoolNotice = 'school_notice',
  custom = 'custom'
}

export class PublicDeadlineKindInfo {
  static fromWireValue(value: string): PublicDeadlineKind | null {
    if (value === PublicDeadlineKind.competition) {
      return PublicDeadlineKind.competition;
    }
    if (value === PublicDeadlineKind.conference) {
      return PublicDeadlineKind.conference;
    }
    if (value === PublicDeadlineKind.journalSpecialIssue) {
      return PublicDeadlineKind.journalSpecialIssue;
    }
    if (value === PublicDeadlineKind.summerCamp) {
      return PublicDeadlineKind.summerCamp;
    }
    if (value === PublicDeadlineKind.hackathon) {
      return PublicDeadlineKind.hackathon;
    }
    if (value === PublicDeadlineKind.preAdmission) {
      return PublicDeadlineKind.preAdmission;
    }
    if (value === PublicDeadlineKind.custom) {
      return PublicDeadlineKind.custom;
    }
    return null;
  }

  static title(kind: PublicDeadlineKind): string {
    if (kind === PublicDeadlineKind.competition) {
      return '学科竞赛';
    }
    if (kind === PublicDeadlineKind.conference) {
      return '学术会议';
    }
    if (kind === PublicDeadlineKind.journalSpecialIssue) {
      return '期刊专题';
    }
    if (kind === PublicDeadlineKind.summerCamp) {
      return '夏令营';
    }
    if (kind === PublicDeadlineKind.hackathon) {
      return '黑客松';
    }
    if (kind === PublicDeadlineKind.preAdmission) {
      return '预推免';
    }
    return '自定义日程';
  }
}

export class PublicDeadlineSourceInfo {
  static fromWireValue(value: string): PublicDeadlineSource | null {
    if (value === PublicDeadlineSource.contestDDL) {
      return PublicDeadlineSource.contestDDL;
    }
    if (value === PublicDeadlineSource.schoolNotice) {
      return PublicDeadlineSource.schoolNotice;
    }
    if (value === PublicDeadlineSource.custom) {
      return PublicDeadlineSource.custom;
    }
    return null;
  }
}

export class PublicDeadlineItem {
  readonly id: string;
  readonly name: string;
  readonly kind: PublicDeadlineKind;
  readonly source: PublicDeadlineSource;
  readonly deadline: string;
  readonly organizer: string | null;
  readonly officialURL: string | null;
  readonly sourceName: string | null;
  readonly sourceHomepage: string | null;
  readonly categories: string[];
  readonly tags: string[];
  readonly level: string | null;
  readonly location: string | null;
  readonly description: string | null;
  readonly eligibility: string | null;
  readonly notes: string | null;
  readonly archived: boolean;
  readonly upstreamSourceType: string | null;
  readonly sourceAuthority: number | null;

  constructor(id: string, name: string, kind: PublicDeadlineKind,
    source: PublicDeadlineSource, deadline: string,
    organizer: string | null, officialURL: string | null,
    sourceName: string | null = null, sourceHomepage: string | null = null,
    categories: string[] = [], tags: string[] = [], level: string | null = null,
    location: string | null = null, description: string | null = null,
    eligibility: string | null = null, notes: string | null = null,
    archived: boolean = false, upstreamSourceType: string | null = null,
    sourceAuthority: number | null = null) {
    this.id = id;
    this.name = name;
    this.kind = kind;
    this.source = source;
    this.deadline = deadline;
    this.organizer = organizer;
    this.officialURL = officialURL;
    this.sourceName = sourceName;
    this.sourceHomepage = sourceHomepage;
    this.categories = categories;
    this.tags = tags;
    this.level = level;
    this.location = location;
    this.description = description;
    this.eligibility = eligibility;
    this.notes = notes;
    this.archived = archived;
    this.upstreamSourceType = upstreamSourceType;
    this.sourceAuthority = sourceAuthority;
  }
}

export class PublicDeadlineMetadataValues {
  static stringArray(value: Object | undefined | null, maximumItems: number = 40): string[] {
    const result: string[] = [];
    const seen: Set<string> = new Set<string>();
    for (const raw of JsonUtil.array(value)) {
      if (typeof raw !== 'string') {
        continue;
      }
      const normalized: string = (raw as string).trim();
      if (normalized.length === 0 || normalized.length > 120 || seen.has(normalized)) {
        continue;
      }
      seen.add(normalized);
      result.push(normalized);
      if (result.length >= maximumItems) {
        break;
      }
    }
    return result;
  }

  static boundedString(source: Record<string, Object>, key: string,
    maximumLength: number = 4000): string | null {
    const value: string | null = CalendarResponseValues.optionalString(source, key);
    return value !== null && value.length <= maximumLength ? value : null;
  }
}

export class CalendarDailyInfoError extends Error {
  constructor(message: string) {
    super(message);
  }
}

export class ContestFeedMetadata {
  private static readonly timestamp: RegExp = new RegExp(
    '^\\d{4}-\\d{2}-\\d{2}T(?:[01]\\d|2[0-3]):[0-5]\\d:[0-5]\\d' +
      '(?:\\.\\d+)?(?:Z|[+-](?:[01]\\d|2[0-3]):[0-5]\\d)$');

  static generatedAtMillis(payload: string): number {
    return ContestFeedMetadata.fromRoot(JsonUtil.parseObject(payload));
  }

  static fromRoot(root: Record<string, Object> | null): number {
    if (root === null || root['schema_version'] !== '1.4' ||
      root['timezone'] !== 'Asia/Shanghai' || !Array.isArray(root['items']) ||
      (root['items'] as Object[]).length > 5000) {
      throw new CalendarDailyInfoError('Contest DDL 数据结构不正确。');
    }
    const generatedAt: Object | undefined = root['generated_at'];
    if (typeof generatedAt !== 'string' || !ContestFeedMetadata.timestamp.test(generatedAt as string)) {
      throw new CalendarDailyInfoError('Contest DDL 更新时间格式不正确。');
    }
    const timestamp: number = new Date(generatedAt as string).getTime();
    if (!Number.isFinite(timestamp)) {
      throw new CalendarDailyInfoError('Contest DDL 更新时间格式不正确。');
    }
    return timestamp;
  }
}


export interface ContestFeedResult {
  generatedAtMillis: number;
  itemsByDate: Map<string, PublicDeadlineItem[]>;
}

export class ContestFeedParser {
  static readonly rfc3339: RegExp = new RegExp(
    '^\\d{4}-\\d{2}-\\d{2}T(?:[01]\\d|2[0-3]):[0-5]\\d:[0-5]\\d' +
      '(?:\\.\\d+)?(?:Z|[+-](?:[01]\\d|2[0-3]):[0-5]\\d)$');

  static parseVersioned(payload: string, maximumItemsPerDay: number): ContestFeedResult {
    const root: Record<string, Object> | null = JsonUtil.parseObject(payload);
    const generatedAtMillis: number = ContestFeedMetadata.fromRoot(root);
    return { generatedAtMillis: generatedAtMillis,
      itemsByDate: ContestFeedParser.index(root as Record<string, Object>, maximumItemsPerDay) };
  }

  static parseIndex(payload: string, maximumItemsPerDay: number): Map<string, PublicDeadlineItem[]> {
    let root: Object;
    try {
      root = JSON.parse(payload) as Object;
    } catch (e) {
      throw new CalendarDailyInfoError('DDL 数据格式不正确。');
    }
    return ContestFeedParser.index(root, maximumItemsPerDay);
  }

  private static index(root: Object, maximumItemsPerDay: number): Map<string, PublicDeadlineItem[]> {
    const records: Object[] = ContestFeedParser.extractRecords(root);
    const indexed: Map<string, PublicDeadlineItem[]> = new Map<string, PublicDeadlineItem[]>();
    for (const raw of records) {
      const record: Record<string, Object> = JsonUtil.record(raw);
      const kindValue: string | null = CalendarResponseValues.firstString(
        record, ['event_type', 'eventType', 'type']);
      const kind: PublicDeadlineKind | null = kindValue === null ? null :
        PublicDeadlineKindInfo.fromWireValue(kindValue);
      const id: string | null = CalendarResponseValues.firstString(record, ['id', 'event_id', 'eventId']);
      const name: string | null = CalendarResponseValues.firstString(
        record, ['name', 'title', 'event_name']);
      const deadline: string | null = CalendarResponseValues.firstString(
        record, ['primary_deadline', 'primaryDeadline', 'deadline', 'end_time']);
      if (kind === null || id === null || name === null || deadline === null ||
        !ContestFeedParser.rfc3339.test(deadline)) {
        continue;
      }
      const date: string = deadline.substring(0, 10);
      if (StrictDates.parseDateString(date) === null) {
        continue;
      }
      const items: PublicDeadlineItem[] = indexed.get(date) ?? [];
      if (items.length >= maximumItemsPerDay) {
        continue;
      }
      const rawURL: string | null = CalendarResponseValues.firstString(
        record, ['official_url', 'officialUrl', 'url']);
      const officialURL: string | null = rawURL !== null &&
        ContestFeedParser.isTrustedOfficialURL(rawURL) ? rawURL : null;
      const sourceRecord: Record<string, Object> = JsonUtil.record(record['source']);
      const rawSourceHomepage: string | null = CalendarResponseValues.firstString(
        sourceRecord, ['url', 'homepage']);
      const sourceHomepage: string | null = rawSourceHomepage !== null &&
        ContestFeedParser.isTrustedOfficialURL(rawSourceHomepage) ?
        rawSourceHomepage : null;
      const sourceAuthorityValue: number = CalendarResponseValues.optionalNumber(
        sourceRecord['authority'], -1);
      items.push(new PublicDeadlineItem(
        id, name, kind, PublicDeadlineSource.contestDDL, deadline,
        CalendarResponseValues.firstString(record, ['organizer', 'host']), officialURL,
        PublicDeadlineMetadataValues.boundedString(sourceRecord, 'name', 120), sourceHomepage,
        PublicDeadlineMetadataValues.stringArray(record['categories']),
        PublicDeadlineMetadataValues.stringArray(record['tags']),
        PublicDeadlineMetadataValues.boundedString(record, 'level', 120),
        PublicDeadlineMetadataValues.boundedString(record, 'location', 240),
        PublicDeadlineMetadataValues.boundedString(record, 'description'),
        PublicDeadlineMetadataValues.boundedString(record, 'eligibility', 500),
        PublicDeadlineMetadataValues.boundedString(record, 'notes'),
        JsonUtil.bool(record['archived'], false),
        PublicDeadlineMetadataValues.boundedString(sourceRecord, 'source_type', 80),
        sourceAuthorityValue >= 0 && sourceAuthorityValue <= 100 ? sourceAuthorityValue : null));
      indexed.set(date, items);
    }
    indexed.forEach((items: PublicDeadlineItem[], date: string): void => {
      ContestFeedParser.sortItems(items);
      indexed.set(date, items);
    });
    return indexed;
  }

  static sortItems(items: PublicDeadlineItem[]): void {
    items.sort((lhs: PublicDeadlineItem, rhs: PublicDeadlineItem): number => {
      if (lhs.deadline !== rhs.deadline) {
        return lhs.deadline < rhs.deadline ? -1 : 1;
      }
      return lhs.name < rhs.name ? -1 : (lhs.name > rhs.name ? 1 : 0);
    });
  }

  private static extractRecords(root: Object): Object[] {
    if (Array.isArray(root)) {
      return root as Object[];
    }
    const source: Record<string, Object> = JsonUtil.record(root);
    for (const key of ['items', 'records', 'data']) {
      const direct: Object[] = JsonUtil.array(source[key]);
      if (direct.length > 0 || Array.isArray(source[key])) {
        return direct;
      }
      const nested: Record<string, Object> = JsonUtil.record(source[key]);
      for (const nestedKey of ['items', 'records']) {
        const records: Object[] = JsonUtil.array(nested[nestedKey]);
        if (records.length > 0 || Array.isArray(nested[nestedKey])) {
          return records;
        }
      }
    }
    return [];
  }

  static isTrustedOfficialURL(value: string): boolean {
    if (!value.startsWith('https://')) {
      return false;
    }
    const rest: string = value.substring('https://'.length);
    const slash: number = rest.indexOf('/');
    const authority: string = slash < 0 ? rest : rest.substring(0, slash);
    return authority.length > 0 && authority.indexOf('@') < 0;
  }
}

export class CalendarResponseValues {
  static normalized(value: string): string | null {
    const normalized: string = value.trim();
    return normalized.length > 0 ? normalized : null;
  }

  static optionalString(source: Record<string, Object>, key: string): string | null {
    const raw: Object | undefined = source[key];
    if (typeof raw === 'string') {
      return CalendarResponseValues.normalized(raw as string);
    }
    if (typeof raw === 'number') {
      return (raw as number).toString();
    }
    return null;
  }

  static requiredString(source: Record<string, Object>, key: string, message: string): string {
    const value: string | null = CalendarResponseValues.optionalString(source, key);
    if (value === null) {
      throw new CalendarDailyInfoError(message);
    }
    return value;
  }

  static firstString(source: Record<string, Object>, keys: string[]): string | null {
    for (const key of keys) {
      const value: string | null = CalendarResponseValues.optionalString(source, key);
      if (value !== null) {
        return value;
      }
    }
    return null;
  }

  static optionalNumber(value: Object | undefined, fallback: number): number {
    if (typeof value === 'number') {
      return value as number;
    }
    if (typeof value === 'string') {
      const parsed: number = Number(value as string);
      return Number.isFinite(parsed) ? parsed : fallback;
    }
    return fallback;
  }
}
