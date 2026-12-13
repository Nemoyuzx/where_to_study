import { JsonUtil } from './JsonUtil';
import { Course, ScheduleSnapshot, SlotMetadata } from './Models';
import { ScheduleLogic } from './ScheduleLogic';
import { DateParts, StrictDates } from './StrictDates';
import { Utf8 } from './Utf8';

export enum ScheduleShareErrorCode {
  invalid = 'WTS_SHARE_INVALID',
  tooLarge = 'WTS_SHARE_TOO_LARGE',
  empty = 'WTS_SHARE_EMPTY',
  duplicate = 'WTS_SHARE_DUPLICATE',
  storageFull = 'WTS_SHARE_STORAGE_FULL',
  storageFailed = 'WTS_SHARE_STORAGE_FAILED',
  cancelled = 'WTS_SHARE_CANCELLED',
  systemUnavailable = 'WTS_SHARE_SYSTEM_UNAVAILABLE',
  systemFailed = 'WTS_SHARE_SYSTEM_FAILED'
}

export class ScheduleShareError extends Error {
  readonly code: ScheduleShareErrorCode;

  constructor(code: ScheduleShareErrorCode) {
    super(code);
    this.code = code;
  }
}

export class ScheduleShareCourse {
  readonly name: string;
  readonly teacher: string;
  readonly room: string;
  readonly weekday: number;
  readonly startSlot: number;
  readonly endSlot: number;
  readonly weekNumbers: number[];

  constructor(name: string, teacher: string, room: string, weekday: number,
    startSlot: number, endSlot: number, weekNumbers: number[]) {
    this.name = name;
    this.teacher = teacher;
    this.room = room;
    this.weekday = weekday;
    this.startSlot = startSlot;
    this.endSlot = endSlot;
    this.weekNumbers = weekNumbers;
  }
}

export class ScheduleShareDocument {
  readonly termStartDate: string;
  readonly courses: ScheduleShareCourse[];

  constructor(termStartDate: string, courses: ScheduleShareCourse[]) {
    this.termStartDate = termStartDate;
    this.courses = courses;
  }
}

export class ScheduleShareCodec {
  static readonly prefix: string = 'WTS1:';
  static readonly maximumTextLength: number = 128 * 1024;
  static readonly maximumCourses: number = 512;
  static readonly maximumFieldLength: number = 128;

  static isShareableCourse(course: Course): boolean {
    if (!ScheduleShareCodec.isOrdinaryCourse(course)) { return false; }
    try {
      ScheduleShareCodec.normalizedCourse(ScheduleShareCodec.copyCourse(course));
      return true;
    } catch (e) {
      return false;
    }
  }

  static encode(snapshot: ScheduleSnapshot): string {
    const courses: ScheduleShareCourse[] = snapshot.courses.filter(
      (course: Course): boolean => ScheduleShareCodec.isOrdinaryCourse(course))
      .map((course: Course): ScheduleShareCourse => ScheduleShareCodec.copyCourse(course));
    return ScheduleShareCodec.encodeDocument(new ScheduleShareDocument(snapshot.termStartDate, courses));
  }

