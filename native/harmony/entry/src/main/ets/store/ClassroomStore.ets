// 与 iOS 端 ClassroomStore.swift 对应的空教室本地缓存。
// 缓存版本低于契约版本时直接忽略，保存使用原子写入。
import { CampusClassrooms, ClassroomDefaults, ClassroomsCache } from '../common/Models';
import { StrictDates } from '../common/StrictDates';
import { AppContext } from './AppContext';
import { JsonFile } from './JsonFile';

export interface ClassroomStoring {
  load(): Promise<ClassroomsCache | null>;

  save(cache: ClassroomsCache): Promise<void>;

  clear(): Promise<void>;
}

export class ClassroomCacheLogic {
  static campus(cache: ClassroomsCache | null, day: string, campusID: string): CampusClassrooms | null {
    if (cache?.targetDate !== day) { return null; }
    return cache.campuses.find((campus: CampusClassrooms): boolean =>
      campus.campusID === campusID && campus.targetDate === day) ?? null;
  }

  static merge(existing: ClassroomsCache | null, fetched: ClassroomsCache): ClassroomsCache {
    const day: string = fetched.targetDate;
    if (existing !== null && existing.targetDate > day) { return existing; }
    const campuses: CampusClassrooms[] = [];
    let fetchedAt: string = fetched.fetchedAt;
    for (const campus of ClassroomDefaults.campuses) {
      const old: CampusClassrooms | null = ClassroomCacheLogic.campus(existing, day, campus.id);
      const incoming: CampusClassrooms | null = ClassroomCacheLogic.campus(fetched, day, campus.id);
      const oldTime: number = StrictDates.parseFetchedAt(old?.fetchedAt ?? '') ?? -1;
      const newTime: number = StrictDates.parseFetchedAt(incoming?.fetchedAt ?? '') ?? -1;
      const chosen: CampusClassrooms | null = incoming !== null && (old === null || newTime >= oldTime) ?
        incoming : old;
      if (chosen !== null) {
        campuses.push(chosen);
        if ((StrictDates.parseFetchedAt(chosen.fetchedAt) ?? -1) >
          (StrictDates.parseFetchedAt(fetchedAt) ?? -1)) {
          fetchedAt = chosen.fetchedAt;
        }
      }
    }
    return new ClassroomsCache(fetched.cacheVersion, day, fetchedAt, fetched.realtime, fetched.provider, campuses);
  }
}

// Save and clear share a queue, so late writes cannot restore data cleared for an account change.
export class ClassroomPersistenceCoordinator {
  private readonly store: ClassroomStoring;
  private tail: Promise<void> = Promise.resolve();

  constructor(store: ClassroomStoring) {
    this.store = store;
  }

  async mergeIfCurrent(fetched: ClassroomsCache, isCurrent: () => boolean,
    existing: () => ClassroomsCache | null, publish: (cache: ClassroomsCache) => void): Promise<void> {
    await this.enqueue(async (): Promise<void> => {
      if (!isCurrent()) { return; }
      const merged: ClassroomsCache = ClassroomCacheLogic.merge(existing(), fetched);
      await this.store.save(merged);
      if (isCurrent()) { publish(merged); }
    });
  }

  async clear(): Promise<void> {
    await this.enqueue(async (): Promise<void> => {
      await this.store.clear();
    });
  }

  private enqueue(operation: () => Promise<void>): Promise<void> {
    const task: Promise<void> = this.tail.then(operation);
    this.tail = task.catch((): void => {});
    return task;
  }
}

export class FileClassroomStore implements ClassroomStoring {
  private readonly filePath: string;

  constructor(filePath: string = AppContext.classroomsFilePath()) {
    this.filePath = filePath;
  }

  async load(): Promise<ClassroomsCache | null> {
    const text: string | null = await JsonFile.readText(this.filePath);
    if (text === null) {
      return null;
    }
    let cache: ClassroomsCache;
    try {
      const raw: Record<string, Object> = JSON.parse(text) as Record<string, Object>;
      cache = ClassroomsCache.fromJson(raw);
    } catch (e) {
      throw new Error('本地空教室缓存格式不正确。');
    }
    return cache.cacheVersion >= ClassroomDefaults.cacheVersion ? cache : null;
  }

  async save(cache: ClassroomsCache): Promise<void> {
    const text: string = JSON.stringify(cache.toJson(), null, 2);
    await JsonFile.writeTextAtomic(this.filePath, text);
  }

  async clear(): Promise<void> {
    await JsonFile.removeFile(this.filePath);
  }
}
