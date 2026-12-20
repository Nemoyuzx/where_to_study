// 系统日历导入的纯逻辑（计划/草稿/同步计划/标记），对应 iOS 端
// CalendarImportLogic。无平台依赖，可被主机侧单元测试引用。
import { Course, ScheduleSnapshot, SlotMetadata } from '../common/Models';
import { AcademicTime } from '../common/AcademicModels';
import { ScheduleLogic } from '../common/ScheduleLogic';
import { StrictDates, DateParts } from '../common/StrictDates';
import { Utf8 } from '../common/Utf8';
import { FavoriteDeadlineCodec, PublicDeadlineItem } from '../net/CalendarDailyInfoClient';


export class CalendarEventDraft {
  readonly marker: string;
  readonly title: string;
  readonly location: string;
  readonly notes: string;
  readonly startEpochMs: number;
  readonly endEpochMs: number;
  readonly allDay: boolean;

  constructor(marker: string, title: string, location: string, notes: string,
    startEpochMs: number, endEpochMs: number, allDay: boolean = false) {
    this.marker = marker;
    this.title = title;
    this.location = location;
    this.notes = notes;
    this.startEpochMs = startEpochMs;
    this.endEpochMs = endEpochMs;
    this.allDay = allDay;
  }
}

export class CalendarImportScope {
  readonly startEpochMs: number;
  readonly endEpochMs: number;

  constructor(startEpochMs: number, endEpochMs: number) {
    this.startEpochMs = startEpochMs;
    this.endEpochMs = endEpochMs;
  }

  contains(epochMs: number): boolean {
    return epochMs >= this.startEpochMs && epochMs < this.endEpochMs;
  }
}

export class CalendarScheduleImportPlan {
  readonly scope: CalendarImportScope;
  readonly drafts: CalendarEventDraft[];

  constructor(scope: CalendarImportScope, drafts: CalendarEventDraft[]) {
    this.scope = scope;
    this.drafts = drafts;
  }
}

export class CalendarExistingEvent {
  readonly identifier: string;
  readonly marker: string | null;
  readonly title: string;
  readonly location: string;
  readonly notes: string;
  readonly startEpochMs: number;
  readonly endEpochMs: number;
  readonly calendarIdentifier: string;
  readonly timeZoneIdentifier: string | null;
  readonly reminderMinutes: number[];
  readonly allDay: boolean;

  constructor(identifier: string, marker: string | null, title: string, location: string,
    notes: string, startEpochMs: number, endEpochMs: number, calendarIdentifier: string,
    timeZoneIdentifier: string | null, reminderMinutes: number[], allDay: boolean = false) {
    this.identifier = identifier;
    this.marker = marker;
    this.title = title;
    this.location = location;
    this.notes = notes;
    this.startEpochMs = startEpochMs;
    this.endEpochMs = endEpochMs;
    this.calendarIdentifier = calendarIdentifier;
    this.timeZoneIdentifier = timeZoneIdentifier;
    this.reminderMinutes = reminderMinutes;
    this.allDay = allDay;
  }
}

export class CalendarSyncMatch {
  readonly existingIdentifier: string;
  readonly draft: CalendarEventDraft;
  readonly needsUpdate: boolean;

  constructor(existingIdentifier: string, draft: CalendarEventDraft, needsUpdate: boolean) {
    this.existingIdentifier = existingIdentifier;
    this.draft = draft;
    this.needsUpdate = needsUpdate;
  }
}

export class CalendarSyncPlan {
  readonly inserts: CalendarEventDraft[];
  readonly matches: CalendarSyncMatch[];
  readonly deleteIdentifiers: string[];

  constructor(inserts: CalendarEventDraft[], matches: CalendarSyncMatch[], deleteIdentifiers: string[]) {
    this.inserts = inserts;
    this.matches = matches;
    this.deleteIdentifiers = deleteIdentifiers;
  }
}

export class CalendarImportResult {
  readonly inserted: number;
  readonly updated: number;
  readonly deleted: number;
  readonly unchanged: number;

  constructor(inserted: number, updated: number, deleted: number, unchanged: number) {
    this.inserted = inserted;
    this.updated = updated;
    this.deleted = deleted;
    this.unchanged = unchanged;
  }

