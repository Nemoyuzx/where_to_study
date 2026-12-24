export const DESKTOP_UPDATE_STORAGE_KEY = 'where-to-study.desktop-update.v1'
const UPDATE_INTERVAL_MS = 24 * 60 * 60 * 1000
const VERSION_PATTERN = /^(?:0|[1-9]\d{0,8})(?:\.(?:0|[1-9]\d{0,8})){2}$/
const RELEASE_URL_PREFIX = 'https://github.com/Nemoyuzx/where_to_study/releases/tag/v'
const MAX_NOTES_CHARS = 1_500

function defaultPreferences() {
  return { enabled: true, lastAttempt: null, lastNotified: null, release: null }
}

function validVersion(value) {
  return typeof value === 'string' && VERSION_PATTERN.test(value)
}

function cacheRelease(value, checkedAt) {
  if (!validVersion(value?.version) || !Number.isSafeInteger(checkedAt) || checkedAt < 0) return null
  const notes = typeof value.notes === 'string'
    ? Array.from(value.notes.slice(0, MAX_NOTES_CHARS * 2)).slice(0, MAX_NOTES_CHARS).join('') : ''
  return { version: value.version, notes, checkedAt, pendingNotice: value.pendingNotice === true }
}

function releaseResult({version, notes}) {
  return { version, notes, url: `${RELEASE_URL_PREFIX}${version}` }
}

function versionIsNewer(candidate, previous) {
  if (!previous) return true
  const before = previous.split('.').map(Number)
  const after = candidate.split('.').map(Number)
  const index = after.findIndex((number, part) => number !== before[part])
  return index !== -1 && after[index] > before[index]
}

export class DesktopUpdateCheck {
  constructor(request, storage, now = Date.now) {
    this.request = request
    this.storage = storage
    this.now = now
    this.listeners = new Set()
    this.preferences = defaultPreferences()
    try {
      const saved = JSON.parse(this.storage.getItem(DESKTOP_UPDATE_STORAGE_KEY))
      if (saved) {
        this.preferences = {
          enabled: saved.enabled !== false,
          lastAttempt: Number.isSafeInteger(saved.lastAttempt) && saved.lastAttempt >= 0 ? saved.lastAttempt : null,
          lastNotified: validVersion(saved.lastNotified) ? saved.lastNotified : null,
          release: cacheRelease(saved.release, saved.release?.checkedAt),
        }
      }
    } catch {
      // The in-memory state still supplies throttling and notice deduplication.
    }
    this.snapshot = { enabled: this.preferences.enabled, status: 'idle', result: null, notice: null }
    this.active = null
    this.paused = false
    this.foreground = false
    this.installedVersion = null
  }

  subscribe = listener => {
    this.listeners.add(listener)
    return () => this.listeners.delete(listener)
  }

  getSnapshot = () => this.snapshot

  publish(change) {
    this.snapshot = { ...this.snapshot, ...change }
    this.listeners.forEach(listener => listener())
  }

  persist() {
    try {
      this.storage.setItem(DESKTOP_UPDATE_STORAGE_KEY, JSON.stringify(this.preferences))
    } catch {
      // A local storage failure does not prevent an explicit update check.
    }
  }

  setInstalledVersion(version) {
    if (!validVersion(version) || this.installedVersion === version) return
    this.installedVersion = version
    this.restoreRelease()
  }

  restoreRelease() {
    const { release } = this.preferences
    if (!release || !this.installedVersion || this.paused || this.active) return
    const age = this.now() - release.checkedAt
    if (age >= 0 && age < UPDATE_INTERVAL_MS && versionIsNewer(release.version, this.installedVersion)) {
      const result = releaseResult(release)
      this.publish({ status: 'available', result, notice: this.pendingNotice(result) })
    } else {
      this.preferences.release = null
      this.persist()
      this.publish({ status: 'idle', result: null, notice: null })
    }
  }

  setForeground(foreground) {
    if (this.foreground === foreground) return
    this.foreground = foreground
    const notice = this.pendingNotice(this.snapshot.result)
    if (this.snapshot.notice !== notice) this.publish({ notice })
  }

  pendingNotice(result) {
    const { enabled, release, lastNotified } = this.preferences
    if (this.foreground && enabled && release?.pendingNotice && result?.version === release.version &&
      versionIsNewer(release.version, lastNotified)) return result
    return null
  }

  markNoticeDisplayed(version) {
    const { release } = this.preferences
    if (this.snapshot.notice?.version !== version || this.pendingNotice(this.snapshot.result) === null) return
    this.preferences.lastNotified = version
    release.pendingNotice = false
    this.persist()
  }

  setEnabled(enabled) {
    this.preferences.enabled = enabled
    if (!enabled && this.preferences.release) this.preferences.release.pendingNotice = false
    this.persist()
    if (!enabled && this.active?.automatic) {
      this.active.cancelled = true
      this.active = null
      this.publish({ enabled, notice: null, status: 'idle' })
    } else {
      this.publish(enabled ? { enabled } : { enabled, notice: null })
    }
  }

  dismiss() {
    if (this.snapshot.notice) this.markNoticeDisplayed(this.snapshot.notice.version)
    this.publish({ notice: null })
  }

  pause() {
    this.paused = true
    if (this.active) this.active.cancelled = true
    this.active = null
    this.publish({ status: 'idle', result: null, notice: null })
  }

  resume({ clear = false } = {}) {
    if (clear) {
      this.preferences = defaultPreferences()
      try {
        this.storage.removeItem(DESKTOP_UPDATE_STORAGE_KEY)
      } catch {
        this.persist()
      }
      this.publish({ enabled: this.preferences.enabled })
    }
    this.paused = false
    if (!clear) this.restoreRelease()
  }

  async check({ automatic = false } = {}) {
    const { enabled, lastAttempt } = this.preferences
    const now = this.now()
    const lastAttemptAge = lastAttempt === null ? Infinity : now - lastAttempt
    if (this.paused || this.active || (automatic && (!enabled ||
      (lastAttemptAge >= 0 && lastAttemptAge < UPDATE_INTERVAL_MS)))) return

    const attempt = { automatic, cancelled: false }
    this.active = attempt
    this.preferences.lastAttempt = now
    this.preferences.release = null
    this.persist()
    this.publish({ status: 'checking', result: null, notice: null })
    try {
      const reply = await this.request({ automatic })
      if (attempt.cancelled) return
      const release = reply == null ? null : cacheRelease(reply, now)
      if (reply != null && !release) throw new Error('Invalid desktop release metadata')
      const result = release ? releaseResult(release) : null
      if (release) {
        release.pendingNotice = automatic && versionIsNewer(release.version, this.preferences.lastNotified)
        this.preferences.release = release
        this.persist()
      }
      this.publish({ status: result ? 'available' : 'current', result, notice: this.pendingNotice(result) })
    } catch {
      if (!attempt.cancelled) this.publish({ status: automatic ? 'idle' : 'error', result: null, notice: null })
    } finally {
      if (this.active === attempt) this.active = null
    }
  }
}
