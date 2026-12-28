// 今日课程卡片的数据层，对应 iOS 端 TodayCourseWidgetData.swift 与
// Android 端 TodayCourseWidget.kt（课程状态/高亮/上下文/预览增强版）。
// 应用侧写入精简归档 widget-schedule.json（与沙箱课表同目录），
// 卡片侧（FormExtensionAbility）从同一沙箱读取，无需跨进程通道。
import { WidgetCardContent, WidgetCardRow } from './WidgetCardContent';
import { Course, ScheduleSnapshot, SlotMetadata } from '../common/Models';
import { AcademicTime } from '../common/AcademicModels';
import { ScheduleLogic } from '../common/ScheduleLogic';
import { StrictDates, DateParts } from '../common/StrictDates';
import { AppLanguage, AppLanguageInfo, AppLocalization, LocalizationValues } from '../common/AppLocalization';

class WidgetCoursePeriod {
  readonly startMinute: number;
  readonly endMinute: number;
  readonly startsAt: string;
  readonly endsAt: string;

  constructor(slot: SlotMetadata, startMinute: number, endMinute: number) {
    this.startMinute = startMinute;
    this.endMinute = endMinute;
    this.startsAt = slot.start;
    this.endsAt = slot.end;
  }
}

export class WidgetArchiveCourse {
  readonly id: string;
  readonly name: string;
  readonly teacher: string;
  readonly room: string;
  readonly sectionText: string;
  readonly timeRange: string;
  readonly weekday: number;
  readonly weekNumbers: number[];
  readonly examWeekNumbers: number[];
  readonly startSlot: number;
  readonly eventKind: string;
  readonly endSlot: number | null;
  readonly periods: WidgetCoursePeriod[];

  constructor(id: string, name: string, teacher: string, room: string, sectionText: string,
    timeRange: string, weekday: number, weekNumbers: number[], examWeekNumbers: number[],
    startSlot: number, eventKind: string = '', endSlot: number | null = null) {
    this.id = id;
    this.name = name;
    this.teacher = teacher;
    this.room = room;
    this.sectionText = sectionText;
    this.timeRange = timeRange;
    this.weekday = weekday;
    this.weekNumbers = weekNumbers;
    this.examWeekNumbers = examWeekNumbers;
    this.startSlot = startSlot;
    this.eventKind = eventKind;
    this.endSlot = endSlot;
    this.periods = WidgetArchiveCourse.schoolPeriods(startSlot, endSlot, eventKind, timeRange);
  }

  private static schoolPeriods(startSlot: number, endSlot: number | null,
    eventKind: string, timeRange: string): WidgetCoursePeriod[] {
    const slots: SlotMetadata[] = SlotMetadata.defaults;
    if ((eventKind.length > 0 && eventKind !== 'course') || !Number.isInteger(startSlot) ||
      startSlot < 0 || startSlot >= slots.length ||
      TodayCourseWidgetData.minuteOf(timeRange, true) !== AcademicTime.minute(slots[startSlot].start)) {
      return [];
    }
    const endMinute: number | null = TodayCourseWidgetData.minuteOf(timeRange, false);
    // Old archives store only start_slot. Match the recorded end to a real school period.
    const last: number = endSlot ?? slots.findIndex((slot: SlotMetadata): boolean =>
      AcademicTime.minute(slot.end) === endMinute);
    if (endMinute === null || !Number.isInteger(last) || last <= startSlot || last >= slots.length ||
      AcademicTime.minute(slots[last].end) !== endMinute) {
      return [];
    }
    const result: WidgetCoursePeriod[] = [];
    let previousEnd: number = -1;
    for (let i: number = startSlot; i <= last; i++) {
      const slot: SlotMetadata = slots[i];
      const start: number | null = AcademicTime.minute(slot.start);
      const end: number | null = AcademicTime.minute(slot.end);
      if (slot.index !== i || start === null || end === null || start < previousEnd || end <= start) { return []; }
      result.push(new WidgetCoursePeriod(slot, start, end));
      previousEnd = end;
    }
    return result;
  }
}

export class WidgetArchive {
  readonly termStartDate: string;
  readonly fetchedAt: string;
  readonly courses: WidgetArchiveCourse[];
  readonly preferences: WidgetCoursePreferences;
  readonly schedule: ScheduleSnapshot | null;

