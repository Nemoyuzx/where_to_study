import { AppMeta } from '../common/AppMeta';
import { JsonUtil } from '../common/JsonUtil';
import { ReleaseUpdate, ReleaseUpdateClient, ReleaseUpdateParser } from '../net/ReleaseUpdateClient';

export interface ReleaseUpdatePreferences {
  getString(key: string): Promise<string | null>;
  setString(key: string, value: string): Promise<void>;
  remove(key: string): Promise<void>;
}

interface StoredReleaseUpdatePreferences {
  automatic: boolean;
  lastAttempt: number;
  lastNotifiedTag: string;
  pendingNoticeTag: string;
  availableTag: string;
  availableNotes: string;
  availableAt: number;
}

export enum ReleaseCheckStatus {
  idle,
  checking,
  current,
  available,
  failed
}

class ReleaseCheck {
  manual: boolean;
  work: Promise<void> = Promise.resolve();

  constructor(manual: boolean) {
    this.manual = manual;
  }
}

@ObservedV2
export class ReleaseUpdateSession {
  static readonly intervalMs: number = 24 * 60 * 60 * 1000;
  private static readonly preferenceKey: string = 'releaseUpdatePreferencesV1';

  @Trace allowed: boolean = false;
  @Trace ready: boolean = false;
  @Trace automatic: boolean = true;
  @Trace saving: boolean = false;
  @Trace checkStatus: ReleaseCheckStatus = ReleaseCheckStatus.idle;
  @Trace available: ReleaseUpdate | null = null;
  @Trace banner: ReleaseUpdate | null = null;

  private foreground: boolean = false;
  @Trace clearing: boolean = false;
  private generation: number = 0;
  private check: ReleaseCheck | null = null;
  private lastAttempt: number = 0;
  private lastNotifiedTag: string = '';
  private pendingNoticeTag: string = '';
  private cachedRelease: ReleaseUpdate | null = null;
  private cachedAt: number = 0;
  private write: Promise<void> = Promise.resolve();
  private readonly preferences: ReleaseUpdatePreferences;
  private readonly fetch: () => Promise<ReleaseUpdate>;
  private readonly now: () => number;
  private readonly version: string;

  constructor(preferences: ReleaseUpdatePreferences, fetch: () => Promise<ReleaseUpdate> = ReleaseUpdateClient.fetch,
    now: () => number = Date.now, version: string = AppMeta.version) {
    this.preferences = preferences;
    this.fetch = fetch;
    this.now = now;
    this.version = version;
  }

  setContext(allowed: boolean, foreground: boolean): void {
    this.foreground = foreground;
    if (!foreground) { this.banner = null; }
    if (this.allowed !== allowed) {
      this.allowed = allowed;
      this.generation++;
      this.check = null;
      this.saving = false;
      this.ready = false;
      this.checkStatus = ReleaseCheckStatus.idle;
      this.available = null;
      this.banner = null;
    }
    if (allowed && foreground) { void this.startCheck(false); }
  }

  checkManually(): Promise<void> {
    return this.startCheck(true);
  }

  dismissBanner(): void {
    if (this.banner !== null) { this.markBannerPresented(this.banner.tag); }
    this.banner = null;
  }

  markBannerPresented(tag: string): void {
    if (!this.allowed || !this.foreground || !this.automatic || this.banner?.tag !== tag ||
      this.pendingNoticeTag !== tag) { return; }
    this.lastNotifiedTag = tag;
    this.pendingNoticeTag = '';
    void this.persist().catch(() => {});
  }

  async setAutomatic(value: boolean): Promise<boolean> {
    if (!this.allowed || this.clearing || !this.ready || this.saving || this.automatic === value) { return true; }
    this.automatic = value;
    this.saving = true;
    const generation: number = this.generation;
    if (!value) {
      this.banner = null;
      this.pendingNoticeTag = '';
      if (this.check !== null && !this.check.manual) { this.check = null; }
    }
    try {
      await this.persist();
      return true;
    } catch (e) {
      if (generation !== this.generation) { return true; }
      this.automatic = false;
      return false;
    } finally {
      if (generation === this.generation) { this.saving = false; }
    }
  }

