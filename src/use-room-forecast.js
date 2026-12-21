import {useEffect, useMemo, useSyncExternalStore} from 'react'
import {classroomDays, forecastRooms} from './campus-domain.js'

const lifetime = 5 * 60 * 1000
const loading = {loading:true, rooms:[]}
const idle = {loading:false}

// Each Beijing day gets a new store. A selection only subscribes to its own
// campus and date, while earlier requests can still finish and fill the cache.
export function roomForecastSession(command, today, now = Date.now) {
  const entries = new Map()
  const eligible = new Set(classroomDays(today).slice(1))
  let holidays = new Set()
  const subscribers = new Set()

  function query(campus, date) {
    if (!campus || !eligible.has(date) || holidays.has(date)) return null
    const key = JSON.stringify([campus, date])
    if (entries.has(key)) return entries.get(key)

    let current = loading
    let saved = null
    let pending = null
    const listeners = new Set()
    function publish(value) {
      current = value
      for (const listener of listeners) listener()
    }

    function load(force = false) {
      if (holidays.has(date)) return
      if (pending) return pending
      const age = saved === null ? Infinity : now() - saved
      if (!force && age >= 0 && age < lifetime) return
      pending = command('get_classroom_forecast', {campus, date}).then(report => {
        if (holidays.has(date)) return
        const rooms = forecastRooms(report, {today, date, campus})
        if (report.is_holiday) {
          // A holiday is shared across campuses even if the response arrives
          // after switching dates. Never evict a different selected day.
          holidays = new Set([...holidays, date])
          for (const listener of subscribers) listener()
        }
        saved = now()
        publish({report, rooms, loading:false})
      }).catch(() => {
        saved = null
        publish({rooms:[], error:true, loading:false})
      }).finally(() => { pending = null })
      publish(current.report ? {...current, loading:true} : loading)
      return pending
    }
    const entry = {
      read: () => current,
      subscribe(listener) {
        listeners.add(listener)
        return () => listeners.delete(listener)
      },
      load,
      retry: () => load(true),
    }
    entries.set(key, entry)
    return entry
  }

  query.holidays = () => holidays
  query.subscribe = listener => {
    subscribers.add(listener)
    return () => subscribers.delete(listener)
  }
  return query
}

const noForecast = {read:() => idle, subscribe:() => () => {}, load:() => {}, retry:() => {}}

export function useRoomForecast(command, {campus, choice, today, calendarHolidays, revision}) {
  const session = useMemo(() => roomForecastSession(command, today), [command, today, revision])
  const holidays = useSyncExternalStore(session.subscribe, session.holidays, session.holidays)
  const days = useMemo(() => {
    const excluded = new Set(holidays)
    for (const day of calendarHolidays) if (day.type === 'holiday') excluded.add(day.date)
    return classroomDays(today, excluded)
  }, [today, calendarHolidays, holidays])
  const date = days.includes(choice) ? choice : today
  const entry = session(campus, date) ?? noForecast
  const result = useSyncExternalStore(entry.subscribe, entry.read, entry.read)
  useEffect(() => { void entry.load() }, [entry])
  return {...result, retry:entry.retry, days, date}
}