  constructor(termStartDate: string, fetchedAt: string, courses: WidgetArchiveCourse[],
    preferences: WidgetCoursePreferences = new WidgetCoursePreferences(), schedule: ScheduleSnapshot | null = null) {
    this.termStartDate = termStartDate;
    this.fetchedAt = fetchedAt;
    this.courses = courses;
    this.preferences = preferences;
    this.schedule = schedule;
  }
}

// 卡片显示偏好（对应 Android widgetShowsLocation/widgetShowsTeacher/widgetCourseLimit）。
export class WidgetCoursePreferences {
  static readonly defaultLimit: number = 4;
  static readonly maximumLimit: number = 6;

  readonly showsLocation: boolean;
  readonly showsTeacher: boolean;
  readonly courseLimit: number;
  readonly language: string;

  constructor(showsLocation: boolean = true, showsTeacher: boolean = true,
    courseLimit: number = WidgetCoursePreferences.defaultLimit,
    language: string = AppLanguage.simplifiedChinese) {
    this.showsLocation = showsLocation;
    this.showsTeacher = showsTeacher;
    this.courseLimit = Number.isInteger(courseLimit) ?
      Math.min(Math.max(courseLimit, 1), WidgetCoursePreferences.maximumLimit) :
      WidgetCoursePreferences.defaultLimit;
    this.language = AppLanguageInfo.resolved(AppLanguageInfo.normalize(language), AppLanguageInfo.systemLanguage());
  }

  static fromJson(raw: Record<string, Object>): WidgetCoursePreferences {
    return new WidgetCoursePreferences(
      typeof raw['shows_location'] === 'boolean' ? raw['shows_location'] as boolean : true,
      typeof raw['shows_teacher'] === 'boolean' ? raw['shows_teacher'] as boolean : true,
      typeof raw['course_limit'] === 'number' ? raw['course_limit'] as number :
      WidgetCoursePreferences.defaultLimit,
      typeof raw['language'] === 'string' ? raw['language'] as string :
      AppLanguage.simplifiedChinese);
  }

  toJson(): Record<string, Object> {
    const out: Record<string, Object> = {};
    out['shows_location'] = this.showsLocation;
    out['shows_teacher'] = this.showsTeacher;
    out['course_limit'] = this.courseLimit;
    out['language'] = this.language;
    return out;
  }
}

// 课程在当前时刻的阶段（对应 Android WidgetCoursePhase）。
export enum CoursePhase {
  upcoming = 0,
  inProgress = 1,
  finished = 2,
  timePending = 3,
  intermission = 4
}

class WidgetCourseState {
  readonly phase: CoursePhase;
  readonly time: string;

  constructor(phase: CoursePhase, time: string = '') {
    this.phase = phase;
    this.time = time;
  }
}

export class TodayCourseWidgetData {
  static readonly archiveFileName: string = 'widget-schedule.json';
  // form_config.json keeps a 90-minute fallback. Each scheduled form refresh must be at least five minutes away.
  static readonly periodicRefreshMinutes: number = 90;
  static readonly minimumNextRefreshMinutes: number = 5;
  private static readonly otherBoundariesPerDay: number = 2;
  private static readonly previewMinute: number = 8 * 60 + 46;

  private static text(source: string, language: AppLanguage): string {
    return AppLocalization.text(source, language, language);
  }

  private static format(source: string, values: LocalizationValues, language: AppLanguage): string {
    return AppLocalization.format(source, values, language, language);
  }

  static archiveFilePath(filesDir: string): string {
    return filesDir + '/WhereToStudyNative/' + TodayCourseWidgetData.archiveFileName;
  }

  static scheduleToArchive(schedule: ScheduleSnapshot,
    preferences: WidgetCoursePreferences = new WidgetCoursePreferences()): WidgetArchive {
    const courses: WidgetArchiveCourse[] = [];
    for (const course of schedule.courses) {
      courses.push(new WidgetArchiveCourse(
        course.id, course.name, course.teacher, course.room, course.sectionText,
        course.timeRange, course.weekday, course.weekNumbers, course.examWeekNumbers,
        course.startSlot, course.eventKind, course.endSlot));
    }
    return new WidgetArchive(schedule.termStartDate, schedule.fetchedAt, courses, preferences, schedule);
  }