  total(): number {
    return this.inserted + this.updated + this.deleted + this.unchanged;
  }
}

export class CalendarImportError extends Error {
  constructor(message: string) {
    super(message);
  }

  static noSchedule(): CalendarImportError {
    return new CalendarImportError('请先获取/刷新个人课表。');
  }

  static invalidTermStartDate(): CalendarImportError {
    return new CalendarImportError('第一周周一日期格式不正确。');
  }

  static invalidCourse(name: string): CalendarImportError {
    return new CalendarImportError('课程“' + name + '”的日期或节次信息不正确。');
  }

  static permissionDenied(): CalendarImportError {
    return new CalendarImportError('没有日历完整访问权限，请在系统设置中允许后重试。');
  }

  static noWritableCalendar(): CalendarImportError {
    return new CalendarImportError('系统中没有可写入的默认日历。');
  }

  // 权限弹窗/系统服务异常（非用户拒绝），BUG-029 修复。
  static systemError(): CalendarImportError {
    return new CalendarImportError('日历权限请求失败，请稍后重试或检查系统日历服务。');
  }
}

export class CalendarImportLogic {
  static readonly markerPrefix: string = 'where-to-study:event:';
  static readonly favoriteMarkerPrefix: string = 'where-to-study:favorite:';
  static readonly minimumTermWeeks: number = 18;
  static readonly reminderOffsetMinutes: number = -5;
  static readonly shanghaiTimeZoneId: string = 'Asia/Shanghai';

  static schedulePlan(schedule: ScheduleSnapshot, slots: SlotMetadata[] = SlotMetadata.defaults): CalendarScheduleImportPlan {
    const termStart: DateParts | null = StrictDates.parseDateString(schedule.termStartDate);
    if (termStart === null) {
      throw CalendarImportError.invalidTermStartDate();
    }
    let maximumWeek: number = CalendarImportLogic.minimumTermWeeks;
    for (const course of schedule.courses) {
      for (const week of course.weekNumbers) {
        if (week > 0 && week > maximumWeek) {
          maximumWeek = week;
        }
      }
    }
    if (maximumWeek > 53) {
      let courseName: string = '未知课程';
      for (const course of schedule.courses) {
        for (const week of course.weekNumbers) {
          if (week > 53) {
            courseName = course.name;
            break;
          }
        }
        if (courseName !== '未知课程') {
          break;
        }
      }
      throw CalendarImportError.invalidCourse(courseName);
    }
    const termWeeks: number = Math.max(CalendarImportLogic.minimumTermWeeks, maximumWeek);
    const termEnd: DateParts = StrictDates.addDays(termStart, termWeeks * 7);
    const drafts: CalendarEventDraft[] = CalendarImportLogic.eventDraftsFrom(schedule, termStart, slots);
    let scopeStart: number = CalendarImportLogic.dayStartEpochMs(termStart);
    let scopeEnd: number = CalendarImportLogic.dayStartEpochMs(termEnd);
    for (const draft of drafts) {
      scopeStart = Math.min(scopeStart, draft.startEpochMs);
      scopeEnd = Math.max(scopeEnd, draft.endEpochMs);
    }
    return new CalendarScheduleImportPlan(
      new CalendarImportScope(
        scopeStart, scopeEnd
      ),
      drafts
    );
  }

  static eventDrafts(schedule: ScheduleSnapshot, slots: SlotMetadata[] = SlotMetadata.defaults): CalendarEventDraft[] {
    const termStart: DateParts | null = StrictDates.parseDateString(schedule.termStartDate);
    if (termStart === null) {
      throw CalendarImportError.invalidTermStartDate();
    }
    return CalendarImportLogic.eventDraftsFrom(schedule, termStart, slots);
  }

  static favoritePlan(items: PublicDeadlineItem[]): CalendarScheduleImportPlan {
    const drafts: CalendarEventDraft[] = CalendarImportLogic.favoriteDrafts(items);
    if (drafts.length === 0) {
      throw new CalendarImportError('暂无已收藏日程。');
    }
    return new CalendarScheduleImportPlan(
      new CalendarImportScope(
        drafts[0].startEpochMs - 366 * 24 * 60 * 60 * 1000,
        drafts[drafts.length - 1].startEpochMs + 366 * 24 * 60 * 60 * 1000),
      drafts);
  }

