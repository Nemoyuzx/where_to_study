import assert from 'node:assert/strict'
import test from 'node:test'
import {roomForecastSession} from '../src/use-room-forecast.js'

const today = '2026-12-14'
const tuesday = '2026-12-15'
const wednesday = '2026-12-16'

function fixture() {
  let time = 0
  const calls = []
  const command = (name, {campus, date}) => new Promise((resolve, reject) => {
    calls.push({name, campus, date, reject,
      respond: (extra = {}) => resolve({
        today, campus_name:campus, date, sample_dates:['2026-12-08'], observed_slots:[],
        rooms:[{building:'教1', room:'101'}], ...extra,
      }),
    })
  })
  return {calls, session:roomForecastSession(command, today, () => time), advance:ms => { time += ms }}
}

test('switching weekday, campus and today never joins a different selection or drops the first request', async () => {
  const {session, calls} = fixture()
  const a = session('西土城', tuesday)
  const b = session('西土城', wednesday)
  const other = session('沙河', tuesday)
  const initial = a.load()
  const second = b.load()
  const across = other.load()
  assert.equal(session('西土城',today), null)
  assert.equal(session('西土城','2026-12-22'), null)
  assert.equal(session(null,tuesday), null)
  assert.equal(session('西土城',tuesday).load(), initial)
  assert.equal(a.retry(), initial)
  assert.deepEqual(calls.map(call => [call.name,call.campus,call.date]), [
    ['get_classroom_forecast','西土城',tuesday],
    ['get_classroom_forecast','西土城',wednesday],
    ['get_classroom_forecast','沙河',tuesday],
  ])
  calls[1].respond()
  await second
  assert.equal(a.read().loading, true)
  assert.equal(b.read().report.date,wednesday)
  let staleNotifications = 0
  const unsubscribe = b.subscribe(() => staleNotifications++)
  calls[2].respond()
  calls[0].respond()
  await Promise.all([initial,across])
  assert.equal(staleNotifications,0)
  assert.equal(other.read().report.campus_name,'沙河')
  assert.equal(b.read().report.date,wednesday)
  const ready = a.read()
  assert.equal(ready.report.date,tuesday)
  assert.equal(ready.loading,false)
  assert.equal(session('西土城',tuesday).read(), ready)
  await a.load()
  await b.load()
  assert.equal(calls.length,3)
  unsubscribe()
})

test('fresh results display immediately, refresh joins pending work and expiry uses completion time', async () => {
  const {session, calls, advance} = fixture()
  const entry = session('沙河',tuesday)
  const first = entry.load()
  advance(30000)
  calls[0].respond()
  await first
  advance(299999)
  await entry.load()
  assert.equal(calls.length,1)
  const rooms = entry.read().rooms
  advance(1)
  const expired = entry.load()
  assert.equal(calls.length,2)
  assert.equal(entry.read().rooms,rooms)
  assert.equal(entry.retry(),expired)
  calls[1].respond({rooms:[]})
  await expired
  await entry.load()
  assert.equal(calls.length,2)
  const manual = entry.retry()
  assert.equal(calls.length,3)
  calls[2].respond({is_holiday:true})
  await manual
  assert.equal(entry.read().report.is_holiday,true)
  assert.deepEqual(entry.read().rooms,[])
})

test('a failed or mismatched forecast can be retried and cannot fill a different date', async () => {
  const {session, calls} = fixture()
  const entry = session('沙河',tuesday)
  const first = entry.load()
  calls[0].reject(new Error('offline'))
  await first
  assert.equal(entry.read().error,true)
  const retry = entry.retry()
  calls[1].respond({date:wednesday})
  await retry
  assert.equal(entry.read().error,true)
  assert.equal(entry.read().report,undefined)
  const again = entry.load()
  calls[2].respond()
  await again
  assert.equal(entry.read().rooms.length,1)
  assert.equal(entry.read().error,undefined)
  assert.equal(calls.length,3)
})

test('a late holiday excludes only that date on both campuses, including another pending response', async () => {
  const {session, calls} = fixture()
  let notifications = 0
  const stop = session.subscribe(() => notifications++)
  const first = session('西土城', tuesday).load()
  const other = session('沙河', tuesday).load()
  const current = session('西土城', wednesday)
  const third = current.load()
  calls[2].respond()
  await third
  calls[0].respond({is_holiday:true})
  await first
  calls[1].respond()
  await other
  assert.deepEqual([...session.holidays()], [tuesday])
  assert.equal(notifications,1)
  assert.equal(session('西土城', tuesday),null)
  assert.equal(session('沙河', tuesday),null)
  assert.equal(current.read().report.date,wednesday)
  assert.equal(current.read().rooms.length,1)
  stop()
})

test('a previous-day response cannot populate the next Beijing day or a newly cleared session', async () => {
  const {session,calls}=fixture()
  const previous = session('沙河',wednesday).load()
  const next = roomForecastSession(async()=>({today:tuesday,date:wednesday,campus_name:'沙河',
    observed_slots:[],sample_dates:['2026-12-09'],rooms:[]}), tuesday)
  await next('沙河',wednesday).load()
  calls[0].respond({is_holiday:true})
  await previous
  assert.equal(next.holidays().size,0)
  assert.equal(next('沙河',wednesday).read().report.today,tuesday)
  assert.equal(next('沙河',tuesday),null)
})