  beginClear(): void {
    ++this.generation;
    this.clearing = true;
    this.check = null;
    this.saving = false;
    this.available = null;
    this.banner = null;
    this.cachedRelease = null;
    this.cachedAt = 0;
    this.pendingNoticeTag = '';
    this.checkStatus = ReleaseCheckStatus.idle;
    this.ready = false;
  }

  async clearPreferences(): Promise<void> {
    await this.write.catch(() => {});
    await this.preferences.remove(ReleaseUpdateSession.preferenceKey);
    this.automatic = true;
    this.lastAttempt = 0;
    this.lastNotifiedTag = '';
    this.ready = true;
  }

  endClear(): void {
    this.clearing = false;
  }

  private async startCheck(manual: boolean): Promise<void> {
    if (!this.allowed || this.clearing || this.saving || !this.foreground) { return; }
    if (this.check !== null) {
      if (manual) {
        this.check.manual = true;
        this.showManualCheckInProgress();
      }
      return this.check.work;
    }
    const check: ReleaseCheck = new ReleaseCheck(manual);
    this.check = check;
    if (manual) { this.showManualCheckInProgress(); }
    check.work = this.perform(check);
    await check.work;
  }

  private showManualCheckInProgress(): void {
    this.available = null;
    this.banner = null;
    this.pendingNoticeTag = '';
    this.checkStatus = ReleaseCheckStatus.checking;
  }

  private showPendingBanner(): void {
    if (this.foreground && this.automatic && this.cachedRelease?.tag === this.pendingNoticeTag) {
      this.banner = this.cachedRelease;
    }
  }

  private isRecent(timestamp: number, now: number): boolean {
    return timestamp > 0 && timestamp <= now && now - timestamp < ReleaseUpdateSession.intervalMs;
  }

  private expireCachedRelease(now: number): boolean {
    if (this.cachedRelease === null || this.isRecent(this.cachedAt, now)) { return false; }
    this.cachedRelease = null;
    this.cachedAt = 0;
    this.pendingNoticeTag = '';
    this.available = null;
    this.banner = null;
    if (this.checkStatus === ReleaseCheckStatus.available) { this.checkStatus = ReleaseCheckStatus.idle; }
    return true;
  }

