import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { JsonUtil } from '../common/JsonUtil';
import { ScheduleShareCodec, ScheduleShareDocument, ScheduleShareError, ScheduleShareErrorCode } from '../common/ScheduleShare';
import { StrictDates } from '../common/StrictDates';
import { Utf8 } from '../common/Utf8';
import { AppContext } from './AppContext';
import { JsonFile } from './JsonFile';

export class SharedScheduleRecord {
  readonly id: string;
  readonly title: string;
  readonly enabled: boolean;
  readonly importedAt: string;
  readonly document: ScheduleShareDocument;

  constructor(id: string, title: string, enabled: boolean, importedAt: string, document: ScheduleShareDocument) {
    this.id = id;
    this.title = title;
    this.enabled = enabled;
    this.importedAt = importedAt;
    this.document = document;
  }
}

export interface SharedScheduleStorage {
  read(): Promise<string | null>;
  write(text: string): Promise<void>;
  clear(): Promise<void>;
}

class FileSharedScheduleStorage implements SharedScheduleStorage {
  private path(): string {
    return AppContext.filesRoot() + '/shared-schedules-v1.json';
  }

  read(): Promise<string | null> {
    return JsonFile.readText(this.path(), SharedScheduleStore.maximumFileBytes);
  }

  write(text: string): Promise<void> {
    return JsonFile.writeTextAtomic(this.path(), text);
  }

  async clear(): Promise<void> {
    const path: string = this.path();
    await JsonFile.removeFile(path + '.tmp');
    await JsonFile.removeFile(path);
  }
}

@ObservedV2
export class SharedScheduleStore {
  static readonly maximumRecords: number = 16;
  static readonly maximumTitleLength: number = 128;
  // The local envelope escapes each already bounded wire text once.
  static readonly maximumFileBytes: number =
    SharedScheduleStore.maximumRecords * (ScheduleShareCodec.maximumTextLength * 2 + 1024) + 32;
  private static readonly idPattern: RegExp = /^[0-9a-f]{32}$/;

  @Trace records: SharedScheduleRecord[] = [];
  @Trace loading: boolean = false;
  private loaded: boolean = false;
  private loadWork: Promise<void> | null = null;
  private pending: Promise<void> = Promise.resolve();
  private signatures: Map<string, string> = new Map<string, string>();
  private readonly storage: SharedScheduleStorage;
  private readonly makeID: () => string;
  private readonly clock: () => number;

  constructor(storage: SharedScheduleStorage = new FileSharedScheduleStorage(),
    makeID: () => string = SharedScheduleStore.randomID, clock: () => number = Date.now) {
    this.storage = storage;
    this.makeID = makeID;
    this.clock = clock;
  }

  load(): Promise<void> {
    if (this.loaded) { return Promise.resolve(); }
    if (this.loadWork !== null) { return this.loadWork; }
    this.loading = true;
    this.loadWork = this.enqueue((): Promise<void> => this.hydrate()).finally((): void => {
      this.loading = false;
      this.loadWork = null;
    });
    return this.loadWork;
  }

  async add(document: ScheduleShareDocument, title: string = ''): Promise<SharedScheduleRecord> {
    const normalized: ScheduleShareDocument = ScheduleShareCodec.decode(ScheduleShareCodec.encodeDocument(document));
    const signature: string = ScheduleShareCodec.signature(normalized);
    const label: string = title.trim();
    if (!ScheduleShareCodec.isValidField(label) || label.length > SharedScheduleStore.maximumTitleLength) {
      throw new ScheduleShareError(ScheduleShareErrorCode.invalid);
    }
    return this.enqueue(async (): Promise<SharedScheduleRecord> => {
      await this.hydrate();
      for (const existing of this.signatures.values()) {
        if (existing === signature) { throw new ScheduleShareError(ScheduleShareErrorCode.duplicate); }
      }
      if (this.records.length >= SharedScheduleStore.maximumRecords) {
        throw new ScheduleShareError(ScheduleShareErrorCode.storageFull);
      }
      let id: string;
      try {
        id = this.makeID();
      } catch (e) {
        throw new ScheduleShareError(ScheduleShareErrorCode.storageFailed);
      }
      if (!SharedScheduleStore.idPattern.test(id) || this.signatures.has(id)) {
        throw new ScheduleShareError(ScheduleShareErrorCode.storageFailed);
      }
      const record: SharedScheduleRecord = new SharedScheduleRecord(id,
        label.length > 0 ? label : normalized.termStartDate, false, StrictDates.formatFetchedAt(this.clock()), normalized);
      const next: SharedScheduleRecord[] = [record].concat(this.records);
      await this.persist(next);
      this.signatures.set(id, signature);
      this.records = next;
      return record;
    });
  }

