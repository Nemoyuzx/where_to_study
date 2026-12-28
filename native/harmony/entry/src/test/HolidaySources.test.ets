import { describe, expect, it } from '@ohos/hypium';
import { HolidayDayState, HolidayDefaults, HolidayItem, HolidaysSnapshot } from '../main/ets/common/Models';
import { DateParts, StrictDates } from '../main/ets/common/StrictDates';
import { AppModel } from '../main/ets/model/AppModel';
import { HolidayFetching } from '../main/ets/net/HolidayClient';
import { HolidayYearUnpublishedError } from '../main/ets/net/SjdErrors';
import { UrlPolicy } from '../main/ets/net/UrlPolicy';
import { HolidayAnnualCoverage, HolidayOfflineFallback, HolidaySourceParser }
  from '../main/ets/net/parsers/HolidaySourceParser';
import { HolidayStoring } from '../main/ets/store/HolidayStore';
import { holidaySource2027Text } from './fixtures/holiday-source-2027';
import { RecordingFavoritePreferences, testModel } from './FavoriteDeadlineLimit.test';

class HolidayTestStore implements HolidayStoring {
  readonly cached: Map<number, HolidaysSnapshot> = new Map<number, HolidaysSnapshot>();
  readonly saved: HolidaysSnapshot[] = [];
  readonly loads: number[] = [];
  readonly retries: Map<number, number> = new Map<number, number>();
  gate: Promise<void> | null = null;
  failSave: boolean = false;

  async load(year: number): Promise<HolidaysSnapshot | null> {
    this.loads.push(year);
    if (this.gate !== null) { await this.gate; }
    return this.cached.get(year) ?? null;
  }

  async save(snapshot: HolidaysSnapshot): Promise<void> {
    if (this.failSave) { throw new Error('test: write failed'); }
    this.saved.push(snapshot);
  }

  async loadRetryAt(year: number): Promise<number | null> { return this.retries.get(year) ?? null; }

  async saveRetryAt(year: number, retryAt: number): Promise<void> { this.retries.set(year, retryAt); }

  async clear(): Promise<void> { this.cached.clear(); this.retries.clear(); }
}

class HolidayTestClient implements HolidayFetching {
  readonly years: number[] = [];
  readonly replies: Map<number, HolidaysSnapshot> = new Map<number, HolidaysSnapshot>();
  readonly unpublished: Set<number> = new Set<number>();

  async fetch(year: number): Promise<HolidaysSnapshot> {
    this.years.push(year);
    const snapshot: HolidaysSnapshot | undefined = this.replies.get(year);
    if (snapshot !== undefined) { return snapshot; }
    if (this.unpublished.has(year)) { throw new HolidayYearUnpublishedError(); }
    throw new Error('test: offline');
  }
}

function modelWithHolidays(store: HolidayTestStore, client: HolidayTestClient): AppModel {
  return testModel(new RecordingFavoritePreferences('holiday-sources-tests'),
    undefined, undefined, undefined, undefined, undefined,
    undefined, undefined, undefined, undefined, undefined, undefined, undefined, store, client);
}

function snapshot2027(source: string, fetchedAt: string): HolidaysSnapshot {
  return HolidaySourceParser.parse(holidaySource2027Text, 2027, source, fetchedAt);
}

function futureHolidayItems(): HolidayItem[] {
  return ['01-01', '02-01', '02-02', '02-03', '02-04', '04-04', '05-01', '06-01', '09-01', '10-01', '10-02']
    .map((day: string): HolidayItem => new HolidayItem('2028-' + day, '测试', 'holiday'));
}

