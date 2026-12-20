import {useEffect, useMemo, useState, useSyncExternalStore} from 'react'
import {shanghaiDateString} from './planner-domain.js'
import {TodayClassroomsSession} from './today-classrooms.js'

export function useTodayClassrooms(command, {campusId, today, enabled, active, preview, listen}) {
  const session = useMemo(() => new TodayClassroomsSession(command, {preview}), [command, preview])
  const snapshot = useSyncExternalStore(session.subscribe, session.getSnapshot, session.getSnapshot)
  const [resetRevision, setResetRevision] = useState(0)

  useEffect(() => {
    session.setDay(today)
  }, [session, today])
  useEffect(() => () => session.retire('', false), [session])

  useEffect(() => {
    if (!enabled || !active) return
    function ensureCurrent() {
      if (!document.hidden && today === shanghaiDateString()) void session.load(today, campusId)
    }
    ensureCurrent()
    window.addEventListener('focus', ensureCurrent)
    document.addEventListener('visibilitychange', ensureCurrent)
    return () => {
      window.removeEventListener('focus', ensureCurrent)
      document.removeEventListener('visibilitychange', ensureCurrent)
    }
  }, [session, enabled, active, today, campusId, resetRevision])

  useEffect(() => {
    if (!enabled || !listen) return
    let live = true
    const release = listen('classrooms:auto-fetched', ({payload}) => {
      if (live) void session.acceptUpdate(today, payload?.account_scope, () => live)
    })
    return () => {
      live = false
      void release.then(unlisten => unlisten()).catch(() => {})
    }
  }, [session, enabled, listen, today, resetRevision])

  const current = snapshot.today === today && today === shanghaiDateString()
  const classrooms = current ? snapshot.campuses[campusId] : null
  const error = current && snapshot.errors.includes(campusId) && !classrooms
  return {
    classrooms,
    loading: (current && snapshot.loading.includes(campusId)) || (enabled && active && !classrooms && !error),
    error,
    errorMessage: current ? snapshot.errorMessages[campusId] : null,
    retry: () => {
      if (enabled && active && today === shanghaiDateString()) void session.load(today, campusId, true)
    },
    reset: () => {
      session.reset()
      setResetRevision(revision => revision + 1)
    },
  }
}
