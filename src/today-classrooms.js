import {getCampusClassrooms, isValidAccountScope, normalizeCampusId, normalizeClassroomsCache, normalizeError} from './planner-domain.js'

export function todayClassroomsCache(data, today, campusId) {
  const cache = normalizeClassroomsCache(data)
  const campus = cache?.target_date === today ? getCampusClassrooms(cache, campusId) : null
  return campus?.campus_id && campus.target_date === today && Array.isArray(campus.rooms) ? cache : null
}

export async function loadTodayClassrooms(command, {today, campusId, refresh, signal}) {
  if (!refresh) {
    const saved = await command('load_saved_classrooms').catch(() => null)
    const cached = todayClassroomsCache(saved, today, campusId)
    if (cached) return cached
  }
  signal?.throwIfAborted()
  const data = await command('fetch_classrooms', {account: null, password: null, campus_id: campusId, target_date: today})
  const cache = todayClassroomsCache(data, today, campusId)
  if (!cache) throw new Error('当天空教室获取失败')
  return cache
}

// Keep one day's observations and in-flight requests per campus. A change of
// campus selects another entry; only a new day or revoked credentials retire it.
export class TodayClassroomsSession {
  constructor(command, {preview = false} = {}) {
    this.command = command
    this.preview = preview
    this.listeners = new Set()
    this.pending = new Map()
    this.errors = new Map()
    this.revision = 0
    this.eventRevision = 0
    this.latestEventRead = 0
    this.snapshot = {today: '', campuses: {}, loading: [], errors: [], errorMessages: {}}
    this.hydration = null
    this.skipDisk = false
  }

  subscribe = listener => {
    this.listeners.add(listener)
    return () => this.listeners.delete(listener)
  }
  getSnapshot = () => this.snapshot

  publish(value = {}) {
    this.snapshot = {...this.snapshot, ...value, loading: [...this.pending.keys()], errors: [...this.errors.keys()], errorMessages: Object.fromEntries(this.errors)}
    for (const listener of this.listeners) listener()
  }

  retire(today, skipDisk) {
    this.revision += 1
    this.pending.clear()
    this.errors.clear()
    this.hydration = null
    this.skipDisk = skipDisk
    this.publish({today, campuses: {}})
  }

  setDay(today) {
    if (today !== this.snapshot.today) this.retire(today, false)
  }

  reset = () => this.retire(this.snapshot.today, true)

  accepts(campus, today) {
    return campus?.campus_id && campus.target_date === today && Array.isArray(campus.rooms) &&
      Number.isFinite(Date.parse(campus.fetched_at)) &&
      campus.provider === (this.preview ? 'browser-preview' : 'sjd')
  }

  // Concurrent foreground requests and tray signals may contain overlapping
  // snapshots. Compare the observation of each campus, never the envelope time.
  merge(data, today, preferIncoming = () => false) {
    const cache = normalizeClassroomsCache(data)
    if (cache?.target_date !== today) return
    const campuses = {...this.snapshot.campuses}
    for (const campus of cache.campuses) {
      if (!this.accepts(campus, today)) continue
      const id = normalizeCampusId(campus.campus_id)
      if (!['01', '04'].includes(id) || !campus.campus_id) continue
      const previous = campuses[id]
      const difference = Date.parse(campus.fetched_at) - Date.parse(previous?.fetched_at)
      if (!previous || difference > 0 || (difference === 0 && preferIncoming(id))) campuses[id] = campus
      this.errors.delete(id)
    }
    this.publish({campuses})
  }

  restore(today, revision) {
    if (this.hydration) return this.hydration
    const work = this.command('load_saved_classrooms').then(data => {
      if (revision === this.revision) this.merge(data, today)
    }).catch(() => {}).finally(() => {
      if (this.hydration === work) this.hydration = null
    })
    this.hydration = work
    return work
  }

  load(today, campusId, refresh = false) {
    if (today !== this.snapshot.today) return
    const pending = this.pending.get(campusId)
    if (pending) {
      // A manual refresh joining a disk lookup still requires a network result.
      pending.refresh ||= refresh
      return pending.work
    }
    if (!refresh && this.snapshot.campuses[campusId]) return
    const flight = {refresh}
    const revision = this.revision
    this.pending.set(campusId, flight)
    this.errors.delete(campusId)
    this.publish()
    flight.work = (async () => {
      try {
        if (!flight.refresh && !this.skipDisk) await this.restore(today, revision)
        if (revision !== this.revision || (!flight.refresh && this.snapshot.campuses[campusId])) return
        const cache = await loadTodayClassrooms(this.command, {today, campusId, refresh: true})
        if (revision !== this.revision) return
        if (!this.accepts(getCampusClassrooms(cache, campusId), today)) throw new Error('当天空教室获取失败')
        this.merge(cache, today, id => id === campusId)
      } catch (error) {
        if (revision === this.revision) this.errors.set(campusId, normalizeError(error))
      } finally {
        if (this.pending.get(campusId) === flight) {
          this.pending.delete(campusId)
          this.publish()
        }
      }
    })()
    return flight.work
  }

  async acceptUpdate(today, scope, active) {
    if (today !== this.snapshot.today || !isValidAccountScope(scope)) return
    const revision = this.revision
    const event = ++this.eventRevision
    try {
      const data = await this.command('load_saved_classrooms_for_scope', {account_scope: scope})
      if (active() && revision === this.revision) {
        const isLatest = event > this.latestEventRead
        this.latestEventRead = Math.max(event, this.latestEventRead)
        this.merge(data, today, id => isLatest && !this.pending.has(id))
      }
    } catch { /* The event may belong to credentials which have since changed. */ }
  }
}
