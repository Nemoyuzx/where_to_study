import { ScheduleShareCodec, ScheduleShareCourse, ScheduleShareDocument, ScheduleShareError,
  ScheduleShareErrorCode } from './ScheduleShare';
import { Utf8 } from './Utf8';

function invalid(): ScheduleShareError {
  return new ScheduleShareError(ScheduleShareErrorCode.invalid);
}

function indexWidth(count: number): number {
  let maximum: number = count - 1;
  let width: number = 0;
  while (maximum > 0) {
    maximum >>>= 1;
    width++;
  }
  return width;
}

// The wire layout is byte-aligned except for the four fixed-width columns.
class CompactWriter {
  readonly data: number[] = [];

  unsigned(value: number): void {
    if (value < 128) {
      this.data.push(value);
    } else {
      this.data.push((value & 127) | 128, value >>> 7);
    }
  }

  string(value: string): void {
    const utf8: number[] = Utf8.bytes(value);
    if (value.length * 2 < utf8.length) {
      this.unsigned(value.length * 4 + 1);
      for (let i: number = 0; i < value.length; i++) {
        const unit: number = value.charCodeAt(i);
        this.data.push(unit & 255, unit >>> 8);
      }
    } else {
      this.unsigned(utf8.length * 2);
      this.data.push(...utf8);
    }
  }

  weeks(values: number[]): void {
    const first: number = values[0];
    const last: number = values[values.length - 1];
    if (values.length === 1) {
      this.data.push(first);
    } else if (last - first + 1 === values.length) {
      this.data.push(64 + first, last);
    } else {
      this.data.push(128 + values.length, ...values);
    }
  }

  column(values: number[], width: number): void {
    if (width === 0) { return; }
    let bits: number = 0;
    let available: number = 0;
    for (const value of values) {
      bits |= value << available;
      available += width;
      while (available >= 8) {
        this.data.push(bits & 255);
        bits >>>= 8;
        available -= 8;
      }
    }
    if (available > 0) { this.data.push(bits); }
  }
}

class CompactReader {
  private offset: number = 0;
  private readonly data: Uint8Array;

  constructor(data: Uint8Array) { this.data = data; }

  byte(): number {
    if (this.offset >= this.data.length) { throw invalid(); }
    return this.data[this.offset++];
  }

  unsigned(): number {
    const first: number = this.byte();
    if (first < 128) { return first; }
    const second: number = this.byte();
    if (second === 0 || second >= 128) { throw invalid(); }
    return (first & 127) | (second << 7);
  }

  count(maximum: number): number {
    const value: number = this.unsigned();
    if (value < 1 || value > maximum) { throw invalid(); }
    return value;
  }

  string(): string {
    const tag: number = this.unsigned();
    const length: number = tag >>> 1;
    const utf16: boolean = (tag & 1) === 1;
    if (length > (utf16 ? 256 : 384) || (utf16 && length % 2 !== 0) ||
      this.offset + length > this.data.length) { throw invalid(); }
    const end: number = this.offset + length;
    let text: string = '';
    if (utf16) {
      while (this.offset < end) {
        const low: number = this.byte();
        text += String.fromCharCode(low | (this.byte() << 8));
      }
    } else {
      while (this.offset < end) { text += this.utf8Character(end); }
    }
    if (!ScheduleShareCodec.isValidField(text)) { throw invalid(); }
    return text;
  }

  // Decode exactly one Unicode scalar, leaving encoded BOMs intact in field text.
  private utf8Character(end: number): string {
    const first: number = this.byte();
    if (first < 128) { return String.fromCharCode(first); }
    let count: number;
    let minimum: number;
    let code: number;
    if (first >= 0xC2 && first <= 0xDF) {
      count = 1; minimum = 0x80; code = first & 0x1F;
    } else if (first >= 0xE0 && first <= 0xEF) {
      count = 2; minimum = 0x800; code = first & 0x0F;
    } else if (first >= 0xF0 && first <= 0xF4) {
      count = 3; minimum = 0x10000; code = first & 0x07;
    } else { throw invalid(); }
    if (this.offset + count > end) { throw invalid(); }
    for (let i: number = 0; i < count; i++) {
      const next: number = this.byte();
      if ((next & 0xC0) !== 0x80) { throw invalid(); }
      code = (code << 6) | (next & 0x3F);
    }
    if (code < minimum || code > 0x10FFFF || (code >= 0xD800 && code <= 0xDFFF)) { throw invalid(); }
    if (code < 0x10000) { return String.fromCharCode(code); }
    const supplementary: number = code - 0x10000;
    return String.fromCharCode(0xD800 + (supplementary >>> 10), 0xDC00 + (supplementary & 1023));
  }

  weeks(): number[] {
    const tag: number = this.byte();
    if (tag >= 1 && tag <= 53) { return [tag]; }
    const values: number[] = [];
    if (tag >= 65 && tag <= 116) {
      const first: number = tag - 64;
      const last: number = this.byte();
      if (last <= first || last > 53) { throw invalid(); }
      for (let week: number = first; week <= last; week++) { values.push(week); }
    } else if (tag >= 130 && tag <= 181) {
      for (let i: number = 0; i < tag - 128; i++) {
        const week: number = this.byte();
        if (week < 1 || week > 53 || (i > 0 && week <= values[i - 1])) { throw invalid(); }
        values.push(week);
      }
    } else { throw invalid(); }
    return values;
  }

  column(count: number, maximum: number): number[] {
    const width: number = indexWidth(maximum);
    if (width === 0) { return new Array<number>(count).fill(0); }
    const values: number[] = [];
    const mask: number = (1 << width) - 1;
    let bits: number = 0;
    let available: number = 0;
    for (let i: number = 0; i < count; i++) {
      while (available < width) {
        bits |= this.byte() << available;
        available += 8;
      }
      const value: number = bits & mask;
      if (value >= maximum) { throw invalid(); }
      values.push(value);
      bits >>>= width;
      available -= width;
    }
    if (bits !== 0) { throw invalid(); }
    return values;
  }

