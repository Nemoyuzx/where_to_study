import assert from 'node:assert/strict'
import test from 'node:test'
import { DESKTOP_UPDATE_STORAGE_KEY, DesktopUpdateCheck } from '../src/desktop-update.js'

const day = 24 * 60 * 60 * 1000
const automatic = { automatic: true }
const notice = version => ({ version, notes: '', url: `https://github.com/Nemoyuzx/where_to_study/releases/tag/v${version}` })

function storageFixture() {
  const stored = new Map()
  return {
    getItem: key => stored.get(key) ?? null,
    setItem: (key, value) => stored.set(key, value),
    removeItem: key => stored.delete(key),
  }
}

test('automatic checks share a 24-hour limit across launches and failures', async () => {
  const storage = storageFixture()
  let clock = 10 * day
  let requests = 0
  const request = async () => {
    requests += 1
    throw new Error('offline')
  }
  const first = new DesktopUpdateCheck(request, storage, () => clock)
  await Promise.all([first.check(automatic), first.check(automatic)])
  assert.equal(requests, 1)
  assert.equal(first.getSnapshot().status, 'idle')

  const restarted = new DesktopUpdateCheck(request, storage, () => clock)
  clock += day - 1
  await restarted.check(automatic)
  assert.equal(requests, 1)
  await restarted.check()
  assert.equal(restarted.getSnapshot().status, 'error')
  clock += 1
  await restarted.check(automatic)
  assert.equal(requests, 2)
  clock += day - 1
  await restarted.check(automatic)
  assert.equal(requests, 3)
})

test('automatic release notices are deduplicated across restarts and manual checks show the result', async () => {
  const storage = storageFixture()
  let clock = 0
  let version = '0.4.9'
  const request = async () => notice(version)
  const first = new DesktopUpdateCheck(request, storage, () => clock)
  first.setForeground(true)
  await first.check(automatic)
  assert.equal(first.getSnapshot().notice.version, '0.4.9')
  first.dismiss()
  assert.equal(first.getSnapshot().notice, null)

  const restarted = new DesktopUpdateCheck(request, storage, () => clock)
  restarted.setForeground(true)
  clock += day
  await restarted.check(automatic)
  assert.equal(restarted.getSnapshot().notice, null)
  await restarted.check()
  assert.equal(restarted.getSnapshot().result.version, '0.4.9')
  version = '0.4.10'
  clock += day
  await restarted.check(automatic)
  assert.equal(restarted.getSnapshot().notice.version, '0.4.10')
})

test('manual checks replace old notice and result from the moment the check starts', async () => {
  const responses = []
  const checks = new DesktopUpdateCheck(() => new Promise((resolve, reject) => responses.push({resolve, reject})), storageFixture())
  checks.setForeground(true)
  const automaticRequest = checks.check(automatic)
  responses[0].resolve(notice('0.4.3'))
  await automaticRequest
  assert.equal(checks.getSnapshot().notice.version, '0.4.3')

  const manualRequest = checks.check()
  assert.deepEqual(checks.getSnapshot(), { enabled: true, status: 'checking', result: null, notice: null })
  responses[1].resolve(notice('0.4.4'))
  await manualRequest
  assert.deepEqual(checks.getSnapshot(), { enabled: true, status: 'available', result: notice('0.4.4'), notice: null })

  const offlineRequest = checks.check()
  responses[2].reject(new Error('offline'))
  await offlineRequest
  assert.deepEqual(checks.getSnapshot(), { enabled: true, status: 'error', result: null, notice: null })
})

test('automatic failures retire any earlier result and an unchanged newer release stays available without a banner', async () => {
  let clock = 0
  let offline = false
  const checks = new DesktopUpdateCheck(async () => {
    if (offline) throw new Error('offline')
    return notice('0.4.4')
  }, storageFixture(), () => clock)
  checks.setForeground(true)
  await checks.check(automatic)
  assert.equal(checks.getSnapshot().notice.version, '0.4.4')
  checks.markNoticeDisplayed('0.4.4')
  clock += day
  await checks.check(automatic)
  assert.deepEqual(checks.getSnapshot(), { enabled: true, status: 'available', result: notice('0.4.4'), notice: null })

  clock += day
  offline = true
  await checks.check(automatic)
  assert.deepEqual(checks.getSnapshot(), { enabled: true, status: 'idle', result: null, notice: null })
})

test('restart can recover a recent newer release in settings with bounded local fields and no duplicate banner', async () => {
  const storage = storageFixture()
  let clock = 0
  let requests = 0
  const request = async () => {
    requests += 1
    return { ...notice('0.4.4'), notes: '日'.repeat(2000), ignored: 'release asset' }
  }
  const checks = new DesktopUpdateCheck(request, storage, () => clock)
  checks.setInstalledVersion('0.4.3')
  checks.setForeground(true)
  await checks.check(automatic)
  checks.markNoticeDisplayed('0.4.4')
  const stored = JSON.parse(storage.getItem(DESKTOP_UPDATE_STORAGE_KEY))
  assert.deepEqual(Object.keys(stored.release).sort(), ['checkedAt', 'notes', 'pendingNotice', 'version'])
  assert.equal(stored.release.notes.length, 1500)

  clock = day - 1
  const restarted = new DesktopUpdateCheck(request, storage, () => clock)
  assert.equal(restarted.getSnapshot().result, null)
  restarted.setInstalledVersion('0.4.3')
  restarted.setForeground(true)
  await restarted.check(automatic)
  assert.equal(requests, 1)
  assert.equal(restarted.getSnapshot().status, 'available')
  assert.equal(restarted.getSnapshot().result.url, notice('0.4.4').url)
  assert.equal(restarted.getSnapshot().notice, null)

  const upgraded = new DesktopUpdateCheck(request, storage, () => clock)
  upgraded.setInstalledVersion('0.4.4')
  assert.equal(upgraded.getSnapshot().result, null)
  assert.equal(JSON.parse(storage.getItem(DESKTOP_UPDATE_STORAGE_KEY)).release, null)

  storage.setItem(DESKTOP_UPDATE_STORAGE_KEY, JSON.stringify(stored))
  clock = day
  const expired = new DesktopUpdateCheck(request, storage, () => clock)
  expired.setInstalledVersion('0.4.3')
  assert.equal(expired.getSnapshot().result, null)
})

