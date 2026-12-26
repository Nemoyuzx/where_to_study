import { DateParts, StrictDates } from './StrictDates';

export class PersonalActivityDraft {
  readonly title: string;
  readonly date: string;
  readonly allDay: boolean;
  readonly start: string;
  readonly end: string;
  readonly location: string;
  readonly notes: string;

  constructor(title: string, date: string, allDay: boolean, start: string, end: string,
    location: string, notes: string) {
    this.title = title;
    this.date = date;
    this.allDay = allDay;
    this.start = start;
    this.end = end;
    this.location = location;
    this.notes = notes;
  }
}

export class PersonalActivity extends PersonalActivityDraft {
  readonly id: string;

  constructor(id: string, draft: PersonalActivityDraft) {
    super(draft.title, draft.date, draft.allDay, draft.start, draft.end, draft.location, draft.notes);
    this.id = id;
  }

  timeLabel(allDayLabel: string): string {
    return this.allDay ? allDayLabel : this.start + '–' + this.end;
  }
}

export class PersonalActivityValidation {
  static minute(value: string): number | null {
    if (!/^(?:[01][0-9]|2[0-3]):[0-5][0-9]$/.test(value) || value.length !== 5) { return null; }
    return Number(value.substring(0, 2)) * 60 + Number(value.substring(3));
  }

  static date(value: string): DateParts | null {
    const date: DateParts | null = StrictDates.parseDateString(value);
    return date !== null && date.year >= 2000 && date.year <= 2099 ? date : null;
  }

  private static exceedsCodePointLimit(text: string, limit: number): boolean {
    let count: number = 0;
    for (let index: number = 0; index < text.length; index++) {
      if (++count > limit) { return true; }
      const high: number = text.charCodeAt(index);
      if (high >= 0xD800 && high <= 0xDBFF && index + 1 < text.length) {
        const low: number = text.charCodeAt(index + 1);
        if (low >= 0xDC00 && low <= 0xDFFF) { index++; }
      }
    }
    return false;
  }

  static normalize(draft: PersonalActivityDraft): PersonalActivityDraft {
    if (draft.title.trim().length === 0) { throw new Error('请输入活动名称'); }
    if (PersonalActivityValidation.date(draft.date) === null) { throw new Error('请选择有效日期'); }
    if (PersonalActivityValidation.exceedsCodePointLimit(draft.title, 80) ||
      PersonalActivityValidation.exceedsCodePointLimit(draft.location, 120) ||
      PersonalActivityValidation.exceedsCodePointLimit(draft.notes, 500)) { throw new Error('活动内容过长'); }
    if (!draft.allDay) {
      const start: number | null = PersonalActivityValidation.minute(draft.start);
      const end: number | null = PersonalActivityValidation.minute(draft.end);
      if (start === null || end === null) { throw new Error('请检查活动时间'); }
      if (end <= start) { throw new Error('结束时间须晚于开始时间'); }
    }
    return new PersonalActivityDraft(draft.title.trim(), draft.date, draft.allDay, draft.allDay ? '' : draft.start,
      draft.allDay ? '' : draft.end, draft.location.trim(), draft.notes.trim());
  }
}
