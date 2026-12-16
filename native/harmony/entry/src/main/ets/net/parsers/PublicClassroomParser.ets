import { JsonUtil } from '../../common/JsonUtil';
import { CampusClassrooms, Classroom, ClassroomDefaults, ClassroomsCache, SlotMetadata } from '../../common/Models';
import { StrictDates } from '../../common/StrictDates';
import { ClassroomClientError } from '../SjdErrors';

export class PublicClassroomParser {
  private static readonly maximumClockSkewMs: number = 5 * 60 * 1000;

  static parse(body: string, targetDate: string, now: number = Date.now()): ClassroomsCache {
    const root: Record<string, Object> | null = JsonUtil.parseObject(body);
    if (root === null || root['cache_version'] !== ClassroomDefaults.cacheVersion ||
      !PublicClassroomParser.matchesDay(root, targetDate) || !Array.isArray(root['campuses'])) {
      throw PublicClassroomParser.invalid();
    }
    const epoch: number = PublicClassroomParser.timestamp(root['fetched_at']);
    const fetchedAt: string = StrictDates.formatFetchedAt(epoch);
    if (fetchedAt.substring(0, 10) !== targetDate || epoch > now + PublicClassroomParser.maximumClockSkewMs) {
      throw PublicClassroomParser.invalid();
    }
    const rows: Object[] = JsonUtil.array(root['campuses']);
    if (rows.length !== ClassroomDefaults.campuses.length) { throw PublicClassroomParser.invalid(); }
    const campuses: CampusClassrooms[] = [];
    for (const campus of ClassroomDefaults.campuses) {
      const matches: Object[] = rows.filter((row: Object): boolean => JsonUtil.record(row)['campus_id'] === campus.id);
      if (matches.length !== 1) { throw PublicClassroomParser.invalid(); }
      const row: Record<string, Object> = JsonUtil.record(matches[0]);
      if (row['campus_name'] !== campus.name || !PublicClassroomParser.matchesDay(row, targetDate) ||
        !Array.isArray(row['rooms'])) { throw PublicClassroomParser.invalid(); }
      if (PublicClassroomParser.timestamp(row['fetched_at']) !== epoch) { throw PublicClassroomParser.invalid(); }
      const observedSlots: Set<number> = PublicClassroomParser.slots(row['observed_slots']);
      const rooms: Classroom[] = [];
      const roomIDs: Set<string> = new Set<string>();
      for (const value of JsonUtil.array(row['rooms'])) {
        const room: Classroom = PublicClassroomParser.room(JsonUtil.record(value), observedSlots);
        if (roomIDs.has(room.id)) { throw PublicClassroomParser.invalid(); }
        roomIDs.add(room.id);
        rooms.push(room);
      }
      if (rooms.length === 0) { throw PublicClassroomParser.invalid(); }
      campuses.push(new CampusClassrooms(campus.id, campus.name, targetDate, fetchedAt, true, 'sjd', rooms));
    }
    return new ClassroomsCache(ClassroomDefaults.cacheVersion, targetDate, fetchedAt, true, 'sjd', campuses);
  }

  private static matchesDay(row: Record<string, Object>, day: string): boolean {
    return row['target_date'] === day && row['realtime'] === true && row['provider'] === 'sjd';
  }

  private static timestamp(value: Object | undefined): number {
    if (typeof value !== 'string') { throw PublicClassroomParser.invalid(); }
    const fraction: RegExpMatchArray | null = value.match(/\.(\d{3})Z$/);
    const wholeSeconds: string = fraction === null ? value : value.substring(0, value.length - 5) + 'Z';
    const epoch: number | null = StrictDates.parseFetchedAt(wholeSeconds);
    if (epoch === null) { throw PublicClassroomParser.invalid(); }
    return epoch + (fraction === null ? 0 : Number(fraction[1]));
  }

  private static room(row: Record<string, Object>, observedSlots: Set<number>): Classroom {
    for (const field of ['id', 'building', 'room', 'name']) {
      const value: Object = row[field];
      if (typeof value !== 'string' || value.trim().length === 0 || value.length > 256) {
        throw PublicClassroomParser.invalid();
      }
    }
    const size: number | null = JsonUtil.nullableNumber(row['size']);
    if ((row['size'] !== null && (size === null || !Number.isSafeInteger(size) || size < 0)) ||
      (row['type'] !== undefined && typeof row['type'] !== 'string') ||
      row['source'] !== 'sjd') { throw PublicClassroomParser.invalid(); }
    for (const slot of PublicClassroomParser.slots(row['available_slots'])) {
      if (!observedSlots.has(slot)) { throw PublicClassroomParser.invalid(); }
    }
    return Classroom.fromJson(row);
  }

  private static slots(value: Object | undefined): Set<number> {
    if (!Array.isArray(value) || value.length === 0) { throw PublicClassroomParser.invalid(); }
    const seen: Set<number> = new Set<number>();
    for (const slot of JsonUtil.array(value)) {
      if (typeof slot !== 'number' || !Number.isInteger(slot) || slot < 0 ||
        slot >= SlotMetadata.defaults.length || seen.has(slot)) { throw PublicClassroomParser.invalid(); }
      seen.add(slot);
    }
    return seen;
  }

  private static invalid(): ClassroomClientError {
    return ClassroomClientError.service('空教室服务返回的数据格式不正确。');
  }
}