  finished(): boolean { return this.offset === this.data.length; }
}

export class ScheduleShareCompact {
  static encode(document: ScheduleShareDocument): Uint8Array {
    // Validate and normalize exactly as WTS1, without changing row order or multiplicity.
    const normalized: ScheduleShareDocument = ScheduleShareCodec.decode(ScheduleShareCodec.encodeDocument(document));
    return ScheduleShareCompact.encodeNormalized(normalized);
  }

  private static encodeNormalized(document: ScheduleShareDocument): Uint8Array {
    const writer: CompactWriter = new CompactWriter();
    const date: string = document.termStartDate;
    writer.data.push(Number(date.substring(0, 4)) - 2000, Number(date.substring(5, 7)), Number(date.substring(8, 10)));
    writer.unsigned(document.courses.length);
    const pairs: ScheduleShareCourse[] = [];
    const pairKeys: Map<string, number> = new Map<string, number>();
    const rooms: string[] = [];
    const roomKeys: Map<string, number> = new Map<string, number>();
    const weeks: number[][] = [];
    const weekKeys: Map<string, number> = new Map<string, number>();
    const pairIDs: number[] = [];
    const roomIDs: number[] = [];
    const weekIDs: number[] = [];
    const weekdays: number[] = [];
    for (const row of document.courses) {
      const pair: string = JSON.stringify([row.name, row.teacher]);
      const week: string = row.weekNumbers.join(',');
      let pairID: number | undefined = pairKeys.get(pair);
      if (pairID === undefined) {
        pairID = pairs.length; pairKeys.set(pair, pairID); pairs.push(row);
      }
      let roomID: number | undefined = roomKeys.get(row.room);
      if (roomID === undefined) {
        roomID = rooms.length; roomKeys.set(row.room, roomID); rooms.push(row.room);
      }
      let weekID: number | undefined = weekKeys.get(week);
      if (weekID === undefined) {
        weekID = weeks.length; weekKeys.set(week, weekID); weeks.push(row.weekNumbers);
      }
      pairIDs.push(pairID);
      roomIDs.push(roomID);
      weekIDs.push(weekID);
      weekdays.push(row.weekday - 1);
    }
    writer.unsigned(pairs.length);
    for (const pair of pairs) { writer.string(pair.name); writer.string(pair.teacher); }
    writer.unsigned(rooms.length);
    for (const room of rooms) { writer.string(room); }
    writer.unsigned(weeks.length);
    for (const list of weeks) { writer.weeks(list); }
    writer.column(pairIDs, indexWidth(pairs.length));
    writer.column(roomIDs, indexWidth(rooms.length));
    writer.column(weekIDs, indexWidth(weeks.length));
    writer.column(weekdays, 3);
    for (const row of document.courses) { writer.data.push((row.startSlot << 4) | row.endSlot); }
    if (writer.data.length > ScheduleShareCodec.maximumTextLength) {
      throw new ScheduleShareError(ScheduleShareErrorCode.tooLarge);
    }
    return new Uint8Array(writer.data);
  }

  static decode(data: Uint8Array): ScheduleShareDocument {
    if (data.length > ScheduleShareCodec.maximumTextLength) {
      throw new ScheduleShareError(ScheduleShareErrorCode.tooLarge);
    }
    const reader: CompactReader = new CompactReader(data);
    const year: number = reader.byte();
    const month: number = reader.byte();
    const day: number = reader.byte();
    if (year > 99 || month < 1 || month > 12 || day < 1 || day > 31) { throw invalid(); }
    const date: string = (year + 2000).toString() + '-' + month.toString().padStart(2, '0') + '-' +
      day.toString().padStart(2, '0');
    const count: number = reader.count(ScheduleShareCodec.maximumCourses);
    const pairCount: number = reader.count(count);
    const names: string[] = [];
    const teachers: string[] = [];
    for (let i: number = 0; i < pairCount; i++) { names.push(reader.string()); teachers.push(reader.string()); }
    const roomCount: number = reader.count(count);
    const rooms: string[] = [];
    for (let i: number = 0; i < roomCount; i++) { rooms.push(reader.string()); }
    const weekCount: number = reader.count(count);
    const weeks: number[][] = [];
    for (let i: number = 0; i < weekCount; i++) { weeks.push(reader.weeks()); }
    const pairIDs: number[] = reader.column(count, pairCount);
    const roomIDs: number[] = reader.column(count, roomCount);
    const weekIDs: number[] = reader.column(count, weekCount);
    const weekdays: number[] = reader.column(count, 7);
    const rows: ScheduleShareCourse[] = [];
    for (let i: number = 0; i < count; i++) {
      const slots: number = reader.byte();
      rows.push(new ScheduleShareCourse(names[pairIDs[i]], teachers[pairIDs[i]], rooms[roomIDs[i]],
        weekdays[i] + 1, slots >>> 4, slots & 15, weeks[weekIDs[i]]));
    }
    if (!reader.finished()) { throw invalid(); }
    const document: ScheduleShareDocument = new ScheduleShareDocument(date, rows);
    // WTS1 enforces Monday, fields, slots and the complete JSON size. Comparing
    // compact bytes also rejects noncanonical dictionaries, strings and week lists.
    ScheduleShareCodec.encodeDocument(document);
    const canonical: Uint8Array = ScheduleShareCompact.encodeNormalized(document);
    if (canonical.length !== data.length || canonical.some((value: number, index: number): boolean => value !== data[index])) {
      throw invalid();
    }
    return document;
  }
}
