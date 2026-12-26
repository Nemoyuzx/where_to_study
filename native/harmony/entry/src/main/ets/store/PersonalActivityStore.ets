import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { fileIo } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { JsonUtil } from '../common/JsonUtil';
import { PersonalActivity, PersonalActivityDraft, PersonalActivityValidation } from '../common/PersonalActivity';
import { DateParts, StrictDates } from '../common/StrictDates';
import { Utf8 } from '../common/Utf8';
import { AppContext } from './AppContext';
import { JsonFile } from './JsonFile';

export interface PersonalActivityStorage {
  read(): Promise<string | null>;
  write(text: string): Promise<void>;
  clear(): Promise<void>;
}

class FilePersonalActivityStorage implements PersonalActivityStorage {
  private path(): string {
    return AppContext.filesRoot() + '/personal-activities-v1.json';
  }

  read(): Promise<string | null> {
    return JsonFile.readText(this.path());
  }

  write(text: string): Promise<void> {
    return JsonFile.writeTextAtomic(this.path(), text);
  }

  async clear(): Promise<void> {
    const path: string = this.path();
    await this.removeIfPresent(path + '.tmp');
    await this.removeIfPresent(path);
  }

  private async removeIfPresent(path: string): Promise<void> {
    try {
      await fileIo.unlink(path);
    } catch (e) {
      const noSuchFile: number = 13900002;
      if ((e as BusinessError).code !== noSuchFile) { throw e as Error; }
    }
  }
}

@ObservedV2
export class PersonalActivityStore {
  @Trace revision: number = 0;
  private loaded: boolean = false;
  private pending: Promise<void> = Promise.resolve();
  private records: PersonalActivity[] = [];
  private byDate: Map<string, PersonalActivity[]> = new Map();
  private readonly storage: PersonalActivityStorage;
  private readonly makeID: () => string;

  constructor(storage: PersonalActivityStorage = new FilePersonalActivityStorage(),
    makeID: () => string = PersonalActivityStore.randomID) {
    this.storage = storage;
    this.makeID = makeID;
  }

  on(date: DateParts): PersonalActivity[] {
    // ArkUI reads the revision while evaluating each date projection.
    if (this.revision === 0) { return []; }
    return this.byDate.get(StrictDates.formatDateParts(date)) ?? [];
  }

  load(): Promise<void> {
    return this.enqueue(() => this.hydrate());
  }

  save(id: string | null, draft: PersonalActivityDraft): Promise<PersonalActivity> {
    return this.enqueue(async (): Promise<PersonalActivity> => {
      await this.hydrate();
      const fields: PersonalActivityDraft = PersonalActivityValidation.normalize(draft);
      const record: PersonalActivity = new PersonalActivity(id ?? this.makeID(), fields);
      const exists: boolean = this.records.some((entry: PersonalActivity): boolean => entry.id === record.id);
      if (!PersonalActivityStore.validID(record.id) || (id === null) === exists) {
        throw new Error('活动保存失败');
      }
      const next: PersonalActivity[] = id === null ? this.records.concat(record) :
        this.records.map((entry: PersonalActivity): PersonalActivity => entry.id === id ? record : entry);
      await this.persist(next);
      return record;
    });
  }

  remove(id: string): Promise<void> {
    return this.enqueue(async (): Promise<void> => {
      await this.hydrate();
      const next: PersonalActivity[] = this.records.filter((entry: PersonalActivity): boolean => entry.id !== id);
      if (next.length === this.records.length) { return; }
      await this.persist(next);
    });
  }

  clear(): Promise<void> {
    return this.enqueue(async (): Promise<void> => {
      await this.storage.clear();
      this.publish([]);
    });
  }

  private enqueue<T>(work: () => Promise<T>): Promise<T> {
    const operation: Promise<T> = this.pending.then(work);
    this.pending = operation.then((): void => {}, (): void => {});
    return operation;
  }

  private async hydrate(): Promise<void> {
    if (this.loaded) { return; }
    try {
      const text: string | null = await this.storage.read();
      const records: PersonalActivity[] = [];
      if (text !== null) {
        const root: Record<string, Object> | null = JsonUtil.parseObject(text);
        if (root === null || root['v'] !== 1 || !Array.isArray(root['records'])) {
          throw new Error('活动加载失败');
        }
        const seen: Set<string> = new Set();
        for (const item of root['records'] as Object[]) {
          const row: Record<string, Object> = JsonUtil.record(item);
          if (typeof row['id'] !== 'string' || typeof row['title'] !== 'string' ||
            typeof row['date'] !== 'string' || typeof row['allDay'] !== 'boolean' ||
            typeof row['start'] !== 'string' || typeof row['end'] !== 'string' ||
            typeof row['location'] !== 'string' || typeof row['notes'] !== 'string') {
            throw new Error('活动加载失败');
          }
          const id: string = row['id'] as string;
          if (!PersonalActivityStore.validID(id) || seen.has(id)) { throw new Error('活动加载失败'); }
          seen.add(id);
          const raw: PersonalActivityDraft = new PersonalActivityDraft(row['title'] as string, row['date'] as string,
            row['allDay'] as boolean, row['start'] as string, row['end'] as string, row['location'] as string,
            row['notes'] as string);
          records.push(new PersonalActivity(id, PersonalActivityValidation.normalize(raw)));
        }
      }
      this.publish(records);
    } catch (e) {
      throw new Error('活动加载失败');
    }
  }

  private async persist(records: PersonalActivity[]): Promise<void> {
    const out: Record<string, Object> = { 'v': 1, 'records': records };
    const text: string = JSON.stringify(out);
    if (Utf8.bytes(text).length > JsonFile.defaultMaxBytes) { throw new Error('活动保存失败'); }
    await this.storage.write(text);
    this.publish(records);
  }

  private publish(records: PersonalActivity[]): void {
    const byDate: Map<string, PersonalActivity[]> = new Map();
    for (const record of records) {
      let entries: PersonalActivity[] | undefined = byDate.get(record.date);
      if (entries === undefined) {
        entries = [];
        byDate.set(record.date, entries);
      }
      entries.push(record);
    }
    for (const entries of byDate.values()) {
      entries.sort((left: PersonalActivity, right: PersonalActivity): number =>
        left.start.localeCompare(right.start) || left.end.localeCompare(right.end) ||
          left.title.localeCompare(right.title) || left.id.localeCompare(right.id));
    }
    this.records = records;
    this.byDate = byDate;
    this.loaded = true;
    this.revision++;
  }

  private static validID(id: string): boolean {
    return id.length === 32 && /^[0-9a-f]{32}$/.test(id);
  }

  private static randomID(): string {
    const bytes: Uint8Array = cryptoFramework.createRandom().generateRandomSync(16).data;
    return Array.from(bytes).map((byte: number): string => byte.toString(16).padStart(2, '0')).join('');
  }
}
