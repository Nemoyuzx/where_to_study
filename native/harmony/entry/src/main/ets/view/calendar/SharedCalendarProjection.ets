import { Course } from '../../common/Models';
import { AppLanguage } from '../../common/AppLocalization';
import { ScheduleSharingLocalization } from '../../common/ScheduleSharingLocalization';
import { CoursePeriodEnd, ScheduleLogic } from '../../common/ScheduleLogic';
import { ScheduleShareCodec } from '../../common/ScheduleShare';
import { DateParts, StrictDates } from '../../common/StrictDates';
import { SharedScheduleRecord } from '../../store/SharedScheduleStore';

export class SharedCalendarCourse {
  readonly id: string;
  readonly owner: string;
  readonly course: Course;
  readonly startMinute: number;
  readonly endMinute: number;
  readonly periodEnds: CoursePeriodEnd[];

  constructor(id: string, owner: string, course: Course, startMinute: number, endMinute: number) {
    this.id = id;
    this.owner = owner;
    this.course = course;
    this.startMinute = startMinute;
    this.endMinute = endMinute;
    this.periodEnds = ScheduleLogic.coursePeriodEnds(course);
  }
}

export class SharedCalendarBlock {
  readonly entries: SharedCalendarCourse[];
  readonly startMinute: number;
  readonly endMinute: number;
  readonly conflictsWithPersonal: boolean;
  readonly breakMinutes: number[];

  constructor(entries: SharedCalendarCourse[], startMinute: number, endMinute: number, conflictsWithPersonal: boolean) {
    this.entries = entries;
    this.startMinute = startMinute;
    this.endMinute = endMinute;
    this.conflictsWithPersonal = conflictsWithPersonal;
    const minutes: Set<number> = new Set<number>();
    for (const entry of entries) {
      for (const end of entry.periodEnds.slice(0, -1)) { minutes.add(end.minute); }
    }
    this.breakMinutes = Array.from(minutes).sort((left: number, right: number) => left - right);
  }
}

export class SharedCalendarProjection {
  private cachedRecords: SharedScheduleRecord[] | null = null;
  private readonly cachedDates: Map<string, SharedCalendarCourse[]> = new Map<string, SharedCalendarCourse[]>();

  coursesOn(records: SharedScheduleRecord[], date: DateParts): SharedCalendarCourse[] {
    if (records !== this.cachedRecords) {
      this.cachedDates.clear();
      this.cachedRecords = records;
    }
    const day: string = StrictDates.formatDateParts(date);
    const cached: SharedCalendarCourse[] | undefined = this.cachedDates.get(day);
    if (cached !== undefined) { return cached; }

    const result: SharedCalendarCourse[] = [];
    for (const record of records) {
      if (!record.enabled) { continue; }
      const courses: Course[] = ScheduleShareCodec.coursesOn(record.document, date, record.id);
      courses.forEach((course: Course, index: number): void => {
        const start: number | null = ScheduleLogic.startMinute(course);
        const end: number | null = ScheduleLogic.endMinute(course);
        if (start !== null && end !== null && start < end) {
          result.push(new SharedCalendarCourse(record.id + '.' + day + '.' + index.toString(),
            record.title, course, start, end));
        }
      });
    }
    result.sort((left: SharedCalendarCourse, right: SharedCalendarCourse): number =>
      left.startMinute - right.startMinute || left.endMinute - right.endMinute || left.id.localeCompare(right.id));
    if (this.cachedDates.size >= 84) { this.cachedDates.clear(); }
    this.cachedDates.set(day, result);
    return result;
  }

  // Concurrent friends share one selectable block. The block's detail keeps every occurrence and its source.
  static blocks(entries: SharedCalendarCourse[], personal: Course[]): SharedCalendarBlock[] {
    const blocks: SharedCalendarBlock[] = [];
    let group: SharedCalendarCourse[] = [];
    let end: number = 0;
    for (const entry of entries) {
      if (group.length > 0 && end <= entry.startMinute) {
        blocks.push(SharedCalendarProjection.block(group, end, personal));
        group = [];
      }
      end = group.length === 0 ? entry.endMinute : Math.max(end, entry.endMinute);
      group.push(entry);
    }
    if (group.length > 0) { blocks.push(SharedCalendarProjection.block(group, end, personal)); }
    return blocks;
  }

  private static block(entries: SharedCalendarCourse[], endMinute: number, personal: Course[]): SharedCalendarBlock {
    const startMinute: number = entries[0].startMinute;
    const conflicts: boolean = personal.some((course: Course): boolean =>
      SharedCalendarProjection.hasCourseVisualOverlap(course, startMinute, endMinute));
    return new SharedCalendarBlock(entries, startMinute, endMinute, conflicts);
  }

  static hasCourseVisualOverlap(course: Course, startMinute: number, endMinute: number): boolean {
    const start: number | null = ScheduleLogic.startMinute(course);
    const end: number | null = ScheduleLogic.endMinute(course);
    // A short exam card remains tall enough to read and tap.
    return start !== null && end !== null && start < end && start < endMinute &&
      startMinute < Math.max(end, start + 34);
  }

  static title(language: AppLanguage): string {
    return ScheduleSharingLocalization.text(language, '好友课表', 'Shared classes', '好友課表');
  }

  static noPersonalClasses(language: AppLanguage): string {
    return ScheduleSharingLocalization.text(language, '暂无个人课程', 'No personal classes', '暫無個人課程');
  }

  static countLabel(count: number, language: AppLanguage): string {
    return ScheduleSharingLocalization.text(language, '好友课程 {count} 门', 'Shared classes: {count}',
      '好友課程 {count} 門').replace('{count}', count.toString());
  }

  static shortLabel(language: AppLanguage): string {
    return ScheduleSharingLocalization.text(language, '友', 'F', '友');
  }

  static friendLabel(language: AppLanguage): string {
    return ScheduleSharingLocalization.text(language, '好友', 'Friend', '好友');
  }

  static laneWidth(dayWidth: number, compact: boolean): number {
    return Math.min(dayWidth * (compact ? 0.32 : 0.36), 184);
  }

  static calendarLabel(entry: SharedCalendarCourse): string { return entry.owner + ' · ' + entry.course.name; }
}
