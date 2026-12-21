import { CampusService, CampusServiceHours, ServicePeriod } from '../net/CampusPublicClient';
import { DateParts, StrictDates } from '../common/StrictDates';

export class CampusServiceTimeline {
  static readonly end: number = 1440;

  // Keep one scale for the campus; filters only extend it to midnight for self-service.
  static start(entries: CampusService[], matches: CampusService[]): number {
    if (matches.some((entry: CampusService): boolean => entry.selfService)) { return 0; }
    let earliest: number = 360;
    for (const entry of entries) {
      for (const period of entry.periods) {
        earliest = Math.min(earliest, CampusServiceHours.minutes(period.start));
      }
    }
    return Math.floor(earliest / 60) * 60;
  }

  static position(minute: number, start: number, width: number): number {
    return width * Math.max(0, Math.min(1, (minute - start) / (CampusServiceTimeline.end - start)));
  }

  static ticks(start: number, width: number): number[] {
    if (width < 125) { return [start, CampusServiceTimeline.end]; }
    if (width < 200) { return [start, 720, CampusServiceTimeline.end]; }
    return start === 0 ? [0, 360, 720, 1080, 1440] : [start, 600, 840, 1080, 1440];
  }

  static clock(minute: number): string {
    return Math.floor(minute / 60).toString().padStart(2, '0') + ':' +
      (minute % 60).toString().padStart(2, '0');
  }

  static displayPeriods(entry: CampusService, date: string): ServicePeriod[] {
    const periods: ServicePeriod[] = entry.periodsOn(date);
    const day: DateParts | null = StrictDates.parseDateString(date);
    if (periods.length === 0 && entry.category === '食堂' && entry.weekdaysOnly &&
      day !== null && StrictDates.weekdayMonday1(day) > 5) {
      return entry.periods;
    }
    return periods;
  }

  static hasPeriods(entries: CampusService[], date: string): boolean {
    return entries.some((entry: CampusService): boolean =>
      CampusServiceTimeline.displayPeriods(entry, date).length > 0);
  }

  static meal(entry: CampusService, period: ServicePeriod): boolean {
    return entry.category === '食堂' && period.label.length > 0;
  }

  static muted(entry: CampusService, date: string, status: string): boolean {
    return status === '待确认' || entry.periodsOn(date).length === 0;
  }

  static active(period: ServicePeriod, minute: number, status: string, muted: boolean): boolean {
    return status === '开放中' && !muted && minute >= CampusServiceHours.minutes(period.start) &&
      minute < CampusServiceHours.minutes(period.end);
  }

  static mealColor(dark: boolean): string { return dark ? '#65C7A5' : '#228568'; }
  static continuousColor(dark: boolean): string { return dark ? '#82B1EC' : '#4E80BD'; }
  static momentColor(dark: boolean): string { return dark ? '#FFB46D' : '#BD5B23'; }
}
