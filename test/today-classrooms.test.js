import assert from 'node:assert/strict'
import test from 'node:test'
import React from 'react'
import {shanghaiDateString} from '../src/planner-domain.js'
import {useTodayClassrooms} from '../src/use-today-classrooms.js'
import {TodayClassroomsSession} from '../src/today-classrooms.js'

const today = '2026-12-14'
const tomorrow = '2026-12-15'
const scope = 'opaque-v1:' + '0'.repeat(64)
const campus = (id, hour, rooms = [], target_date = today, provider = 'sjd') => ({
  campus_id: id, target_date, fetched_at: `${target_date}T${hour}:00:00+08:00`, provider, realtime: true, rooms,
})
const snapshot = (...campuses) => ({target_date: today, fetched_at: `${today}T22:00:00+08:00`, campuses})
const tick = () => new Promise(resolve => setImmediate(resolve))
function harness(options) {
  const calls = []
  const session = new TodayClassroomsSession((name, payload) => new Promise((resolve, reject) => {
    calls.push({name, payload, resolve, reject})
  }), options)
  session.setDay(today)
  return {session, calls}
}

const a = campus('01', '09', [{id:'a'}])
const b = campus('04', '10', [])

test('campus changes read only missing coverage, retain the previous campus and force a real manual refresh', async () => {
  const {session, calls} = harness()
  const initial = session.load(today, '01')
  assert.equal(calls[0].name, 'load_saved_classrooms')
  calls[0].resolve(snapshot(a))
  await initial
  assert.equal(calls.length, 1)
  assert.equal(session.getSnapshot().campuses['01'], a)

  const switched = session.load(today, '04')
  assert.equal(session.load(today, '04'), switched)
  assert.deepEqual(session.getSnapshot().loading, ['04'])
  assert.equal(session.getSnapshot().campuses['04'], undefined)
  calls[1].resolve(snapshot(a))
  await tick()
  assert.deepEqual(calls[2].payload, {campus_id:'04', target_date:today})
  assert.equal(session.load(today, '01'), undefined)
  assert.equal(session.getSnapshot().campuses['01'], a)
  calls[2].resolve(snapshot(a, b))
  await switched
  assert.equal(session.getSnapshot().campuses['04'], b)
  assert.equal(session.load(today, '04'), undefined)
  assert.equal(calls.length, 3)

  const refresh = session.load(today, '01', true)
  assert.deepEqual(calls[3].payload, {campus_id:'01', target_date:today})
  const newer = campus('01', '11', [{id:'new-a'}])
  calls[3].resolve(snapshot(newer, campus('04', '08', [{id:'older-b'}])))
  await refresh
  assert.equal(session.getSnapshot().campuses['01'], newer)
  assert.equal(session.getSnapshot().campuses['04'], b)
  assert.deepEqual(session.getSnapshot().loading, [])
})

test('same-day requests join disk restoration, complete independently and do not regress another campus', async () => {
  const {session, calls} = harness()
  const pendingA = session.load(today, '01')
  const pendingB = session.load(today, '04')
  assert.equal(calls.length, 1)
  assert.equal(session.load(today, '01', true), pendingA)
  calls[0].resolve(snapshot(a))
  await tick()
  assert.deepEqual(calls.slice(1).map(c => c.payload.campus_id), ['01','04'])
  calls[2].resolve(snapshot(b))
  await pendingB
  assert.deepEqual(session.getSnapshot().loading, ['01'])
  assert.equal(session.getSnapshot().campuses['04'], b)
  calls[1].resolve(snapshot(campus('01', '10'), campus('04', '09')))
  await pendingA
  assert.equal(session.getSnapshot().campuses['04'], b)
  assert.equal(session.getSnapshot().campuses['01'].fetched_at, `${today}T10:00:00+08:00`)

  const failure = session.load(today, '01', true)
  calls[3].reject(new Error('request failed'))
  await failure
  assert.deepEqual(session.getSnapshot().errors, ['01'])
  assert.equal(session.getSnapshot().campuses['04'], b)
  assert.ok(session.getSnapshot().campuses['01'])
})