  static decode(text: string): ScheduleShareDocument {
    ScheduleShareCodec.checkTextLength(text);
    const input: string = text.trim();
    if (!input.startsWith(ScheduleShareCodec.prefix) || /[\r\n\u2028\u2029]/.test(input)) {
      throw new ScheduleShareError(ScheduleShareErrorCode.invalid);
    }
    const root: Record<string, Object> | null = JsonUtil.parseObject(input.substring(ScheduleShareCodec.prefix.length));
    if (root === null || Object.keys(root).length !== 3 ||
      root['v'] !== 1 || typeof root['start'] !== 'string' || !Array.isArray(root['courses'])) {
      throw new ScheduleShareError(ScheduleShareErrorCode.invalid);
    }
    const start: string = root['start'] as string;
    ScheduleShareCodec.termStart(start);
    const rows: Object[] = root['courses'] as Object[];
    ScheduleShareCodec.checkCourseCount(rows.length);
    // Reject repeated (including escaped) member names that JSON.parse
    // otherwise silently replaces. Root and row shapes are checked separately.
    let members: number = 0;
    let quoted: boolean = false;
    for (let i: number = ScheduleShareCodec.prefix.length; i < input.length; i++) {
      const c: string = input[i];
      if (quoted && c === '\\') { i++; }
      else if (c === '"') { quoted = !quoted; }
      else if (!quoted && c === ':') { members++; }
    }
    if (members !== 3 + rows.length * 7) {
      throw new ScheduleShareError(ScheduleShareErrorCode.invalid);
    }
    const courses: ScheduleShareCourse[] = [];
    for (const raw of rows) {
      const row: Record<string, Object> = JsonUtil.record(raw);
      if (Object.keys(row).length !== 7 || typeof row['n'] !== 'string' || typeof row['t'] !== 'string' ||
        typeof row['r'] !== 'string' || typeof row['d'] !== 'number' || typeof row['s'] !== 'number' ||
        typeof row['e'] !== 'number' || !Array.isArray(row['w'])) {
        throw new ScheduleShareError(ScheduleShareErrorCode.invalid);
      }
      const rawWeeks: Object[] = row['w'] as Object[];
      if (rawWeeks.length > 53) { throw new ScheduleShareError(ScheduleShareErrorCode.invalid); }
      const weeks: number[] = [];
      for (const week of rawWeeks) {
        if (typeof week !== 'number') { throw new ScheduleShareError(ScheduleShareErrorCode.invalid); }
        weeks.push(week as number);
      }
      courses.push(ScheduleShareCodec.normalizedCourse(new ScheduleShareCourse(row['n'] as string,
        row['t'] as string, row['r'] as string, row['d'] as number, row['s'] as number, row['e'] as number, weeks)));
    }
    return new ScheduleShareDocument(start, courses);
  }

  static encodeDocument(document: ScheduleShareDocument): string {
    ScheduleShareCodec.termStart(document.termStartDate);
    ScheduleShareCodec.checkCourseCount(document.courses.length);
    const rows: Record<string, Object>[] = document.courses.map((course: ScheduleShareCourse): Record<string, Object> =>
      ScheduleShareCodec.wireCourse(ScheduleShareCodec.normalizedCourse(course)));
    const root: Record<string, Object> = { 'v': 1, 'start': document.termStartDate, 'courses': rows };
    const text: string = ScheduleShareCodec.prefix + JSON.stringify(root);
    ScheduleShareCodec.checkTextLength(text);
    return text;
  }

  // The local duplicate check is independent of the sender's ordering and the recipient's label.
  static signature(document: ScheduleShareDocument): string {
    const rows: string[] = document.courses.map((course: ScheduleShareCourse): string =>
      JSON.stringify(ScheduleShareCodec.wireCourse(ScheduleShareCodec.normalizedCourse(course))));
    return document.termStartDate + '\n' + rows.sort().join('\n');
  }

  static coursesOn(document: ScheduleShareDocument, date: DateParts, identity: string = 'local'): Course[] {
    const start: DateParts = ScheduleShareCodec.termStart(document.termStartDate);
    const week: number = ScheduleLogic.weekNumber(date, start);
    if (week < 1 || week > 53) { return []; }
    const weekday: number = StrictDates.weekdayMonday1(date);
    const dateKey: string = StrictDates.formatDateParts(date);
    const result: Course[] = [];
    for (let index = 0; index < document.courses.length; index++) {
      const row: ScheduleShareCourse = document.courses[index];
      if (row.weekday !== weekday || !row.weekNumbers.includes(week)) { continue; }
      const firstSlot: SlotMetadata = SlotMetadata.defaults[row.startSlot];
      const lastSlot: SlotMetadata = SlotMetadata.defaults[row.endSlot];
      result.push(new Course('shared.' + identity + '.' + index.toString(), row.name, row.teacher, row.room, '',
        row.weekNumbers.slice(), [], row.weekday, row.startSlot, row.endSlot,
        firstSlot.label + '-' + lastSlot.label + '节', firstSlot.start + '-' + lastSlot.end, '',
        'shared-course', dateKey));
    }
    return result;
  }