  private async perform(check: ReleaseCheck): Promise<void> {
    try {
      if (!this.ready) {
        // A toggle write may have been pending when the previous context retired.
        await this.write.catch(() => {});
        if (this.check !== check) { return; }
        const saved: string | null = await this.preferences.getString(ReleaseUpdateSession.preferenceKey);
        if (this.check !== check) { return; }
        this.restore(saved);
      }
      const now: number = this.now();
      const expired: boolean = this.expireCachedRelease(now);
      const clockMovedBack: boolean = this.lastAttempt > now;
      if (clockMovedBack) { this.lastAttempt = 0; }
      if (check.manual) {
        this.pendingNoticeTag = '';
      } else {
        this.available = this.cachedRelease;
        this.showPendingBanner();
      }
      if (!this.foreground || (!check.manual && (!this.automatic || this.isRecent(this.lastAttempt, now)))) {
        if (check.manual) { this.checkStatus = ReleaseCheckStatus.idle; }
        if (expired || clockMovedBack) { void this.persist().catch(() => {}); }
        return;
      }
      if (check.manual) {
        this.cachedRelease = null;
        this.cachedAt = 0;
      } else {
        this.checkStatus = ReleaseCheckStatus.idle;
      }
      this.lastAttempt = now;
      await this.persist();
      if (this.check !== check) { return; }
      if (!this.foreground) {
        if (check.manual) { this.checkStatus = ReleaseCheckStatus.idle; }
        return;
      }
      const release: ReleaseUpdate = await this.fetch();
      if (this.check !== check) { return; }
      const isNew: boolean = ReleaseUpdateParser.isNewer(release.tag, 'v' + this.version);
      this.cachedRelease = isNew ? release : null;
      this.cachedAt = isNew ? this.now() : 0;
      const shouldNotify: boolean = !check.manual && isNew && (this.lastNotifiedTag.length === 0 ||
        ReleaseUpdateParser.isNewer(release.tag, this.lastNotifiedTag));
      this.pendingNoticeTag = shouldNotify ? release.tag : '';
      let saved: boolean = true;
      try { await this.persist(); } catch (e) { saved = false; }
      if (this.check !== check) { return; }
      if (check.manual && shouldNotify) {
        // A manual check can join while the automatic result is being saved.
        await this.persist().catch(() => {});
        if (this.check !== check) { return; }
      }
      this.available = this.cachedRelease;
      if (this.banner?.tag !== this.cachedRelease?.tag) { this.banner = null; }
      if (check.manual) {
        this.checkStatus = isNew ? ReleaseCheckStatus.available : ReleaseCheckStatus.current;
      } else if (saved) {
        this.showPendingBanner();
      }
    } catch (e) {
      if (this.check === check && check.manual) {
        this.cachedRelease = null;
        this.cachedAt = 0;
        this.checkStatus = ReleaseCheckStatus.failed;
        if (this.ready) { await this.persist().catch(() => {}); }
      }
    } finally {
      if (this.check === check) { this.check = null; }
    }
  }

  private restore(saved: string | null): void {
    const stored: Record<string, Object> = JsonUtil.parseObject(saved ?? '') ?? {};
    this.automatic = stored['automatic'] !== false;
    const attempt: number = JsonUtil.number(stored['lastAttempt']);
    this.lastAttempt = Number.isSafeInteger(attempt) && attempt > 0 ? attempt : 0;
    const tag: string = JsonUtil.string(stored['lastNotifiedTag']);
    this.lastNotifiedTag = ReleaseUpdateParser.isTag(tag) ? tag : '';
    const availableTag: string = JsonUtil.string(stored['availableTag']);
    const availableNotes: string = JsonUtil.string(stored['availableNotes']);
    const availableAt: number = JsonUtil.number(stored['availableAt']);
    this.cachedAt = Number.isSafeInteger(availableAt) ? availableAt : 0;
    this.cachedRelease = ReleaseUpdateParser.isNewer(availableTag, 'v' + this.version) &&
      availableNotes.length <= ReleaseUpdateParser.maximumNotesLength * 2 ?
      new ReleaseUpdate(availableTag, availableNotes) : null;
    const pendingTag: string = JsonUtil.string(stored['pendingNoticeTag']);
    this.pendingNoticeTag = this.automatic && this.cachedRelease?.tag === pendingTag &&
      (this.lastNotifiedTag.length === 0 || ReleaseUpdateParser.isNewer(pendingTag, this.lastNotifiedTag)) ?
      pendingTag : '';
    this.ready = true;
  }

  private persist(): Promise<void> {
    const snapshot: StoredReleaseUpdatePreferences = {
      automatic: this.automatic,
      lastAttempt: this.lastAttempt,
      lastNotifiedTag: this.lastNotifiedTag,
      pendingNoticeTag: this.pendingNoticeTag,
      availableTag: this.cachedRelease?.tag ?? '',
      availableNotes: this.cachedRelease?.notes ?? '',
      availableAt: this.cachedAt
    };
    const next: Promise<void> = this.write.catch(() => {}).then((): Promise<void> =>
      this.preferences.setString(ReleaseUpdateSession.preferenceKey, JSON.stringify(snapshot)));
    this.write = next;
    return next;
  }
}