  static favoriteDrafts(items: PublicDeadlineItem[]): CalendarEventDraft[] {
    const drafts: CalendarEventDraft[] = [];
    const seen: Set<string> = new Set<string>();
    for (const item of items) {
      const identity: string = FavoriteDeadlineCodec.key(item);
      if (seen.has(identity)) {
        continue;
      }
      seen.add(identity);
      const startEpochMs: number | null = CalendarImportLogic.favoriteDeadlineEpochMs(item.deadline);
      if (startEpochMs === null) {
        throw new CalendarImportError('收藏日程“' + item.name + '”的截止时间无效。');
      }
      const marker: string = CalendarImportLogic.favoriteMarkerPrefix +
        Utf8.base64(Utf8.bytes(identity));
      const details: string[] = [];
      if (item.organizer !== null && item.organizer.length > 0) {
        details.push('主办方：' + item.organizer);
      }
      details.push('来源：' + (item.sourceName ?? item.source));
      if (item.officialURL !== null && item.officialURL.length > 0) {
        details.push(item.officialURL);
      }
      details.push('由 Where To Study 导入');
      details.push(marker);
      drafts.push(new CalendarEventDraft(
        marker, item.name, '', details.join('\n'), startEpochMs,
        startEpochMs + 30 * 60 * 1000));
    }
    drafts.sort((lhs: CalendarEventDraft, rhs: CalendarEventDraft) => {
      if (lhs.startEpochMs !== rhs.startEpochMs) {
        return lhs.startEpochMs - rhs.startEpochMs;
      }
      return lhs.marker < rhs.marker ? -1 : (lhs.marker > rhs.marker ? 1 : 0);
    });
    return drafts;
  }

  private static eventDraftsFrom(
    schedule: ScheduleSnapshot, termStart: DateParts, slots: SlotMetadata[]
  ): CalendarEventDraft[] {
    const drafts: CalendarEventDraft[] = [];
    const markers: Set<string> = new Set<string>();
    for (const course of schedule.courses) {
      if (course.weekday < 1 || course.weekday > 7 ||
        course.startSlot < 0 || course.startSlot >= slots.length ||
        course.endSlot < 0 || course.endSlot >= slots.length ||
        course.startSlot > course.endSlot) {
        throw CalendarImportError.invalidCourse(course.name);
      }
      const startTime: string = slots[course.startSlot].start;
      const endTime: string = slots[course.endSlot].end;
      const weeks: number[] = [];
      const seen: Set<number> = new Set<number>();
      for (const week of course.weekNumbers) {
        if (week > 0 && !seen.has(week)) {
          seen.add(week);
          weeks.push(week);
        }
      }
      weeks.sort((a: number, b: number) => a - b);
      for (const week of weeks) {
        const dayOffset: number = (week - 1) * 7 + (course.weekday - 1);
        const day: DateParts = StrictDates.addDays(termStart, dayOffset);
        if (!ScheduleLogic.effectiveCoursesOn(day, schedule, slots).some(
          (effective: Course) => effective.eventKind !== 'exam' && effective.id === course.id)) {
          continue;
        }
        const startEpochMs: number | null = CalendarImportLogic.dateEpochMs(day, startTime);
        const endEpochMs: number | null = CalendarImportLogic.dateEpochMs(day, endTime);
        if (startEpochMs === null || endEpochMs === null || endEpochMs <= startEpochMs) {
          throw CalendarImportError.invalidCourse(course.name);
        }
        const marker: string = CalendarImportLogic.eventMarker(schedule.termID, course.id, week);
        if (markers.has(marker)) {
          continue;
        }
        markers.add(marker);
        const detailLines: string[] = [];
        if (course.teacher.length > 0) {
          detailLines.push('教师：' + course.teacher);
        }
        if (course.sectionText.length > 0) {
          detailLines.push('节次：' + course.sectionText);
        }
        detailLines.push('由 Where To Study 导入');
        detailLines.push(marker);
        drafts.push(new CalendarEventDraft(
          marker, course.name, course.room, detailLines.join('\n'), startEpochMs, endEpochMs));
      }
    }
    if (schedule.examSchedule?.termID === schedule.termID && schedule.examSchedule.status !== 'failed') {
      for (const exam of schedule.examSchedule.items) {
        const day: DateParts | null = StrictDates.parseDateString(exam.date);
        if (day === null) { continue; }
        const event: Course | null = ScheduleLogic.examCourse(exam, termStart);
        if (event === null) { continue; }
        const timed: boolean = ScheduleLogic.hasTime(event);
        const start: number | null = timed ? CalendarImportLogic.dateEpochMs(day, exam.startTime) :
          CalendarImportLogic.dayStartEpochMs(day);
        const end: number | null = timed ? CalendarImportLogic.dateEpochMs(day, exam.endTime) :
          CalendarImportLogic.dayStartEpochMs(StrictDates.addDays(day, 1));
        if (start === null || end === null || end <= start) { continue; }
        const marker: string = CalendarImportLogic.eventMarker(schedule.termID, exam.id, 0);
        if (markers.has(marker)) { continue; }
        markers.add(marker);
        const detailLines: string[] = [timed ? '' : '无时间', AcademicTime.examTimeNote(exam),
          '由 Where To Study 导入', marker].filter((line: string) => line.length > 0);
        drafts.push(new CalendarEventDraft(marker, '考试 · ' + exam.name, exam.room,
          detailLines.join('\n'),
          start, end, !timed));
      }
    }
    drafts.sort((lhs: CalendarEventDraft, rhs: CalendarEventDraft) => {
      if (lhs.startEpochMs !== rhs.startEpochMs) {
        return lhs.startEpochMs - rhs.startEpochMs;
      }
      return lhs.marker < rhs.marker ? -1 : (lhs.marker > rhs.marker ? 1 : 0);
    });
    return drafts;
  }

