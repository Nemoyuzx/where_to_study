import { describe, expect, it } from '@ohos/hypium';
import { ReleaseCheckStatus, ReleaseUpdatePreferences, ReleaseUpdateSession } from '../main/ets/model/ReleaseUpdateSession';
import { ReleaseUpdate, ReleaseUpdateParser } from '../main/ets/net/ReleaseUpdateClient';

interface ManifestRelease {
  tag_name: string;
  html_url: string;
  update_summary: string;
  body: string;
}

interface Manifest {
  repository: string;
  status: string;
  release: ManifestRelease;
}

function manifest(body: string, summary: string = '', tag: string = 'v0.4.10'): string {
  const data: Manifest = {
    repository: 'Nemoyuzx/where_to_study',
    status: 'healthy',
    release: {
      tag_name: tag, html_url: 'https://github.com/Nemoyuzx/where_to_study/releases/tag/' + tag,
      update_summary: summary, body: body
    }
  };
  return JSON.stringify(data);
}

class DelayedWrite {
  finish: () => void = () => {};
  readonly promise: Promise<void> = new Promise<void>((resolve) => { this.finish = resolve; });
}

class MemoryPreferences implements ReleaseUpdatePreferences {
  value: string | null = null;
  reads: number = 0;
  writes: number = 0;
  nextWrite: DelayedWrite | null = null;

  async getString(key: string): Promise<string | null> { this.reads++; return this.value; }
  async setString(key: string, value: string): Promise<void> {
    this.writes++;
    const gate: DelayedWrite | null = this.nextWrite;
    this.nextWrite = null;
    if (gate !== null) { await gate.promise; }
    this.value = value;
  }
  async remove(key: string): Promise<void> { this.value = null; }
}

class PendingRelease {
  private resolve: (release: ReleaseUpdate) => void = () => {};
  private reject: (error: Error) => void = () => {};
  readonly promise: Promise<ReleaseUpdate> = new Promise<ReleaseUpdate>((resolve, reject) => {
    this.resolve = resolve;
    this.reject = reject;
  });

  complete(tag: string): void { this.resolve(new ReleaseUpdate(tag, 'Harmony notes')); }
  fail(): void { this.reject(new Error('offline fixture')); }
}

class UpdateFixture {
  readonly preferences: MemoryPreferences = new MemoryPreferences();
  readonly requests: PendingRelease[] = [];
  now: number = 1800000000000;

  session(): ReleaseUpdateSession {
    return new ReleaseUpdateSession(this.preferences, (): Promise<ReleaseUpdate> => {
      const request: PendingRelease = new PendingRelease();
      this.requests.push(request);
      return request.promise;
    }, (): number => this.now, '0.4.4');
  }
}

async function settle(): Promise<void> {
  for (let i: number = 0; i < 20; i++) { await Promise.resolve(); }
}