  static coursesOn(date: DateParts, archive: WidgetArchive | null): WidgetArchiveCourse[] {
    if (archive === null) {
      return [];
    }
    if (archive.schedule !== null) {
      return ScheduleLogic.effectiveCoursesOn(date, archive.schedule).map((course: Course) =>
        new WidgetArchiveCourse(course.id, course.name, course.teacher, course.room,
          course.sectionText, course.timeRange, course.weekday, course.weekNumbers, [],
          course.startSlot, course.eventKind, course.endSlot));
    }
    const termStart: DateParts | null = StrictDates.parseDateString(archive.termStartDate);
    if (termStart === null) {
      return [];
    }
    const week: number = ScheduleLogic.weekNumber(date, termStart);
    const weekday: number = StrictDates.weekdayMonday1(date);
    const result: WidgetArchiveCourse[] = [];
    for (const course of archive.courses) {
      if (course.weekday === weekday && course.weekNumbers.includes(week)) {
        result.push(course);
      }
    }
    result.sort((lhs: WidgetArchiveCourse, rhs: WidgetArchiveCourse) => {
      if (lhs.startSlot !== rhs.startSlot) {
        return lhs.startSlot - rhs.startSlot;
      }
      return lhs.name < rhs.name ? -1 : (lhs.name > rhs.name ? 1 : 0);
    });
    return result;
  }

  // minute is the current minute in Beijing on the selected day.
  static coursePhase(course: WidgetArchiveCourse, at: DateParts, minute: number): CoursePhase {
    return TodayCourseWidgetData.courseState(course, minute).phase;
  }

  private static courseState(course: WidgetArchiveCourse, minute: number): WidgetCourseState {
    const start: number | null = TodayCourseWidgetData.minuteOf(course.timeRange, true);
    const end: number | null = TodayCourseWidgetData.minuteOf(course.timeRange, false);
    if (start === null || end === null || end <= start) {
      return new WidgetCourseState(CoursePhase.timePending);
    }
    if (minute < start) {
      return new WidgetCourseState(CoursePhase.upcoming, TodayCourseWidgetData.startTimeOf(course.timeRange));
    }
    if (minute >= end) {
      return new WidgetCourseState(CoursePhase.finished);
    }
    for (const period of course.periods) {
      if (minute < period.startMinute) {
        return new WidgetCourseState(CoursePhase.intermission, period.startsAt);
      }
      if (minute < period.endMinute) {
        return new WidgetCourseState(CoursePhase.inProgress, period.endsAt);
      }
    }
    return new WidgetCourseState(CoursePhase.inProgress, TodayCourseWidgetData.endTimeOf(course.timeRange));
  }

  static minuteOf(value: string, start: boolean): number | null {
    const clock: string = start ? TodayCourseWidgetData.startTimeOf(value) : TodayCourseWidgetData.endTimeOf(value);
    return /^\d{1,2}:\d{2}$/.test(clock) ? AcademicTime.minute(clock.padStart(5, '0')) : null;
  }

  // 高亮课程：优先进行中，其次下一节（对应 Android highlightedCourse）。
  static highlightedCourse(
    courses: WidgetArchiveCourse[], minute: number
  ): WidgetArchiveCourse | null {
    let intermission: WidgetArchiveCourse | null = null;
    let upcoming: WidgetArchiveCourse | null = null;
    for (const course of courses) {
      const phase: CoursePhase = TodayCourseWidgetData.courseState(course, minute).phase;
      if (phase === CoursePhase.inProgress) { return course; }
      if (phase === CoursePhase.intermission && intermission === null) { intermission = course; }
      if (phase === CoursePhase.upcoming && upcoming === null) { upcoming = course; }
    }
    return intermission ?? upcoming;
  }

  // 日期上下文："8月21日 · 周五 · 第34周"。
  static dayContext(date: DateParts, weekNumber: number | null,
    language: AppLanguage = AppLanguage.simplifiedChinese): string {
    if (language === AppLanguage.english) {
      const weekdays: string[] = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
      const parts: string[] = [
        date.month.toString() + '/' + date.day.toString(),
        weekdays[StrictDates.weekdayMonday1(date) - 1]
      ];
      if (weekNumber !== null) {
        parts.push('Week ' + weekNumber.toString());
      }
      return parts.join(' · ');
    }
    const weekdays: string[] = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
    if (language !== AppLanguage.simplifiedChinese) {
      const parts: string[] = [date.month.toString() + '/' + date.day.toString(),
        TodayCourseWidgetData.text(weekdays[StrictDates.weekdayMonday1(date) - 1], language)];
      if (weekNumber !== null) {
        parts.push(TodayCourseWidgetData.format('第{week}周',
          new LocalizationValues('week', weekNumber.toString()), language));
      }
      return parts.join(' · ');
    }
    const parts: string[] = [
      date.month.toString() + '月' + date.day.toString() + '日',
      weekdays[StrictDates.weekdayMonday1(date) - 1]
    ];
    if (weekNumber !== null) {
      parts.push('第' + weekNumber.toString() + '周');
    }
    return parts.join(' · ');
  }

