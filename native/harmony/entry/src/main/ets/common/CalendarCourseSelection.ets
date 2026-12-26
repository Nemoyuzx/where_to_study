import { Course, ScheduleSnapshot } from './Models';
import { ScheduleLogic } from './ScheduleLogic';
import { ScheduleShareCodec, ScheduleShareCourse, ScheduleShareDocument } from './ScheduleShare';
import { DateParts, StrictDates } from './StrictDates';
import { PersonalActivity } from './PersonalActivity';

export enum CalendarSelectionKind {
  course = 'course', exam = 'exam', assignment = 'assignment', quiz = 'quiz', custom = 'custom', activity = 'activity'
}

export class CalendarSelectionEntry {
  readonly key: string;
  readonly kind: CalendarSelectionKind;
  readonly title: string;
  readonly date: string;
  readonly time: string;
  readonly row: ScheduleShareCourse | null;

  constructor(key: string, kind: CalendarSelectionKind, title: string, date: string, time: string,
    row: ScheduleShareCourse | null = null) {
    this.key = key;
    this.kind = kind;
    this.title = title;
    this.date = date;
    this.time = time;
    this.row = row;
  }
}

export class CalendarSelectionPayload {
  readonly document: ScheduleShareDocument | null;
  readonly text: string;
  readonly count: number;

  constructor(document: ScheduleShareDocument | null, text: string, count: number) {
    this.document = document;
    this.text = text;
    this.count = count;
  }
}

// The selection is tied to the current personal schedule snapshot. A normal
// course row represents only the specific week on the chosen calendar date.
@ObservedV2
export class CalendarCourseSelection {
  @Trace active: boolean = false;
  @Trace entries: CalendarSelectionEntry[] = [];
  private source: ScheduleSnapshot | null = null;

  static key(course: Course, date: DateParts): string {
    return JSON.stringify([StrictDates.formatDateParts(date), course.id, course.eventKind, course.name, course.teacher,
      course.room, course.startSlot, course.endSlot]);
  }

  static eligible(snapshot: ScheduleSnapshot | null, course: Course, date: DateParts): boolean {
    if (snapshot === null) { return false; }
    if (course.eventKind === 'exam') { return course.eventDate === StrictDates.formatDateParts(date); }
    if (!ScheduleShareCodec.isShareableCourse(course)) { return false; }
    const first: DateParts | null = StrictDates.parseDateString(snapshot.termStartDate);
    if (first === null) { return false; }
    const week: number = ScheduleLogic.weekNumber(date, first);
    return week >= 1 && week <= 53 && course.weekday === StrictDates.weekdayMonday1(date) &&
      course.weekNumbers.includes(week);
  }

  static fromCourse(snapshot: ScheduleSnapshot | null, course: Course, date: DateParts): CalendarSelectionEntry | null {
    if (snapshot === null || !CalendarCourseSelection.eligible(snapshot, course, date)) { return null; }
    const first: DateParts | null = StrictDates.parseDateString(snapshot.termStartDate);
    if (first === null) { return null; }
    const kind: CalendarSelectionKind = course.eventKind === 'exam' ? CalendarSelectionKind.exam : CalendarSelectionKind.course;
    const row: ScheduleShareCourse | null = kind === CalendarSelectionKind.course ?
      new ScheduleShareCourse(course.name, course.teacher, course.room, course.weekday, course.startSlot, course.endSlot,
        [ScheduleLogic.weekNumber(date, first)]) : null;
    const start: number | null = ScheduleLogic.startMinute(course);
    const end: number | null = ScheduleLogic.endMinute(course);
    const time: string = start !== null && end !== null && end > start ?
      CalendarCourseSelection.clock(start) + '–' + CalendarCourseSelection.clock(end) : '';
    return new CalendarSelectionEntry(CalendarCourseSelection.key(course, date), kind, course.name,
      StrictDates.formatDateParts(date), time, row);
  }

