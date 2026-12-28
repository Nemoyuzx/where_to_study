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
    if (prefs.showsLocation && course.room.length > 0) { parts.push(course.room); }
    if (prefs.showsTeacher && course.teacher.length > 0 && (!narrow || parts.length === 0)) {
      parts.push(course.teacher);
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
    const civil = StrictDates.isoWeekNumber(today).toString();
    if (week === null || week < 1) {
      return date + ' · ' + TodayCourseWidgetData.text('非教学周', language);
    }
    if (language === AppLanguage.simplifiedChinese) {
      return narrow ? date + ' · 公历' + civil + '周 · 教学' + week.toString() + '周' :
        date + ' · 公历第' + civil + '周 · 第' + week.toString() + '教学周';
    }
    return date + ' · ' + TodayCourseWidgetData.format('公历{week} · 教学{teaching}',
      new LocalizationValues('week', civil, 'teaching', week.toString()), language);
  }

  // SDK FormDimension: 2=2×2, 3=2×4, 4=4×4。两种矮卡片等高。
  // 矮卡两行，长卡六行。逐节下课时间仅占用剩余的行空间。
  static capacityForDimension(dimension: number): number {
    return dimension === 4 ? 6 : 2;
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

  // 今日优先；明日只补剩余容量，课程数量限制同时约束两日总行数。
  static binding(archive: WidgetArchive | null, prefs: WidgetCoursePreferences,
    today: DateParts = StrictDates.todayParts(), minute: number = TodayCourseWidgetData.nowMinute(),
    dimension: number = 4
  ): Record<string, Object> {
    const todayCourses: WidgetArchiveCourse[] = TodayCourseWidgetData.coursesOn(today, archive);
    const tomorrow: DateParts = StrictDates.addDays(today, 1);
    const tomorrowCourses: WidgetArchiveCourse[] = TodayCourseWidgetData.coursesOn(tomorrow, archive);
    const week: number | null = archive === null ? null :
      (ScheduleLogic.weekNumber(today, StrictDates.parseDateString(archive.termStartDate) ?? today));
    const limit: number = Math.min(prefs.courseLimit,
      TodayCourseWidgetData.capacityForDimension(dimension));
    const shownToday: number = Math.min(todayCourses.length, limit);
    const shownTomorrow: number = Math.min(tomorrowCourses.length, limit - shownToday);
    const tomorrowWeek: number | null = archive === null ? null : ScheduleLogic.weekNumber(
      tomorrow, StrictDates.parseDateString(archive.termStartDate) ?? tomorrow);
    const highlighted: WidgetArchiveCourse | null = TodayCourseWidgetData.highlightedCourse(
      todayCourses, minute);
    const visibleToday: WidgetArchiveCourse[] = todayCourses.slice(0, shownToday);
    if (highlighted !== null && shownToday > 0 && !visibleToday.includes(highlighted)) {
      visibleToday[shownToday - 1] = highlighted;
    }
    const visible: WidgetArchiveCourse[] = visibleToday.concat(tomorrowCourses.slice(0, shownTomorrow));
    // Wide cards can show the current bell schedule beneath the course details.
    // Reserve the tomorrow heading first and never trade a course for a detail line.
    const periodLines: Set<WidgetArchiveCourse> = new Set<WidgetArchiveCourse>();
    const needsExtraLine = shownTomorrow > 0 || shownToday < todayCourses.length;
    const budget = dimension === 4 ? WidgetCoursePreferences.maximumLimit - visible.length :
      dimension === 3 && (visible.length < 2 || !needsExtraLine) ? 1 : 0;
    if (budget > 0 && highlighted !== null && highlighted.periods.length > 1) {
      periodLines.add(highlighted);
    }
    for (const course of visibleToday) {
      if (periodLines.size >= budget) { break; }
      if (course.periods.length > 1) { periodLines.add(course); }
    }
    const language: AppLanguage = AppLanguageInfo.normalize(prefs.language);
    const english: boolean = language === AppLanguage.english;
    const out: Record<string, Object> = {};
    out['compact'] = dimension !== 4;
    out['todayTitle'] = TodayCourseWidgetData.text('今日课程', language);
    out['todayCountText'] = todayCourses.length === 0 ? '' : language === AppLanguage.simplifiedChinese ?
      todayCourses.length.toString() + ' 门' : TodayCourseWidgetData.format('{count} 门',
        new LocalizationValues('count', todayCourses.length.toString()), language);
    out['dateContext'] = TodayCourseWidgetData.dayContext(today, week, language);
    out['statusText'] = archive === null ? '' : TodayCourseWidgetData.statusSummary(todayCourses, minute, language);
    out['tomorrowTitle'] = shownTomorrow > 0 ? TodayCourseWidgetData.text('明日', language) + ' · ' +
      tomorrow.month.toString() + '/' + tomorrow.day.toString() +
      (tomorrowWeek === null ? '' : english ? ' · W' + tomorrowWeek.toString() :
        ' · ' + TodayCourseWidgetData.format('第{week}周',
          new LocalizationValues('week', tomorrowWeek.toString()), language)) +
      (tomorrowCourses.length > shownTomorrow ? ' · +' +
        (tomorrowCourses.length - shownTomorrow).toString() : '') : '';
    const card = new WidgetCardContent();
    card.dimension = dimension === 3 || dimension === 4 ? dimension : 2;
    card.heading = card.dimension === 2 && english ? TodayCourseWidgetData.text('今日', language) :
      out['todayTitle'] as string;
    card.count = out['todayCountText'] as string;
    card.date = archive === null ? '' :
      TodayCourseWidgetData.cardDate(today, week, language, card.dimension === 2);
    card.status = out['statusText'] as string;
    out['todayShownCount'] = shownToday;
    out['tomorrowShownCount'] = shownTomorrow;
    for (let i = 0; i < 6; i++) {
      const isTomorrow: boolean = i >= shownToday;
      const course: WidgetArchiveCourse | undefined = visible[i];
      const key: string = (i + 1).toString();
      out['course' + key + 'Group'] = i === shownToday && shownTomorrow > 0 ? out['tomorrowTitle'] : '';
      if (course === undefined || i >= shownToday + shownTomorrow) {
        out['course' + key + 'Name'] = '';
        out['course' + key + 'Details'] = '';
        out['course' + key + 'PeriodEnds'] = '';
        out['course' + key + 'Highlighted'] = false;
      } else {
        const isHighlighted: boolean = !isTomorrow && course === highlighted;
        const row = new WidgetCardRow();
        row.title = (course.eventKind === 'exam' ? TodayCourseWidgetData.text('考试', language) + ' · ' : '') +
          course.name;
        row.time = TodayCourseWidgetData.timeLabel(course, language);
        row.details = TodayCourseWidgetData.details(course, prefs, card.dimension === 2);
        if (isHighlighted) {
          const phase = TodayCourseWidgetData.courseState(course, minute).phase;
          row.phase = TodayCourseWidgetData.phaseTitle(phase, language);
          row.inProgress = phase === CoursePhase.inProgress;
        }
        if (periodLines.has(course)) {
          row.periodEnds = TodayCourseWidgetData.text('每节下课时间', language) + ' · ' +
            course.periods.map((period: WidgetCoursePeriod): string => period.endsAt).join(' · ');
        }
        row.group = out['course' + key + 'Group'] as string;
        // Existing launcher instances can still receive the previous flat keys during an update.
        out['course' + key + 'Name'] = row.phase.length > 0 ? row.phase + ' · ' + row.title : row.title;
        out['course' + key + 'Details'] = TodayCourseWidgetData.courseDetails(course, prefs);
        out['course' + key + 'PeriodEnds'] = row.periodEnds;
        out['course' + key + 'Highlighted'] = isHighlighted;
        card.rows.push(row);
      }
    }
    out['moreHint'] = todayCourses.length > shownToday ?
      TodayCourseWidgetData.format('今日另有 {count} 门课程',
        new LocalizationValues('count', (todayCourses.length - shownToday).toString()), language) : '';
    if (archive === null) {
      out['emptyGlyph'] = '↻';
      out['emptyText'] = TodayCourseWidgetData.text('打开应用获取个人课表', language);
    } else if (todayCourses.length === 0 && shownTomorrow === 0) {
      out['emptyGlyph'] = '✓';
      out['emptyText'] = TodayCourseWidgetData.text('今日无课', language);
    } else {
      out['emptyGlyph'] = '';
      out['emptyText'] = '';
    }
    card.hint = out['moreHint'] as string;
    card.empty = out['emptyText'] as string;
    card.glyph = out['emptyGlyph'] as string;
    if (card.empty === card.status) { card.status = ''; }
    out['card'] = card;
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
      ['学术英语', '示例教师', '主楼-201', '12-13节', '18:30-20:05', 11, 12],
    ];
    const termStart: DateParts = StrictDates.addDays(today, 1 - weekday);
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