  // 状态摘要：进行中·几点下课 / 下一节·几点 / 今日课程已结束 / 今天可以自由安排。
  static statusSummary(courses: WidgetArchiveCourse[], minute: number,
    language: AppLanguage = AppLanguage.simplifiedChinese): string {
    if (courses.length === 0) {
      return TodayCourseWidgetData.text('今天可以自由安排', language);
    }
    const highlighted: WidgetArchiveCourse | null = TodayCourseWidgetData.highlightedCourse(courses, minute);
    if (highlighted !== null) {
      const state: WidgetCourseState = TodayCourseWidgetData.courseState(highlighted, minute);
      const time: LocalizationValues = new LocalizationValues('time', state.time);
      if (state.phase === CoursePhase.inProgress) {
        return TodayCourseWidgetData.format('进行中 · {time} 下课', time, language);
      }
      if (state.phase === CoursePhase.intermission) {
        return TodayCourseWidgetData.format('课间 · {time} 继续', time, language);
      }
      return TodayCourseWidgetData.format('下一节 · {time}', time, language);
    }
    if (courses.some((course: WidgetArchiveCourse) =>
      TodayCourseWidgetData.courseState(course, minute).phase === CoursePhase.timePending)) {
      return '';
    }
    return TodayCourseWidgetData.text('今日课程已结束', language);
  }

  static startTimeOf(value: string): string {
    const parts: string[] = value.split(/[-–—]/);
    return parts.length === 2 ? parts[0].trim() : '';
  }

  static endTimeOf(value: string): string {
    const parts: string[] = value.split(/[-–—]/);
    return parts.length === 2 ? parts[1].trim() : '';
  }

  private static phaseTitle(phase: CoursePhase, language: AppLanguage): string {
    if (phase === CoursePhase.inProgress) { return TodayCourseWidgetData.text('进行中', language); }
    if (phase === CoursePhase.intermission) { return TodayCourseWidgetData.text('课间', language); }
    if (phase === CoursePhase.upcoming) { return TodayCourseWidgetData.text('下一节', language); }
    return '';
  }

  private static timeLabel(course: WidgetArchiveCourse, language: AppLanguage): string {
    if (course.eventKind === 'exam' && TodayCourseWidgetData.courseState(course, 0).phase ===
      CoursePhase.timePending) {
      return TodayCourseWidgetData.text('无时间', language);
    }
    return course.timeRange;
  }

  private static details(course: WidgetArchiveCourse, prefs: WidgetCoursePreferences,
    narrow: boolean): string {
    const parts: string[] = [];
    if (!narrow && course.sectionText.length > 0) {
      parts.push(course.eventKind === 'exam' && prefs.language !== AppLanguage.simplifiedChinese ?
        TodayCourseWidgetData.text('考试', AppLanguageInfo.normalize(prefs.language)) : course.sectionText);
    }
    const language = AppLanguageInfo.normalize(prefs.language);
    if (prefs.showsLocation && course.room.length > 0) {
      parts.push(narrow ? course.room : TodayCourseWidgetData.text('地点：%@', language).replace('%@', () => course.room));
    }
    if (prefs.showsTeacher && course.teacher.length > 0 && (!narrow || parts.length === 0)) {
      parts.push(narrow ? course.teacher : TodayCourseWidgetData.text('教师：%@', language).replace('%@', () => course.teacher));
    }
    return parts.join(' · ');
  }

  static courseDetails(course: WidgetArchiveCourse, prefs: WidgetCoursePreferences): string {
    const time = TodayCourseWidgetData.timeLabel(course, AppLanguageInfo.normalize(prefs.language));
    const details = TodayCourseWidgetData.details(course, prefs, false);
    return [time, details].filter((value: string): boolean => value.length > 0).join(' · ');
  }