export default function releaseUpdateTest() {
  describe('ReleaseUpdateTest', () => {
    it('validates_release_envelope_exact_tag_url_and_stable_flags', 0, () => {
      const base: string = manifest('summary');
      expect(ReleaseUpdateParser.parse(base).tag).assertEqual('v0.4.10');
      const bad: string[] = [
        base.replace('healthy', 'degraded'), base.replace('Nemoyuzx/where_to_study', 'other/repo'),
        base.replace('https://github.com', 'http://github.com'),
        base.replace('tag/v0.4.10', 'tag/v0.4.10?track=1'), base.replace('tag/v0.4.10', 'tag/v0.4.8'),
        base.replace('"tag_name"', '"draft":true,"tag_name"'),
        base.replace('"tag_name"', '"prerelease":"false","tag_name"'),
        manifest('', '', 'v0.04.10'), manifest('', '', 'v0.4.10-beta'),
        manifest('', '', 'v0.4.10\n'), manifest('', '', 'v1000000000.0.0')
      ];
      for (const payload of bad) {
        let rejected: boolean = false;
        try { ReleaseUpdateParser.parse(payload); } catch (e) { rejected = true; }
        expect(rejected).assertTrue();
      }
    });

    it('compares_numeric_version_components', 0, () => {
      expect(ReleaseUpdateParser.isNewer('v0.4.10', 'v0.4.9')).assertTrue();
      expect(ReleaseUpdateParser.isNewer('v1.0.0', 'v0.99.99')).assertTrue();
      expect(ReleaseUpdateParser.isNewer('v0.4.10', 'v0.4.10')).assertFalse();
      expect(ReleaseUpdateParser.isNewer('v0.4.10', 'v0.10.0')).assertFalse();
    });

    it('chooses_platform_notes_and_removes_download_urls', 0, () => {
      const body: string = 'Shared opening.\r\n\r\n## iOS / iPadOS\r\n- Apple only\r\n' +
        '## HarmonyOS\r\n- **Harmony** 通知\r\n- [下载包](https://example.test/releases/download/v0.4.10/a.hap)\r\n' +
        '- [About fixes](https://example.test/docs)\r\n## Linux\r\nLinux only';
      expect(ReleaseUpdateParser.parse(manifest(body, 'Other summary')).notes)
        .assertEqual('• Harmony 通知\n• About fixes');
      expect(ReleaseUpdateParser.parse(manifest('Opening.\n\nMore', 'Published summary')).notes)
        .assertEqual('Published summary');
      expect(ReleaseUpdateParser.parse(manifest('Opening.\n\nMore')).notes).assertEqual('Opening.');
      expect(ReleaseUpdateParser.parse(manifest('# Release notes\nOpening.\n\nMore')).notes).assertEqual('Opening.');
      expect(ReleaseUpdateParser.parse(manifest('新'.repeat(700))).notes.length).assertLess(601);
    });

    it('gates_anonymous_work_on_eligibility_and_foreground', 0, async () => {
      const fixture: UpdateFixture = new UpdateFixture();
      const updates: ReleaseUpdateSession = fixture.session();
      updates.setContext(false, true);
      await updates.checkManually();
      updates.setContext(true, false);
      await updates.checkManually();
      expect(fixture.preferences.reads).assertEqual(0);
      expect(fixture.requests.length).assertEqual(0);
      updates.setContext(true, true);
      await settle();
      expect(fixture.requests.length).assertEqual(1);
      fixture.requests[0].complete('v0.4.3');
      await settle();
      expect(updates.banner).assertNull();
    });

    it('records_failed_attempts_and_restarts_throttle_after_explicit_checks', 0, async () => {
      const fixture: UpdateFixture = new UpdateFixture();
      const updates: ReleaseUpdateSession = fixture.session();
      updates.setContext(true, true);
      await settle();
      fixture.requests[0].fail();
      await settle();
      expect(updates.checkStatus).assertEqual(ReleaseCheckStatus.idle);
      fixture.now += 60 * 60 * 1000;
      const reopened: ReleaseUpdateSession = fixture.session();
      reopened.setContext(true, true);
      await settle();
      expect(fixture.requests.length).assertEqual(1);
      const manual: Promise<void> = reopened.checkManually();
      await settle();
      expect(fixture.requests.length).assertEqual(2);
      fixture.requests[1].complete('v0.4.4');
      await manual;
      expect(reopened.checkStatus).assertEqual(ReleaseCheckStatus.current);
      fixture.now += ReleaseUpdateSession.intervalMs - 1;
      reopened.setContext(true, true);
      await settle();
      expect(fixture.requests.length).assertEqual(2);
      fixture.now++;
      reopened.setContext(true, true);
      await settle();
      expect(fixture.requests.length).assertEqual(3);
      fixture.requests[2].fail();
      await settle();
    });

    it('shows_each_new_release_automatically_once_across_restarts', 0, async () => {
      const fixture: UpdateFixture = new UpdateFixture();
      const updates: ReleaseUpdateSession = fixture.session();
      updates.setContext(true, true);
      await settle();
      fixture.requests[0].complete('v0.4.10');
      await settle();
      expect(updates.banner?.tag).assertEqual('v0.4.10');
      updates.dismissBanner();
      await settle();
      fixture.now += 60 * 60 * 1000;
      const reopened: ReleaseUpdateSession = fixture.session();
      reopened.setContext(true, true);
      await settle();
      expect(fixture.requests.length).assertEqual(1);
      expect(reopened.available?.tag).assertEqual('v0.4.10');
      expect(reopened.available?.notes).assertEqual('Harmony notes');
      expect(reopened.banner).assertNull();
      fixture.now += ReleaseUpdateSession.intervalMs - 60 * 60 * 1000;
      reopened.setContext(true, true);
      await settle();
      fixture.requests[1].complete('v0.4.10');
      await settle();
      expect(reopened.available?.tag).assertEqual('v0.4.10');
      expect(reopened.banner).assertNull();
      fixture.now += ReleaseUpdateSession.intervalMs;
      reopened.setContext(true, true);
      await settle();
      fixture.requests[2].complete('v0.5.0');
      await settle();
      expect(reopened.banner?.tag).assertEqual('v0.5.0');
    });

    it('repeated_release_fills_settings_when_legacy_preferences_have_only_a_notification_tag', 0, async () => {
      const fixture: UpdateFixture = new UpdateFixture();
      fixture.preferences.value = '{"automatic":true,"lastAttempt":1,"lastNotifiedTag":"v0.4.10"}';
      const updates: ReleaseUpdateSession = fixture.session();
      updates.setContext(true, true);
      await settle();
      fixture.requests[0].complete('v0.4.10');
      await settle();
      expect(updates.available?.tag).assertEqual('v0.4.10');
      expect(updates.banner).assertNull();
    });

    it('manual_refresh_and_failure_remove_old_banner_and_persisted_availability', 0, async () => {
      const fixture: UpdateFixture = new UpdateFixture();
      const updates: ReleaseUpdateSession = fixture.session();
      updates.setContext(true, true);
      await settle();
      fixture.requests[0].complete('v0.4.10');
      await settle();
      expect(updates.banner?.tag).assertEqual('v0.4.10');
      const manual: Promise<void> = updates.checkManually();
      expect(updates.checkStatus).assertEqual(ReleaseCheckStatus.checking);
      expect(updates.available).assertNull();
      expect(updates.banner).assertNull();
      await settle();
      fixture.requests[1].fail();
      await manual;
      expect(updates.checkStatus).assertEqual(ReleaseCheckStatus.failed);
      expect(updates.available).assertNull();
      expect(updates.banner).assertNull();
      const reopened: ReleaseUpdateSession = fixture.session();
      reopened.setContext(true, true);
      await settle();
      expect(fixture.requests.length).assertEqual(2);
      expect(reopened.available).assertNull();
      expect(reopened.banner).assertNull();
    });

    it('clock_rollback_drops_future_cached_metadata_and_checks_again', 0, async () => {
      const fixture: UpdateFixture = new UpdateFixture();
      const updates: ReleaseUpdateSession = fixture.session();
      updates.setContext(true, true);
      await settle();
      fixture.requests[0].complete('v0.4.10');
      await settle();
      updates.markBannerPresented('v0.4.10');
      await settle();
      fixture.now -= 60 * 60 * 1000;
      const reopened: ReleaseUpdateSession = fixture.session();
      reopened.setContext(true, true);
      await settle();
      expect(reopened.available).assertNull();
      expect(fixture.requests.length).assertEqual(2);
      fixture.requests[1].complete('v0.4.10');
      await settle();
      expect(reopened.available?.tag).assertEqual('v0.4.10');
      expect(reopened.banner).assertNull();
    });

    it('acknowledges_an_automatic_notice_only_after_the_foreground_banner_is_visible', 0, async () => {
      const fixture: UpdateFixture = new UpdateFixture();
      const updates: ReleaseUpdateSession = fixture.session();
      updates.setContext(true, true);
      await settle();
      updates.setContext(true, false);
      fixture.requests[0].complete('v0.4.10');
      await settle();
      expect(updates.banner).assertNull();
      updates.markBannerPresented('v0.4.10');
      await settle();
      const foreground: ReleaseUpdateSession = fixture.session();
      foreground.setContext(true, true);
      await settle();
      expect(fixture.requests.length).assertEqual(1);
      expect(foreground.banner?.tag).assertEqual('v0.4.10');
      foreground.setContext(true, false);
      foreground.markBannerPresented('v0.4.10');
      foreground.setContext(true, true);
      await settle();
      expect(foreground.banner?.tag).assertEqual('v0.4.10');
      foreground.markBannerPresented('v0.4.10');
      await settle();
      const reopened: ReleaseUpdateSession = fixture.session();
      reopened.setContext(true, true);
      await settle();
      expect(reopened.banner).assertNull();
      expect(reopened.available?.tag).assertEqual('v0.4.10');
    });

    it('manual_check_does_not_join_an_expiration_write_that_has_no_network_request', 0, async () => {
      const fixture: UpdateFixture = new UpdateFixture();
      const updates: ReleaseUpdateSession = fixture.session();
      updates.setContext(true, true);
      await settle();
      fixture.requests[0].complete('v0.4.10');
      await settle();
      await updates.setAutomatic(false);
      fixture.now += ReleaseUpdateSession.intervalMs;
      const gate: DelayedWrite = new DelayedWrite();
      fixture.preferences.nextWrite = gate;
      updates.setContext(true, true);
      await settle();
      expect(updates.available).assertNull();
      const manual: Promise<void> = updates.checkManually();
      expect(updates.checkStatus).assertEqual(ReleaseCheckStatus.checking);
      gate.finish();
      await settle();
      expect(fixture.requests.length).assertEqual(2);
      fixture.requests[1].complete('v0.4.5');
      await manual;
      expect(updates.available?.tag).assertEqual('v0.4.5');
    });

    it('manual_check_joining_a_saved_automatic_result_suppresses_the_pending_banner', 0, async () => {
      const fixture: UpdateFixture = new UpdateFixture();
      const updates: ReleaseUpdateSession = fixture.session();
      updates.setContext(true, true);
      await settle();
      const gate: DelayedWrite = new DelayedWrite();
      fixture.preferences.nextWrite = gate;
      fixture.requests[0].complete('v0.4.10');
      await settle();
      const manual: Promise<void> = updates.checkManually();
      gate.finish();
      await manual;
      expect(updates.checkStatus).assertEqual(ReleaseCheckStatus.available);
      expect(updates.available?.tag).assertEqual('v0.4.10');
      expect(updates.banner).assertNull();
      const reopened: ReleaseUpdateSession = fixture.session();
      reopened.setContext(true, true);
      await settle();
      expect(fixture.requests.length).assertEqual(1);
      expect(reopened.banner).assertNull();
      expect(reopened.available?.tag).assertEqual('v0.4.10');
    });

    it('disabling_retires_automatic_result_and_keeps_manual_checks_available', 0, async () => {
      const fixture: UpdateFixture = new UpdateFixture();
      const updates: ReleaseUpdateSession = fixture.session();
      updates.setContext(true, true);
      await settle();
      await updates.setAutomatic(false);
      fixture.requests[0].complete('v0.4.10');
      await settle();
      expect(updates.banner).assertNull();
      expect(updates.available).assertNull();
      fixture.now += ReleaseUpdateSession.intervalMs;
      const reopened: ReleaseUpdateSession = fixture.session();
      reopened.setContext(true, true);
      await settle();
      expect(reopened.automatic).assertFalse();
      expect(fixture.requests.length).assertEqual(1);
      const manual: Promise<void> = reopened.checkManually();
      await settle();
      fixture.requests[1].complete('v0.4.10');
      await manual;
      expect(reopened.checkStatus).assertEqual(ReleaseCheckStatus.available);
      expect(reopened.available?.tag).assertEqual('v0.4.10');
      expect(reopened.banner).assertNull();
    });

    it('shares_inflight_check_and_drops_results_after_context_or_data_clear', 0, async () => {
      const fixture: UpdateFixture = new UpdateFixture();
      const updates: ReleaseUpdateSession = fixture.session();
      updates.setContext(true, true);
      await settle();
      const firstManual: Promise<void> = updates.checkManually();
      expect(fixture.requests.length).assertEqual(1);
      updates.setContext(false, false);
      fixture.requests[0].complete('v0.4.10');
      await firstManual;
      expect(updates.available).assertNull();
      updates.setContext(true, true);
      const afterReturn: Promise<void> = updates.checkManually();
      await settle();
      expect(fixture.requests.length).assertEqual(2);
      updates.beginClear();
      await updates.clearPreferences();
      fixture.requests[1].complete('v0.4.10');
      await afterReturn;
      updates.endClear();
      expect(updates.checkStatus).assertEqual(ReleaseCheckStatus.idle);
      expect(updates.banner).assertNull();
      expect(fixture.preferences.value).assertNull();
      expect(updates.automatic).assertTrue();
    });
  });
}
