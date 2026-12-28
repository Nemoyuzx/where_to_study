import assert from 'node:assert/strict'
import {readFileSync} from 'node:fs'
import test from 'node:test'
import {bundledHolidayYears, createHolidayLoader, fallbackHolidayItems, holidayYearsForView} from '../src/holiday-calendar.js'
import {addDays, shanghaiDateString} from '../src/planner-domain.js'
import {isLegalShuttleHoliday} from '../src/query-domain.js'

const read = path => readFileSync(new URL('../' + path, import.meta.url), 'utf8')
const hour = 3600_000
const annual = year => ({
  year, fetched_at: '2028-01-01T00:00:00+08:00',
  source: 'https://unpkg.com/holiday-calendar@latest/data/CN',
  items: fallbackHolidayItems(2027).map(i => ({...i, date: year + i.date.slice(4)})),
})

test('bundled calendars agree across native clients, Rust and the desktop UI', () => {
  const android = 'native/android/app/src/main/java/com/nemoyu/wheretostudy/nativeapp/'
  const apple = 'native/apple/Sources/Shared/'
  const harmony = 'native/harmony/entry/src/main/ets/'
  const calendars = bundledHolidayYears()
  for (const [year, rest, work] of [[2026,33,6],[2027,29,5]]) {
    const expected = calendars[year].items
    assert.equal(new Set(expected.map(day => day.date)).size, rest + work)
    assert.equal(expected.filter(day=>day.type === 'holiday').length, rest)
    assert.equal(expected.filter(day=>day.type === 'workday').length, work)
    for (const file of [android+'HolidayRepository.kt',apple+'HolidayClient.swift',harmony+'net/parsers/HolidaySourceParser.ets']) {
      const rows = []
      const ranges = read(file).matchAll(/\(["']([^"']+)["'],\s*["'](\d{4}-\d\d-\d\d)["'],\s*["'](\d{4}-\d\d-\d\d)["'],\s*["'](holiday|workday)["']\)/g)
      for (const [, name, start, end, type] of ranges) {
        if (!start.startsWith(year+'-')) continue
        for (let date=start; date<=end; date=addDays(date,1)) rows.push({date,name,type})
      }
      assert.deepEqual(rows.sort((a,b)=>a.date.localeCompare(b.date)),expected,file)
    }
  }
  assert.deepEqual(fallbackHolidayItems(2028),[])
  for (const file of ['src-tauri/src/holidays.rs',android+'AppModels.kt',apple+'Models.swift',harmony+'common/Models.ets']) {
    for (const tag of ['1.5.0','latest']) assert.ok(read(file).includes('https://unpkg.com/holiday-calendar@'+tag+'/data/CN'),file)
  }
})

test('Beijing rollover promotes next year and preloads the following year even on an old calendar page', () => {
  const yearsAt = instant => holidayYearsForView(2025, Number(shanghaiDateString(new Date(instant)).slice(0,4)))
  assert.deepEqual(yearsAt('2027-12-31T15:59:59Z'),[2027,2028,2025,2024,2026])
  assert.deepEqual(yearsAt('2027-12-31T16:00:00Z'),[2028,2029,2025,2024,2026])
  assert.deepEqual(holidayYearsForView(2100,2100),[2100,2099])
  assert.deepEqual(holidayYearsForView(2027,2027),[2027,2028,2026])
  assert.equal(isLegalShuttleHoliday(fallbackHolidayItems(2027),'2027-02-05'),true)
  assert.equal(isLegalShuttleHoliday(fallbackHolidayItems(2027),'2027-02-14'),false)
})

test('unpublished years retry without restart and a clock rollback cannot pin an old response', async () => {
  let now = Date.parse('2027-12-31T23:00:00+08:00')
  let attempts = 0
  const seen = []
  const loader = createHolidayLoader(async year => {
    ++attempts
    if (attempts===1) return {year,source:'unavailable: not published',items:[]}
    if (attempts===2) throw Error('offline')
    return annual(year)
  }, (year,response)=>seen.push(response), ()=>now)
  await loader.load(2028,2027)
  await loader.load(2028,2027)
  assert.equal(attempts,1)
  now+=hour
  await loader.load(2028,2028)
  assert.equal(attempts,2)
  now+=hour
  await loader.load(2028,2028)
  assert.deepEqual(seen,[null,null,annual(2028)])
  now+=hour
  await loader.load(2028,2028)
  assert.equal(attempts,3)
  now-=3*hour
  await loader.load(2028,2027)
  assert.equal(attempts,4)
})

test('requests coalesce, ignore cleared results and never borrow another year',async()=>{
  const next=[], seen=[]
  const loader=createHolidayLoader(()=>new Promise(resolve=>next.push(resolve)),(year,payload)=>seen.push([year,payload]))
  const old=loader.load(2028,2028)
  await loader.load(2028,2028)
  assert.equal(next.length,1)
  loader.clear()
  const current=loader.load(2028,2028)
  next[0](annual(2028))
  await old
  assert.deepEqual(seen,[])
  next[1](annual(2029))
  await current
  assert.deepEqual(seen,[[2028,null]])
})