  private static cardDate(today: DateParts, week: number | null, language: AppLanguage, narrow: boolean): string {
    const date = TodayCourseWidgetData.dayContext(today, null, language);
    const civil = TodayCourseWidgetData.text(narrow ? '公历%d周' : '公历第%d周', language)
      .replace('%d', StrictDates.isoWeekNumber(today).toString());
    const teaching = week === null || week < 1 ? TodayCourseWidgetData.text('非教学周', language) :
      TodayCourseWidgetData.text(narrow ? '教学%d周' : '第%d教学周', language).replace('%d', week.toString());
    return [date, civil, teaching].join(' · ');
  }

  // SDK FormDimension: 2=2×2, 3=2×4, 4=4×4。两种矮卡片等高，约 158 vp。
  static capacityForDimension(dimension: number): number {
    return dimension === 4 ? WidgetCoursePreferences.maximumLimit : 2;
  }

  static bindingAtEpoch(archive: WidgetArchive | null, prefs: WidgetCoursePreferences,
    dimension: number, nowEpochMs: number = Date.now()): Record<string, Object> {
    const shifted: Date = new Date(nowEpochMs + 8 * 3600000);
    return TodayCourseWidgetData.binding(archive, prefs,
      new DateParts(shifted.getUTCFullYear(), shifted.getUTCMonth() + 1, shifted.getUTCDate()),
      shifted.getUTCHours() * 60 + shifted.getUTCMinutes(), dimension);
  }

  static minutesUntilBeijingMidnight(nowEpochMs: number = Date.now()): number {
    const shifted: number = nowEpochMs + 8 * 3600000;
    return Math.ceil((86400000 - ((shifted % 86400000 + 86400000) % 86400000)) / 60000);
  }

  static nextRefreshMinutes(nowEpochMs: number = Date.now(), archive: WidgetArchive | null = null): number | null {
    const shifted: Date = new Date(nowEpochMs + 8 * 3600000);
    const date: DateParts = new DateParts(shifted.getUTCFullYear(), shifted.getUTCMonth() + 1, shifted.getUTCDate());
    const elapsedMinutes: number = shifted.getUTCHours() * 60 + shifted.getUTCMinutes() +
      shifted.getUTCSeconds() / 60 + shifted.getUTCMilliseconds() / 60000;
    const schoolBoundaries: Set<number> = new Set<number>();
    for (const slot of SlotMetadata.defaults) {
      const start: number | null = AcademicTime.minute(slot.start);
      const end: number | null = AcademicTime.minute(slot.end);
      if (start !== null) { schoolBoundaries.add(start); }
      if (end !== null) { schoolBoundaries.add(end); }
    }

    const candidates: Set<number> = new Set<number>();
    const otherBoundaries: Set<number> = new Set<number>();
    for (const course of TodayCourseWidgetData.coursesOn(date, archive)) {
      const start: number | null = TodayCourseWidgetData.minuteOf(course.timeRange, true);
      const end: number | null = TodayCourseWidgetData.minuteOf(course.timeRange, false);
      if (start === null || end === null || start >= end) { continue; }
      for (const minute of [start, end]) {
        if (schoolBoundaries.has(minute)) { candidates.add(minute); }
        else { otherBoundaries.add(minute); }
      }
      for (const period of course.periods) {
        candidates.add(period.startMinute);
        candidates.add(period.endMinute);
      }
    }
    // The 16 fallback ticks, 28 school boundaries, midnight and a few non-school
    // boundaries share the system quota. Keep school transitions even on exam days.
    const other: number[] = Array.from(otherBoundaries).sort((left: number, right: number) => left - right);
    for (const minute of other.slice(0, TodayCourseWidgetData.otherBoundariesPerDay)) { candidates.add(minute); }
    candidates.add(24 * 60);
    let next: number = Number.POSITIVE_INFINITY;
    for (const minute of candidates) {
      if (minute > elapsedMinutes && minute < next) { next = minute; }
    }
    const delay: number = Math.ceil(next - elapsedMinutes);
    return delay <= TodayCourseWidgetData.periodicRefreshMinutes ?
      Math.max(TodayCourseWidgetData.minimumNextRefreshMinutes, delay) : null;
  }