test('a background completion remains unread across restart until it is displayed in the foreground', async () => {
  const storage = storageFixture()
  const clock = 10 * day
  const preferences = () => JSON.parse(storage.getItem(DESKTOP_UPDATE_STORAGE_KEY))
  let requests = 0
  let resolve
  const request = () => {
    requests += 1
    return new Promise(done => { resolve = done })
  }
  const first = new DesktopUpdateCheck(request, storage, () => clock)
  first.setInstalledVersion('0.4.3')
  first.setForeground(true)
  const inflight = first.check(automatic)
  first.setForeground(false)
  resolve(notice('0.4.4'))
  await inflight
  assert.equal(first.getSnapshot().notice, null)
  assert.equal(preferences().lastNotified, null)
  assert.equal(preferences().release.pendingNotice, true)

  first.setForeground(true)
  assert.equal(first.getSnapshot().notice.version, '0.4.4')
  first.setForeground(false)
  first.markNoticeDisplayed('0.4.4')
  assert.equal(preferences().lastNotified, null)

  const restarted = new DesktopUpdateCheck(request, storage, () => clock)
  restarted.setInstalledVersion('0.4.3')
  assert.equal(restarted.getSnapshot().notice, null)
  restarted.setForeground(true)
  await restarted.check(automatic)
  assert.equal(requests, 1)
  assert.equal(restarted.getSnapshot().notice.version, '0.4.4')
  restarted.markNoticeDisplayed('0.4.4')
  assert.equal(preferences().lastNotified, '0.4.4')
  assert.equal(preferences().release.pendingNotice, false)

  restarted.setForeground(false)
  restarted.setForeground(true)
  assert.equal(restarted.getSnapshot().notice, null)
  assert.equal(restarted.getSnapshot().result.version, '0.4.4')
})

test('a failed check clears the cached release and local-data clearing removes restored metadata', async () => {
  const storage = storageFixture()
  let offline = false
  const request = async () => {
    if (offline) throw new Error('offline')
    return notice('0.4.4')
  }
  const checks = new DesktopUpdateCheck(request, storage)
  await checks.check()
  offline = true
  await checks.check()
  const restarted = new DesktopUpdateCheck(request, storage)
  restarted.setInstalledVersion('0.4.3')
  assert.equal(restarted.getSnapshot().result, null)

  offline = false
  await restarted.check()
  restarted.pause()
  restarted.resume({ clear: true })
  assert.equal(storage.getItem(DESKTOP_UPDATE_STORAGE_KEY), null)
  assert.equal(restarted.getSnapshot().result, null)
})

test('a clock rollback invalidates future metadata and permits one new automatic check', async () => {
  const storage = storageFixture()
  let clock = 10 * day
  let requests = 0
  const request = async () => {
    requests += 1
    return notice('0.4.4')
  }
  const first = new DesktopUpdateCheck(request, storage, () => clock)
  first.setForeground(true)
  await first.check(automatic)
  first.markNoticeDisplayed('0.4.4')

  clock -= 2 * day
  const restarted = new DesktopUpdateCheck(request, storage, () => clock)
  restarted.setInstalledVersion('0.4.3')
  restarted.setForeground(true)
  assert.equal(restarted.getSnapshot().result, null)
  await restarted.check(automatic)
  await restarted.check(automatic)
  assert.equal(requests, 2)
  assert.equal(restarted.getSnapshot().result.version, '0.4.4')
  assert.equal(restarted.getSnapshot().notice, null)
})

test('disabling automatic checks discards an in-flight automatic result and allows manual retry', async () => {
  const storage = storageFixture()
  let resolveAutomatic
  let requests = 0
  const request = () => {
    requests += 1
    return requests === 1 ? new Promise(resolve => { resolveAutomatic = resolve }) : Promise.resolve(notice('0.4.11'))
  }
  const checks = new DesktopUpdateCheck(request, storage)
  const automaticRequest = checks.check(automatic)
  checks.setEnabled(false)
  await checks.check()
  resolveAutomatic(notice('0.4.10'))
  await automaticRequest
  assert.equal(checks.getSnapshot().result.version, '0.4.11')
  assert.equal(checks.getSnapshot().notice, null)
  const restarted = new DesktopUpdateCheck(request, storage)
  await restarted.check(automatic)
  assert.equal(restarted.getSnapshot().enabled, false)
  assert.equal(requests, 2)
})

test('clear blocks concurrent checks and retires late results and stored preferences', async () => {
  const storage = storageFixture()
  let resolve
  let requests = 0
  const checks = new DesktopUpdateCheck(() => {
    requests += 1
    return new Promise(done => { resolve = done })
  }, storage)
  const oldRequest = checks.check(automatic)
  checks.setEnabled(false)
  checks.pause()
  await checks.check()
  assert.equal(requests, 1)
  checks.resume({ clear: true })
  resolve(notice('0.4.10'))
  await oldRequest
  assert.equal(checks.getSnapshot().notice, null)
  assert.equal(checks.getSnapshot().result, null)
  assert.equal(checks.getSnapshot().enabled, true)
  assert.equal(storage.getItem(DESKTOP_UPDATE_STORAGE_KEY), null)
})