  setEnabled(id: string, enabled: boolean): Promise<void> {
    return this.enqueue(async (): Promise<void> => {
      await this.hydrate();
      const record: SharedScheduleRecord | undefined = this.records.find(
        (item: SharedScheduleRecord): boolean => item.id === id);
      if (record === undefined || record.enabled === enabled) { return; }
      const next: SharedScheduleRecord[] = this.records.map((item: SharedScheduleRecord): SharedScheduleRecord =>
        item === record ? new SharedScheduleRecord(id, record.title, enabled, record.importedAt, record.document) : item);
      await this.persist(next);
      this.records = next;
    });
  }

  remove(id: string): Promise<void> {
    return this.enqueue(async (): Promise<void> => {
      await this.hydrate();
      if (!this.signatures.has(id)) { return; }
      const next: SharedScheduleRecord[] = this.records.filter((item: SharedScheduleRecord): boolean => item.id !== id);
      await this.persist(next);
      this.signatures.delete(id);
      this.records = next;
    });
  }

  clear(): Promise<void> {
    return this.enqueue(async (): Promise<void> => {
      try {
        await this.storage.clear();
      } catch (e) {
        throw new ScheduleShareError(ScheduleShareErrorCode.storageFailed);
      }
      this.signatures.clear();
      this.records = [];
      this.loaded = true;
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
      if (text !== null) {
        const root: Record<string, Object> | null = JsonUtil.parseObject(text);
        if (root === null || root['v'] !== 1 || !Array.isArray(root['records'])) {
          throw new ScheduleShareError(ScheduleShareErrorCode.storageFailed);
        }
        const values: Object[] = root['records'] as Object[];
        if (values.length > SharedScheduleStore.maximumRecords) {
          throw new ScheduleShareError(ScheduleShareErrorCode.storageFailed);
        }
        const records: SharedScheduleRecord[] = [];
        const signatures: Map<string, string> = new Map<string, string>();
        const seen: Set<string> = new Set<string>();
        for (const value of values) {
          const row: Record<string, Object> = JsonUtil.record(value);
          const id: string = JsonUtil.string(row['id']);
          const importedAt: string = JsonUtil.string(row['importedAt']);
          const title: string = JsonUtil.string(row['title']);
          if (!SharedScheduleStore.idPattern.test(id) || signatures.has(id) ||
            typeof row['title'] !== 'string' || !ScheduleShareCodec.isValidField(title) ||
            typeof row['enabled'] !== 'boolean' || StrictDates.parseFetchedAt(importedAt) === null ||
            typeof row['text'] !== 'string') {
            throw new ScheduleShareError(ScheduleShareErrorCode.storageFailed);
          }
          const document: ScheduleShareDocument = ScheduleShareCodec.decode(row['text'] as string);
          const signature: string = ScheduleShareCodec.signature(document);
          if (seen.has(signature)) { throw new ScheduleShareError(ScheduleShareErrorCode.storageFailed); }
          seen.add(signature);
          signatures.set(id, signature);
          records.push(new SharedScheduleRecord(id, title, row['enabled'] as boolean, importedAt, document));
        }
        this.signatures = signatures;
        this.records = records;
      }
      this.loaded = true;
    } catch (e) {
      throw new ScheduleShareError(ScheduleShareErrorCode.storageFailed);
    }
  }

  private async persist(records: SharedScheduleRecord[]): Promise<void> {
    try {
      const rows: Record<string, Object>[] = records.map((record: SharedScheduleRecord): Record<string, Object> => {
        return {
          'id': record.id, 'title': record.title, 'enabled': record.enabled, 'importedAt': record.importedAt,
          'text': ScheduleShareCodec.encodeDocument(record.document)
        };
      });
      const root: Record<string, Object> = { 'v': 1, 'records': rows };
      const text: string = JSON.stringify(root);
      if (Utf8.bytes(text).length > SharedScheduleStore.maximumFileBytes) {
        throw new ScheduleShareError(ScheduleShareErrorCode.storageFull);
      }
      await this.storage.write(text);
    } catch (e) {
      if (e instanceof ScheduleShareError) { throw e; }
      throw new ScheduleShareError(ScheduleShareErrorCode.storageFailed);
    }
  }

  private static randomID(): string {
    const bytes: Uint8Array = cryptoFramework.createRandom().generateRandomSync(16).data;
    return Array.from(bytes).map((byte: number): string => byte.toString(16).padStart(2, '0')).join('');
  }
}