  private static courseRow(course: WidgetArchiveCourse, prefs: WidgetCoursePreferences,
    narrow: boolean, state: WidgetCourseState | null, showPeriodEnds: boolean): WidgetCardRow {
    const language = AppLanguageInfo.normalize(prefs.language);
    const row = new WidgetCardRow();
    row.title = (course.eventKind === 'exam' ? TodayCourseWidgetData.text('考试', language) + ' · ' : '') +
      course.name;
    row.time = TodayCourseWidgetData.timeLabel(course, language);
    row.details = TodayCourseWidgetData.details(course, prefs, narrow);
    if (state !== null) {
      row.phase = TodayCourseWidgetData.phaseTitle(state.phase, language);
      row.inProgress = state.phase === CoursePhase.inProgress;
      row.upcoming = state.phase === CoursePhase.upcoming;
    }
    if (showPeriodEnds && course.periods.length > 1) {
      row.periodEnds = TodayCourseWidgetData.text('每节下课时间', language) + ' · ' +
        course.periods.map((period: WidgetCoursePeriod): string => period.endsAt).join(' · ');
    }
    return row;
  }

  // 今日优先。明日只补剩余容量，不能挤掉今日课程或无课提示。
  static binding(archive: WidgetArchive | null, prefs: WidgetCoursePreferences,
    today: DateParts = StrictDates.todayParts(), minute: number = TodayCourseWidgetData.nowMinute(),
    dimension: number = 4
  ): Record<string, Object> {
    const todayCourses = TodayCourseWidgetData.coursesOn(today, archive);
    const tomorrowCourses = TodayCourseWidgetData.coursesOn(StrictDates.addDays(today, 1), archive);
    const termStart = archive === null ? null : StrictDates.parseDateString(archive.termStartDate);
    const week = termStart === null ? null : ScheduleLogic.weekNumber(today, termStart);
    const language = AppLanguageInfo.normalize(prefs.language);
    const card = new WidgetCardContent();
    card.dimension = dimension === 3 || dimension === 4 ? dimension : 2;
    const small = card.dimension === 2;
    const large = card.dimension === 4;
    const limit = Math.min(prefs.courseLimit, TodayCourseWidgetData.capacityForDimension(dimension));
    const visibleToday = todayCourses.slice(0, limit);
    const highlighted = TodayCourseWidgetData.highlightedCourse(todayCourses, minute);
    if (highlighted !== null && !visibleToday.includes(highlighted)) {
      visibleToday[visibleToday.length - 1] = highlighted;
    }
    // The two short forms need one slot for today's empty state, in addition to the tomorrow heading.
    const tomorrowLimit = !large && todayCourses.length === 0 ? 1 : Math.max(0, limit - todayCourses.length);
    const visibleTomorrow = tomorrowCourses.slice(0, tomorrowLimit);
    const hiddenToday = todayCourses.length - visibleToday.length;
    const periodEnds = large ? visibleToday.length + visibleTomorrow.length < WidgetCoursePreferences.maximumLimit :
      !small && visibleTomorrow.length === 0 && (visibleToday.length === 1 || hiddenToday === 0);
    const title = TodayCourseWidgetData.text('今日课程', language);
    const count = todayCourses.length === 0 ? '' : TodayCourseWidgetData.format('{count} 门',
      new LocalizationValues('count', todayCourses.length.toString()), language);
    const status = archive === null ? '' : TodayCourseWidgetData.statusSummary(todayCourses, minute, language);
    const shortEnglish = small && language === AppLanguage.english;
    card.heading = shortEnglish ? TodayCourseWidgetData.text('今日', language) : title;
    card.count = shortEnglish && todayCourses.length > 0 ? todayCourses.length.toString() : count;
    card.date = archive === null ? '' : TodayCourseWidgetData.cardDate(today, week, language, small);
    if (archive === null) {
      card.empty = TodayCourseWidgetData.text('打开应用获取个人课表', language);
      card.glyph = '↻';
    } else if (todayCourses.length === 0) {
      card.empty = TodayCourseWidgetData.text('今日无课', language);
      card.glyph = '✓';
    }
    if (hiddenToday > 0) {
      card.hint = TodayCourseWidgetData.text('另有 %d 门课程', language).replace('%d', hiddenToday.toString());
    }
    for (const course of visibleToday) {
      const state = course === highlighted ? TodayCourseWidgetData.courseState(course, minute) : null;
      card.todayRows.push(TodayCourseWidgetData.courseRow(course, prefs, small, state, periodEnds));
    }
    // Small cards use the badge for the next class and a separate line only during class or a break.
    const live = card.todayRows.some((row: WidgetCardRow): boolean => row.phase.length > 0 && !row.upcoming);
    if ((!small || live) && status !== card.empty) { card.status = status; }
    if (visibleTomorrow.length > 0) {
      card.tomorrowTitle = TodayCourseWidgetData.text('明日课程', language);
      for (const course of visibleTomorrow) {
        card.tomorrowRows.push(TodayCourseWidgetData.courseRow(course, prefs, small, null, false));
      }
    }

    // Clear every flat slot as well for launcher instances still using the previous binding format.
    const out: Record<string, Object> = {};
    out['card'] = card;
    out['compact'] = !large;
    out['todayTitle'] = title;
    out['todayCountText'] = count;
    out['dateContext'] = TodayCourseWidgetData.dayContext(today, week, language);
    out['statusText'] = status;
    out['tomorrowTitle'] = card.tomorrowTitle;
    out['todayShownCount'] = card.todayRows.length;
    out['tomorrowShownCount'] = card.tomorrowRows.length;
    out['moreHint'] = card.hint;
    out['emptyText'] = card.empty;
    out['emptyGlyph'] = card.glyph;
    const rows = card.todayRows.concat(card.tomorrowRows);
    const courses = visibleToday.concat(visibleTomorrow);
    for (let i = 0; i < WidgetCoursePreferences.maximumLimit; i++) {
      const key = 'course' + (i + 1).toString();
      const row: WidgetCardRow | undefined = rows[i];
      out[key + 'Group'] = i === card.todayRows.length ? card.tomorrowTitle : '';
      out[key + 'Name'] = row === undefined ? '' : row.phase.length > 0 ? row.phase + ' · ' + row.title : row.title;
      out[key + 'Details'] = row === undefined ? '' : TodayCourseWidgetData.courseDetails(courses[i], prefs);
      out[key + 'PeriodEnds'] = row?.periodEnds ?? '';
      out[key + 'Highlighted'] = row !== undefined && row.phase.length > 0;
    }
    return out;
  }