  static syncPlan(
    drafts: CalendarEventDraft[], scope: CalendarImportScope,
    existingEvents: CalendarExistingEvent[], destinationCalendarIdentifier: string,
    managedMarkerPrefix: string = CalendarImportLogic.markerPrefix
  ): CalendarSyncPlan {
    const ownedEvents: CalendarExistingEvent[] = [];
    for (const event of existingEvents) {
      if (event.marker !== null && event.marker.startsWith(managedMarkerPrefix)) {
        ownedEvents.push(event);
      }
    }
    const scopedOwnedEvents: CalendarExistingEvent[] = [];
    for (const event of ownedEvents) {
      if (scope.contains(event.startEpochMs)) {
        scopedOwnedEvents.push(event);
      }
    }
    const desiredMarkers: Set<string> = new Set<string>();
    for (const draft of drafts) {
      desiredMarkers.add(draft.marker);
    }
    const eventsByMarker: Map<string, CalendarExistingEvent[]> = new Map<string, CalendarExistingEvent[]>();
    for (const event of ownedEvents) {
      if (event.marker === null) {
        continue;
      }
      const list: CalendarExistingEvent[] | undefined = eventsByMarker.get(event.marker);
      if (list === undefined) {
        eventsByMarker.set(event.marker, [event]);
      } else {
        list.push(event);
      }
    }
    for (const list of eventsByMarker.values()) {
      list.sort((lhs: CalendarExistingEvent, rhs: CalendarExistingEvent) => {
        return lhs.identifier < rhs.identifier ? -1 : (lhs.identifier > rhs.identifier ? 1 : 0);
      });
    }

    const inserts: CalendarEventDraft[] = [];
    const matches: CalendarSyncMatch[] = [];
    const deleteIdentifiers: Set<string> = new Set<string>();
    for (const draft of drafts) {
      const candidates: CalendarExistingEvent[] | undefined = eventsByMarker.get(draft.marker);
      if (candidates === undefined || candidates.length === 0) {
        inserts.push(draft);
        continue;
      }
      let selected: CalendarExistingEvent | null = null;
      for (const candidate of candidates) {
        if (CalendarImportLogic.eventMatches(candidate, draft, destinationCalendarIdentifier)) {
          selected = candidate;
          break;
        }
      }
      if (selected === null) {
        selected = candidates[0];
      }
      const needsUpdate: boolean = !CalendarImportLogic.eventMatches(
        selected, draft, destinationCalendarIdentifier);
      matches.push(new CalendarSyncMatch(selected.identifier, draft, needsUpdate));
      for (const duplicate of candidates) {
        if (duplicate.identifier !== selected.identifier) {
          deleteIdentifiers.add(duplicate.identifier);
        }
      }
    }

    for (const event of scopedOwnedEvents) {
      if (event.marker !== null && !desiredMarkers.has(event.marker)) {
        deleteIdentifiers.add(event.identifier);
      }
    }

    const deleteList: string[] = [];
    for (const id of deleteIdentifiers) {
      deleteList.push(id);
    }
    deleteList.sort();
    return new CalendarSyncPlan(inserts, matches, deleteList);
  }