test('scope and calendar retirement fence in-flight cache reads, classroom results and scheduled events', async () => {
  const {session, calls} = harness()
  const oldRead = session.load(today, '01')
  session.setDay(tomorrow)
  calls[0].resolve(snapshot(a))
  await oldRead
  assert.equal(calls.length, 1)
  assert.deepEqual(session.getSnapshot().campuses, {})
  session.setDay(today)

  const oldRequest = session.load(today, '04', true)
  const oldEvent = session.acceptUpdate(today, scope, () => true)
  session.reset()
  const current = session.load(today, '01')
  assert.equal(calls[3].name, 'fetch_classrooms')
  assert.deepEqual(calls[3].payload, {campus_id:'01',target_date:today})
  calls[3].resolve(snapshot(a))
  await current
  calls[1].resolve(snapshot(b))
  calls[2].resolve(snapshot(b))
  await Promise.all([oldRequest, oldEvent])
  assert.deepEqual(session.getSnapshot().campuses, {'01':a})
  assert.deepEqual(session.getSnapshot().loading, [])

  await session.acceptUpdate(today, 'invalid-scope', () => true)
  assert.equal(calls.length, 4)
  const late = session.acceptUpdate(today, scope, () => true)
  const latest = session.acceptUpdate(today, scope, () => true)
  calls[5].resolve(snapshot(b, campus('01', '20', [], tomorrow)))
  await latest
  calls[4].resolve(snapshot(campus('04', '08')))
  await late
  assert.deepEqual(session.getSnapshot().campuses, {'01':a, '04':b})
})

test('a whole-campus fallback or background update fills missing coverage without mixing demo or future results', async () => {
  const {session, calls} = harness()
  const fallback = session.load(today, '01', true)
  const guestA = campus('01', '10', [], today, 'public')
  const guestB = campus('04', '10', [], today, 'public')
  calls[0].resolve(snapshot(guestA, guestB))
  await fallback
  assert.equal(session.load(today, '04'), undefined)
  assert.deepEqual(session.getSnapshot().campuses, {'01':guestA, '04':guestB})

  const updated = session.acceptUpdate(today, 'public-classrooms-v1', () => true)
  const next = campus('04', '11', [], today, 'public')
  calls[1].resolve(snapshot(next, campus('01', '11', [], today, 'browser-preview')))
  await updated
  assert.deepEqual(session.getSnapshot().campuses, {'01':guestA, '04':next})
  const staleDay = session.load(today, '01', true)
  calls[2].resolve(snapshot(campus('01', '22', [], tomorrow)))
  await staleDay
  assert.equal(session.getSnapshot().campuses['01'], guestA)
  assert.deepEqual(session.getSnapshot().errors, ['01'])

  const demo = harness({preview:true})
  const demoLoad = demo.session.load(today, '01', true)
  const example = campus('01', '10', [], today, 'browser-preview')
  demo.calls[0].resolve(snapshot(example, guestB))
  await demoLoad
  assert.deepEqual(demo.session.getSnapshot().campuses, {'01':example})
})

test('an academic-only session never reads a public scope event', async () => {
  const {session, calls} = harness({allowPublic:false})
  await session.acceptUpdate(today, 'public-classrooms-v1', () => true)
  assert.deepEqual(calls, [])
})