export default function holidaySourcesTest() {
  describe('HolidaySourcesTest', () => {
    const now: number = Date.parse('2027-01-01T08:00:00+08:00');

    it('fixed_and_latest_urls_keep_the_observed_relative_redirect_on_https_unpkg', 0, () => {
      expect(HolidayDefaults.sourceForYear(2000)).assertEqual('https://unpkg.com/holiday-calendar@1.5.0/data/CN');
      expect(HolidayDefaults.sourceForYear(2027)).assertEqual(HolidayDefaults.sourceForYear(2000));
      const latest: string = HolidayDefaults.sourceForYear(2028) + '/2028.json';
      expect(latest).assertEqual('https://unpkg.com/holiday-calendar@latest/data/CN/2028.json');
      expect(HolidayDefaults.supportsYear(1999)).assertFalse();
      const relative: string = '/holiday-calendar@1.5.0/data/CN/2028.json';
      expect(UrlPolicy.resolveRedirect(latest, relative)).assertEqual('https://unpkg.com' + relative);
      expect(UrlPolicy.allows(UrlPolicy.resolveRedirect(latest, relative), 'unpkg.com')).assertTrue();
      expect(UrlPolicy.allows(UrlPolicy.resolveRedirect(latest, '//example.org/calendar'), 'unpkg.com')).assertFalse();
      expect(UrlPolicy.allows(UrlPolicy.resolveRedirect(latest, 'http://unpkg.com/calendar'), 'unpkg.com')).assertFalse();
    });

    it('offline_2027_matches_every_published_holiday_and_makeup_by_date', 0, () => {
      const remote: HolidaysSnapshot = snapshot2027(HolidayDefaults.source, '2027-01-01T00:00:00+08:00');
      const offline: HolidaysSnapshot = HolidayOfflineFallback.snapshot(2027) as HolidaysSnapshot;
      expect(offline.source).assertEqual('https://www.gov.cn/zhengce/zhengceku/202611/content_7085102.htm');
      expect(offline.items.filter((item: HolidayItem): boolean => item.type === 'holiday').length).assertEqual(29);
      expect(offline.items.filter((item: HolidayItem): boolean => item.type === 'workday').length).assertEqual(5);
      expect(offline.items.length).assertEqual(remote.items.length);
      for (const item of offline.items) {
        expect(remote.items.some((raw: HolidayItem): boolean => raw.date === item.date &&
          raw.type === item.type && raw.name === item.name)).assertTrue();
      }
      expect(HolidayAnnualCoverage.isComplete(remote)).assertTrue();
      expect(HolidayAnnualCoverage.isComplete(new HolidaysSnapshot(2027, remote.source, remote.fetchedAt,
        remote.items.slice(1)))).assertFalse();
      expect(HolidayOfflineFallback.snapshot(2028)).assertNull();
    });

    it('future_coverage_requires_the_annual_holidays_and_rejects_duplicates_without_a_makeup_minimum', 0, () => {
      const items: HolidayItem[] = futureHolidayItems();
      const at: string = '2027-12-01T08:00:00+08:00';
      const source: string = HolidayDefaults.latestSource;
      expect(HolidayAnnualCoverage.isComplete(new HolidaysSnapshot(2028, source, at, items))).assertTrue();
      expect(HolidayAnnualCoverage.isComplete(new HolidaysSnapshot(2028, source, at, items.slice(1)))).assertFalse();
      expect(HolidayAnnualCoverage.isComplete(new HolidaysSnapshot(2028, source, at, items.concat(items[0])))).assertFalse();
      expect(HolidayAnnualCoverage.isComplete(new HolidaysSnapshot(2028, source, at, []))).assertFalse();
    });

    it('cold_disk_read_is_single_flight_and_fresh_cache_stops_a_remote_request', 0, async () => {
      const store = new HolidayTestStore();
      const client = new HolidayTestClient();
      const model: AppModel = modelWithHolidays(store, client);
      store.cached.set(2027, snapshot2027(HolidayDefaults.source, '2027-01-01T00:00:00+08:00'));
      let release: () => void = () => {};
      store.gate = new Promise<void>((resolve) => { release = resolve; });
      const pending: Promise<void> = model.ensureHolidays(2027, false, now);
      await model.ensureHolidays(2027, false, now);
      expect(store.loads.length).assertEqual(1);
      expect(client.years.length).assertEqual(0);
      release();
      await pending;
      expect(client.years.length).assertEqual(0);
      expect(model.holidayDayState(new DateParts(2027, 1, 1))).assertEqual(HolidayDayState.holiday);
      expect(model.holidayDayState(new DateParts(2027, 1, 31))).assertEqual(HolidayDayState.workday);
      expect(model.holidayDayState(new DateParts(2027, 1, 4))).assertEqual(HolidayDayState.ordinary);
      expect(model.holidayDayState(new DateParts(2028, 1, 1))).assertEqual(HolidayDayState.unknown);
    });

    it('failed_upgrade_keeps_a_complete_2026_legacy_cache_and_can_retry_after_an_hour', 0, async () => {
      const oldSource: string = 'https://unpkg.com/holiday-calendar@1.3.3/data/CN';
      const time: number = Date.parse('2026-12-28T08:00:00+08:00');
      const known: HolidaysSnapshot = HolidayOfflineFallback.snapshot(2026) as HolidaysSnapshot;
      const store = new HolidayTestStore();
      const client = new HolidayTestClient();
      const model: AppModel = modelWithHolidays(store, client);
      store.cached.set(2026, new HolidaysSnapshot(2026, oldSource, '2026-12-28T00:00:00+08:00', known.items));
      await model.ensureHolidays(2026, false, time);
      expect(model.holidaysByYear.get(2026)?.source).assertEqual(oldSource);
      expect(model.holidayStatusByYear.get(2026)).assertEqual('节假日更新失败，正在使用本地缓存');
      await model.ensureHolidays(2026, true, time + 1000);
      expect(client.years.length).assertEqual(1);
      client.replies.set(2026, new HolidaysSnapshot(2026, HolidayDefaults.source, '2026-12-28T09:00:00+08:00', known.items));
      store.failSave = true;
      await model.ensureHolidays(2026, false, time + HolidayDefaults.failureRetryMs);
      expect(client.years.length).assertEqual(2);
      expect(model.holidaysByYear.get(2026)?.source).assertEqual(HolidayDefaults.source);
      expect(model.holidayStatusByYear.has(2026)).assertFalse();
    });

    it('complete_2027_cache_from_an_untrusted_source_uses_the_official_builtin', 0, async () => {
      for (const source of ['https://unpkg.com/holiday-calendar@1.3.3/data/CN', 'https://example.org/holidays']) {
        const store = new HolidayTestStore();
        const client = new HolidayTestClient();
        const model: AppModel = modelWithHolidays(store, client);
        store.cached.set(2027, snapshot2027(source, '2027-01-01T00:00:00+08:00'));
        await model.ensureHolidays(2027, false, now);
        expect(model.holidaysByYear.get(2027)?.source).assertEqual(HolidayOfflineFallback.source2027);
        expect(model.holidayStatusByYear.get(2027)).assertEqual('节假日更新失败，正在使用内置数据');
        expect(client.years.length).assertEqual(1);
      }
    });

    it('complete_future_cache_is_only_accepted_from_the_latest_unpkg_path', 0, async () => {
      const time: number = Date.parse('2028-01-01T08:00:00+08:00');
      const day: DateParts = new DateParts(2028, 1, 1);
      const items: HolidayItem[] = futureHolidayItems();
      for (const source of [HolidayDefaults.latestSource, HolidayDefaults.source, 'https://example.org/holidays']) {
        const store = new HolidayTestStore();
        const client = new HolidayTestClient();
        const model: AppModel = modelWithHolidays(store, client);
        store.cached.set(2028, new HolidaysSnapshot(2028, source, '2028-01-01T00:00:00+08:00', items));
        await model.ensureHolidays(2028, false, time);
        const trusted: boolean = source === HolidayDefaults.latestSource;
        expect(model.holidayDayState(day)).assertEqual(trusted ? HolidayDayState.holiday : HolidayDayState.unknown);
        expect(model.holidaysByYear.has(2028)).assertEqual(trusted);
        expect(client.years.length).assertEqual(trusted ? 0 : 1);
        if (!trusted) { expect(model.holidayStatusByYear.get(2028)).assertEqual('节假日数据暂不可用'); }
      }
    });

    it('partial_cache_uses_the_complete_builtin_and_keeps_the_retry_path', 0, async () => {
      const store = new HolidayTestStore();
      const client = new HolidayTestClient();
      const model: AppModel = modelWithHolidays(store, client);
      const published: HolidaysSnapshot = snapshot2027(HolidayDefaults.source, '2027-01-01T00:00:00+08:00');
      store.cached.set(2027, new HolidaysSnapshot(2027, published.source, published.fetchedAt, published.items.slice(1)));
      await model.ensureHolidays(2027, false, now);
      expect(model.holidaysByYear.get(2027)?.source).assertEqual(HolidayOfflineFallback.source2027);
      expect(model.holidayStatusByYear.get(2027)).assertEqual('节假日更新失败，正在使用内置数据');
      await model.ensureHolidays(2027, false, now + HolidayDefaults.failureRetryMs);
      expect(client.years.length).assertEqual(2);
      expect(store.saved.length).assertEqual(0);
    });

    it('unpublished_year_can_retry_on_next_beijing_day_and_rollover_prefetches_the_next_year', 0, async () => {
      const store = new HolidayTestStore();
      const client = new HolidayTestClient();
      const model: AppModel = modelWithHolidays(store, client);
      const rollover: number = Date.parse('2028-01-01T00:00:00+08:00');
      client.unpublished.add(2028);
      await model.ensureHolidays(2028, false, rollover - 1);
      await model.ensureHolidays(2028, true, rollover - 1);
      const restarted: AppModel = modelWithHolidays(store, client);
      await restarted.ensureHolidays(2028, false, rollover - 1);
      expect(client.years.length).assertEqual(1);
      expect(restarted.holidayDayState(new DateParts(2028, 1, 1))).assertEqual(HolidayDayState.unknown);
      expect(store.saved.length).assertEqual(0);
      restarted.refreshHolidayYears(rollover);
      expect(restarted.holidayToday.year).assertEqual(2028);
      await Promise.resolve();
      await Promise.resolve();
      expect(client.years.join(',')).assertEqual('2028,2028,2029');
      expect(StrictDates.millisecondsUntilNextBeijingDay(rollover - 1)).assertEqual(1);
    });
  });
}