  static nowMinute(): number {
    const shifted: Date = new Date(Date.now() + 8 * 3600000);
    return shifted.getUTCHours() * 60 + shifted.getUTCMinutes();
  }

  static previewBinding(prefs: WidgetCoursePreferences, dimension: number,
    nowEpochMs: number = Date.now()): Record<string, Object> {
    const shifted: Date = new Date(nowEpochMs + 8 * 3600000);
    const today: DateParts = new DateParts(shifted.getUTCFullYear(), shifted.getUTCMonth() + 1,
      shifted.getUTCDate());
    // The preview uses the sample break state at 08:46, independent of the current wall clock.
    return TodayCourseWidgetData.binding(TodayCourseWidgetData.previewArchive(today), prefs,
      today, TodayCourseWidgetData.previewMinute, dimension);
  }

  // 设置页样式预览用示例归档（对应 Android previewContent / Apple previewArchive）。
  static previewArchive(today: DateParts = StrictDates.todayParts()): WidgetArchive {
    const weekday: number = StrictDates.weekdayMonday1(today);
    const courses: WidgetArchiveCourse[] = [];
    const items: [string, string, string, string, string, number, number][] = [
      ['高等数学', '示例教师', '教2-101', '1-2节', '08:00-09:35', 0, 1],
      ['数据挖掘', '示例教师', '教3-335', '3-5节', '09:50-12:15', 2, 4],
      ['计算机网络', '示例教师', '教4-201', '6-7节', '13:00-14:35', 5, 6],
      ['神经网络与深度学习', '示例教师', '教3-539', '8-9节', '14:45-16:25', 7, 8],
      ['体育', '示例教师', '体育馆', '10-11节', '16:35-18:10', 9, 10],
    ];
    // iPhone shows week 8, two sample courses today and three tomorrow.
    const termStart: DateParts = StrictDates.addDays(today, 1 - weekday - 7 * 7);
    const tomorrow: DateParts = StrictDates.addDays(today, 1);
    for (let i = 0; i < items.length; i++) {
      const item = items[i];
      const day: DateParts = i < 2 ? today : tomorrow;
      courses.push(new WidgetArchiveCourse(
        'preview-' + i.toString(), item[0], item[1], item[2], item[3], item[4],
        StrictDates.weekdayMonday1(day), [ScheduleLogic.weekNumber(day, termStart)], [], item[5], '', item[6]));
    }
    return new WidgetArchive(StrictDates.formatDateParts(termStart),
      'widget-preview', courses);
  }
}