  static fromDeadline(kind: CalendarSelectionKind, id: string, title: string, deadline: string,
    date: DateParts): CalendarSelectionEntry {
    const local: string | null = StrictDates.normalizeAssignmentDeadline(deadline);
    // Share the Shanghai civil date and time of a timed deadline. Custom feed
    // cards remain grouped by the unmodified source date in the calendar.
    const dateText: string = local === null ? StrictDates.formatDateParts(date) : local.substring(0, 10);
    const time: string = local === null ? '' : local.substring(11, 16);
    return new CalendarSelectionEntry(JSON.stringify([kind, dateText, id, local ?? deadline]), kind, title, dateText, time);
  }

  static fromActivity(activity: PersonalActivity, allDay: string): CalendarSelectionEntry {
    return new CalendarSelectionEntry('personal-activity.' + activity.id, CalendarSelectionKind.activity,
      activity.title, activity.date, activity.timeLabel(allDay));
  }

  private static clock(minute: number): string {
    return Math.floor(minute / 60).toString().padStart(2, '0') + ':' + (minute % 60).toString().padStart(2, '0');
  }

  isSelected(course: Course, date: DateParts): boolean {
    return this.contains(CalendarCourseSelection.key(course, date));
  }

  contains(key: string): boolean {
    return this.entries.some((entry: CalendarSelectionEntry): boolean => entry.key === key);
  }

  toggle(snapshot: ScheduleSnapshot | null, course: Course, date: DateParts): void {
    if (snapshot === null) { return; }
    const occurrence: CalendarSelectionEntry | null = CalendarCourseSelection.fromCourse(snapshot, course, date);
    if (occurrence === null || !ScheduleLogic.effectiveCoursesOn(date, snapshot).some((entry: Course): boolean =>
      CalendarCourseSelection.key(entry, date) === occurrence.key)) { return; }
    this.toggleEntry(snapshot, occurrence);
  }

  toggleEntry(snapshot: ScheduleSnapshot | null, entry: CalendarSelectionEntry): void {
    if (this.source !== snapshot) {
      this.clear();
      this.source = snapshot;
    }
    this.active = true;
    if (this.contains(entry.key)) {
      this.entries = this.entries.filter((selected: CalendarSelectionEntry): boolean => selected.key !== entry.key);
    } else {
      this.entries = this.entries.concat(entry);
    }
  }

  document(snapshot: ScheduleSnapshot | null): ScheduleShareDocument | null {
    if (snapshot === null || this.source !== snapshot || this.entries.length === 0 ||
      this.entries.some((entry: CalendarSelectionEntry): boolean => entry.row === null)) { return null; }
    return new ScheduleShareDocument(snapshot.termStartDate,
      this.entries.map((entry: CalendarSelectionEntry): ScheduleShareCourse => entry.row as ScheduleShareCourse));
  }

  preview(snapshot: ScheduleSnapshot | null, title: string, kindLabel: (kind: CalendarSelectionKind) => string,
    noTime: string): CalendarSelectionPayload | null {
    if (this.source !== snapshot || this.entries.length === 0) { return null; }
    const document: ScheduleShareDocument | null = this.document(snapshot);
    if (document !== null) { return new CalendarSelectionPayload(document, '', this.entries.length); }
    const ordered: CalendarSelectionEntry[] = this.entries.slice().sort(
      (left: CalendarSelectionEntry, right: CalendarSelectionEntry): number =>
        left.date.localeCompare(right.date) || left.time.localeCompare(right.time));
    const lines: string[] = ordered.map((entry: CalendarSelectionEntry): string =>
      entry.date + ' ' + (entry.time || noTime) + ' · ' +
        (entry.kind === CalendarSelectionKind.activity ? '' : kindLabel(entry.kind) + ' · ') +
        entry.title.replace(/[\u0000-\u001f\u007f-\u009f\u2028\u2029]/g, ' ')
          .replace(/[\u00ad\u061c\u180e\u200b-\u200f\u202a-\u202e\u2060-\u206f\ufeff]/g, '')
          .replace(/(?:[a-z][a-z0-9+.-]*:\/\/|www\.|mailto:|tel:)\S+/gi, '').trim());
    return new CalendarSelectionPayload(null, title + '\n' + lines.join('\n'), this.entries.length);
  }

  clear(): void {
    this.active = false;
    this.entries = [];
    this.source = null;
  }
}