  static eventMarker(termID: string, courseID: string, week: number): string {
    const identity: string = termID + String.fromCharCode(0) + courseID + String.fromCharCode(0) + week.toString();
    return CalendarImportLogic.markerPrefix + Utf8.base64(Utf8.bytes(identity));
  }

  static markerInNotes(notes: string): string | null {
    const lines: string[] = notes.split('\n');
    for (const line of lines) {
      if (line.startsWith(CalendarImportLogic.markerPrefix) ||
        line.startsWith(CalendarImportLogic.favoriteMarkerPrefix)) {
        return line;
      }
    }
    return null;
  }

  private static eventMatches(
    event: CalendarExistingEvent, draft: CalendarEventDraft, destinationCalendarIdentifier: string
  ): boolean {
    return event.title === draft.title &&
      event.location === draft.location &&
      event.notes === draft.notes &&
      event.startEpochMs === draft.startEpochMs &&
      event.endEpochMs === draft.endEpochMs &&
      event.allDay === draft.allDay &&
      event.calendarIdentifier === destinationCalendarIdentifier &&
      event.timeZoneIdentifier === CalendarImportLogic.shanghaiTimeZoneId &&
      CalendarImportLogic.equalReminderMinutes(event.reminderMinutes,
        draft.allDay ? [] : [CalendarImportLogic.reminderOffsetMinutes]);
  }

  private static equalReminderMinutes(lhs: number[], rhs: number[]): boolean {
    if (lhs.length !== rhs.length) {
      return false;
    }
    for (let i = 0; i < lhs.length; i++) {
      if (lhs[i] !== rhs[i]) {
        return false;
      }
    }
    return true;
  }

  private static dateEpochMs(day: DateParts, time: string): number | null {
    const parts: string[] = time.split(':');
    if (parts.length !== 2) {
      return null;
    }
    const hour: number = Number(parts[0]);
    const minute: number = Number(parts[1]);
    if (Number.isNaN(hour) || Number.isNaN(minute) || hour < 0 || hour > 23 ||
      minute < 0 || minute > 59) {
      return null;
    }
    const dayEpoch: number = StrictDates.epochDay(day.year, day.month, day.day);
    return dayEpoch * 86400000 + hour * 3600000 + minute * 60000 - 8 * 3600000;
  }

  private static favoriteDeadlineEpochMs(value: string): number | null {
    const fractionalStart: number = value.indexOf('.');
    let normalized: string = value;
    if (fractionalStart >= 0) {
      const zoneStart: number = value.indexOf('Z', fractionalStart) >= 0 ?
        value.indexOf('Z', fractionalStart) :
        Math.max(value.indexOf('+', fractionalStart), value.indexOf('-', fractionalStart));
      if (zoneStart <= fractionalStart) {
        return null;
      }
      normalized = value.substring(0, fractionalStart) + value.substring(zoneStart);
    }
    return StrictDates.parseFetchedAt(normalized);
  }

  private static dayStartEpochMs(day: DateParts): number {
    const dayEpoch: number = StrictDates.epochDay(day.year, day.month, day.day);
    return dayEpoch * 86400000 - 8 * 3600000;
  }
}
