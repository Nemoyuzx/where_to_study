import { systemDateTime } from '@kit.BasicServicesKit';
import { CampusPublicClient, CampusServicesSnapshot } from '../net/CampusPublicClient';

class ServiceClock {
  private readonly serverEpoch: number;
  private readonly uptime: number;

  constructor(serverEpoch: number, uptime: number) {
    this.serverEpoch = serverEpoch;
    this.uptime = uptime;
  }

  now(uptime: number): number {
    return this.serverEpoch + Math.max(0, uptime - this.uptime);
  }
}

@ObservedV2
export class CampusServicesSession {
  static readonly pollIntervalMillis: number = 5 * 60 * 1000;
  static millisUntilNextMinute(epoch: number): number {
    return 60_000 - ((epoch % 60_000 + 60_000) % 60_000);
  }
  @Trace now: number = Date.now();
  @Trace snapshot: CampusServicesSnapshot | null = null;
  @Trace snapshotRevision: number = 0;
  @Trace loading: boolean = false;
  @Trace failed: boolean = false;

  private readonly fetch: () => Promise<CampusServicesSnapshot>;
  private readonly monotonicTime: () => number;
  private readonly wallTime: () => number;
  private clock: ServiceClock | null = null;
  private lastAttempt: number | null = null;
  private pending: Promise<void> | null = null;
  private scopeRevision: number = 0;
  private owners: number = 0;
  private foreground: boolean = false;
  private sampleMode: boolean = false;
  private timer: number = -1;

  constructor(fetch: () => Promise<CampusServicesSnapshot> = CampusPublicClient.services,
    monotonicTime: () => number = (): number => systemDateTime.getUptime(systemDateTime.TimeType.STARTUP),
    wallTime: () => number = Date.now) {
    this.fetch = fetch;
    this.monotonicTime = monotonicTime;
    this.wallTime = wallTime;
  }

  attach(foreground: boolean, sampleMode: boolean): void {
    this.owners++;
    this.setEnvironment(foreground, sampleMode);
  }

  detach(): void {
    this.owners = Math.max(0, this.owners - 1);
    this.updateTimer();
  }

  dispose(): void {
    this.owners = 0;
    this.reset();
    this.updateTimer();
  }

  setEnvironment(foreground: boolean, sampleMode: boolean): void {
    this.foreground = foreground;
    if (this.sampleMode !== sampleMode) {
      this.sampleMode = sampleMode;
      this.reset();
    }
    this.updateTimer();
  }

  private reset(): void {
    this.scopeRevision++;
    this.snapshot = null;
    this.clock = null;
    this.lastAttempt = null;
    this.failed = false;
  }

  private canPoll(): boolean {
    return this.owners > 0 && this.foreground && !this.sampleMode;
  }

  private updateTimer(): void {
    if (!this.canPoll()) {
      if (this.timer >= 0) { clearTimeout(this.timer); }
      this.timer = -1;
      return;
    }
    void this.refresh();
  }

  private scheduleMinuteTick(): void {
    if (this.timer >= 0) { clearTimeout(this.timer); }
    this.timer = -1;
    if (this.canPoll()) {
      this.timer = setTimeout((): void => {
        this.timer = -1;
        void this.refresh();
      }, CampusServicesSession.millisUntilNextMinute(this.now));
    }
  }

  refresh(forced: boolean = false): Promise<void> {
    if (!this.canPoll()) { return Promise.resolve(); }
    const uptime: number = this.monotonicTime();
    this.now = this.clock?.now(uptime) ?? this.wallTime();
    this.scheduleMinuteTick();
    if (this.pending !== null) { return this.pending; }
    if (!forced && this.lastAttempt !== null &&
      uptime - this.lastAttempt < CampusServicesSession.pollIntervalMillis) {
      return Promise.resolve();
    }
    this.loading = true;
    const revision: number = this.scopeRevision;
    const work: Promise<void> = Promise.resolve().then(async (): Promise<void> => {
        if (!this.canPoll() || revision !== this.scopeRevision) { return; }
        this.lastAttempt = this.monotonicTime();
        const snapshot: CampusServicesSnapshot = await this.fetch();
        if (revision !== this.scopeRevision) { return; }
        const received: number = this.monotonicTime();
        this.clock = new ServiceClock(Math.max(snapshot.serverTime, this.clock?.now(received) ?? snapshot.serverTime),
          received);
        this.now = this.clock.now(received);
        this.scheduleMinuteTick();
        this.snapshot = snapshot;
        this.snapshotRevision++;
        this.failed = false;
      }).catch((): void => {
        if (revision === this.scopeRevision) { this.failed = true; }
      }).finally((): void => {
        this.pending = null;
        this.loading = false;
        if (revision !== this.scopeRevision) { void this.refresh(); }
      });
    this.pending = work;
    return work;
  }
}