  static isValidField(value: string): boolean {
    if (value.length > ScheduleShareCodec.maximumFieldLength || /[\u0000-\u001f\u007f-\u009f\u2028\u2029]/.test(value)) {
      return false;
    }
    for (let index = 0; index < value.length; index++) {
      const unit: number = value.charCodeAt(index);
      if (unit >= 0xd800 && unit <= 0xdbff) {
        const low: number = value.charCodeAt(++index);
        if (!(low >= 0xdc00 && low <= 0xdfff)) { return false; }
      } else if (unit >= 0xdc00 && unit <= 0xdfff) {
        return false;
      }
    }
    return true;
  }

  private static isOrdinaryCourse(course: Course): boolean {
    return course.eventDate.length === 0 && (course.eventKind.length === 0 || course.eventKind === 'course');
  }

  private static copyCourse(course: Course): ScheduleShareCourse {
    return new ScheduleShareCourse(course.name, course.teacher, course.room, course.weekday,
      course.startSlot, course.endSlot, course.weekNumbers);
  }

  private static normalizedCourse(course: ScheduleShareCourse): ScheduleShareCourse {
    if (!ScheduleShareCodec.isValidField(course.name) || course.name.trim().length === 0 ||
      !ScheduleShareCodec.isValidField(course.teacher) || !ScheduleShareCodec.isValidField(course.room) ||
      !Number.isInteger(course.weekday) || course.weekday < 1 || course.weekday > 7 ||
      !Number.isInteger(course.startSlot) || !Number.isInteger(course.endSlot) ||
      course.startSlot < 0 || course.endSlot >= SlotMetadata.defaults.length || course.startSlot > course.endSlot ||
      course.weekNumbers.length === 0 || course.weekNumbers.some(
        (week: number): boolean => !Number.isInteger(week) || week < 1 || week > 53)) {
      throw new ScheduleShareError(ScheduleShareErrorCode.invalid);
    }
    const weeks: number[] = Array.from(new Set<number>(course.weekNumbers))
      .sort((a: number, b: number): number => a - b);
    return new ScheduleShareCourse(course.name, course.teacher, course.room, course.weekday,
      course.startSlot, course.endSlot, weeks);
  }

  private static wireCourse(course: ScheduleShareCourse): Record<string, Object> {
    return {
      'n': course.name, 't': course.teacher, 'r': course.room, 'd': course.weekday,
      's': course.startSlot, 'e': course.endSlot, 'w': course.weekNumbers
    };
  }

  private static termStart(value: string): DateParts {
    const date: DateParts | null = StrictDates.parseDateString(value);
    if (date === null || date.year < 2000 || date.year > 2099 || StrictDates.weekdayMonday1(date) !== 1) {
      throw new ScheduleShareError(ScheduleShareErrorCode.invalid);
    }
    return date;
  }

  private static checkCourseCount(count: number): void {
    if (count === 0) { throw new ScheduleShareError(ScheduleShareErrorCode.empty); }
    if (count > ScheduleShareCodec.maximumCourses) { throw new ScheduleShareError(ScheduleShareErrorCode.tooLarge); }
  }

  private static checkTextLength(text: string): void {
    if (text.length > ScheduleShareCodec.maximumTextLength ||
      Utf8.bytes(text).length > ScheduleShareCodec.maximumTextLength) {
      throw new ScheduleShareError(ScheduleShareErrorCode.tooLarge);
    }
  }
}