// Run the production hook with the same dependency/effect lifecycle used by
// the component tests, so page/date choice and focus are tested as UI inputs.
function mountClassroomsHook(command) {
  const slots = []
  let cursor = 0
  const differs = (old, deps) => !old || deps.some((value, index) => !Object.is(value, old.deps[index]))
  const dispatcher = {
    useMemo(create, deps) {
      const index = cursor++
      if (differs(slots[index], deps)) slots[index] = {deps, value:create()}
      return slots[index].value
    },
    useState(initial) {
      const index = cursor++
      slots[index] ||= {value:initial}
      return [slots[index].value, update => { slots[index].value = update(slots[index].value) }]
    },
    useSyncExternalStore(_subscribe, read) { cursor++; return read() },
    useEffect(run, deps) {
      const index = cursor++
      if (differs(slots[index], deps)) slots[index] = {deps, run, cleanup:slots[index]?.cleanup}
    },
  }
  const document = new EventTarget()
  document.hidden = true
  const window = new EventTarget()
  const oldGlobals = {document:globalThis.document, window:globalThis.window}
  globalThis.document = document
  globalThis.window = window
  const props = {today:shanghaiDateString(), campusId:'01', active:false, enabled:true, preview:false, listen:null}
  return {
    props, document, window,
    render() {
      cursor = 0
      const internals = React.__CLIENT_INTERNALS_DO_NOT_USE_OR_WARN_USERS_THEY_CANNOT_UPGRADE
      const oldDispatcher = internals.H
      let result
      internals.H = dispatcher
      try { result = useTodayClassrooms(command, props) } finally { internals.H = oldDispatcher }
      for (const slot of slots) if (slot?.run) {
        slot.cleanup?.()
        const run = slot.run
        slot.run = null
        slot.cleanup = run()
      }
      return result
    },
    unmount() {
      for (const slot of slots) slot?.cleanup?.()
      globalThis.document = oldGlobals.document
      globalThis.window = oldGlobals.window
    },
  }
}

test('planner hook follows active campus, visibility, forecast navigation and explicit refresh', async () => {
  const calls = []
  const view = mountClassroomsHook((name, payload) => new Promise(resolve => calls.push({name, payload, resolve})))
  const day = view.props.today
  const first = campus('01','09',[{id:'first'}],day)
  const second = campus('04','10',[],day)
  const sameDay = (...campuses) => ({target_date:day, campuses})
  try {
    view.render()
    assert.equal(calls.length, 0)
    view.props.active = true
    view.render()
    assert.equal(calls.length, 0)
    view.document.hidden = false
    view.document.dispatchEvent(new Event('visibilitychange'))
    assert.equal(calls[0].name, 'load_saved_classrooms')
    calls[0].resolve(sameDay(first))
    await tick()
    assert.equal(view.render().classrooms, first)

    view.props.active = false
    view.props.campusId = '04'
    view.render().retry()
    assert.equal(calls.length, 1)
    view.props.active = true
    view.render()
    calls[1].resolve(sameDay(first))
    await tick()
    assert.equal(calls[2].payload.campus_id, '04')
    assert.equal(view.render().loading, true)
    assert.equal(view.render().classrooms, undefined)

    view.props.campusId = '01'
    const original = view.render()
    assert.equal(original.classrooms, first)
    assert.equal(original.loading, false)
    calls[2].resolve(sameDay(second))
    await tick()
    view.props.campusId = '04'
    view.render()
    assert.equal(view.render().classrooms, second)
    assert.equal(view.render().loading, false)
    assert.equal(calls.length, 3)

    view.render().retry()
    view.render().retry()
    assert.equal(calls.length, 4)
    assert.equal(calls[3].name, 'fetch_classrooms')
    assert.equal(calls[3].payload.campus_id, '04')
    view.props.enabled = false
    view.render().reset()
    calls[3].resolve(sameDay(campus('04','11',[],day)))
    await tick()
    view.render()
    assert.equal(view.render().classrooms, undefined)
    view.props.enabled = true
    view.render()
    assert.equal(calls[4].name, 'fetch_classrooms')
    assert.equal(calls[4].payload.campus_id, '04')
    calls[4].resolve(sameDay(second))
    await tick()
    assert.equal(view.render().classrooms, second)
  } finally { view.unmount() }
})
