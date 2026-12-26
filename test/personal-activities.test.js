import assert from 'node:assert/strict'
import test from 'node:test'
import { ACTIVITY_STORAGE_KEY, activityEntry, calendarTimeLayout, changeActivity, clearActivities,
  indexActivities, readActivities, validateActivity } from '../src/personal-activities.js'
import { calendarItem, calendarOptions, calendarShare } from '../src/calendar-selection.js'
import { FALLBACK_SLOTS } from '../src/planner-domain.js'

const date = '2026-12-28'
const fixture = {title:'读书会', date, start:'09:00', end:'10:30', location:'私密地点', notes:'私人\n笔记'}
const fullDay = {...fixture, start:'', end:''}
const t = key => key

function createStorage(context) {
  const map = new Map()
  const localStorage = {
    getItem: key => map.get(key) ?? null,
    setItem: (key,value) => map.set(key,value),
    removeItem: key => map.delete(key),
  }
  globalThis.window = {localStorage}
  context.after(() => { delete globalThis.window })
  return localStorage
}

test('events require a real date and either no time or a strictly increasing pair of clocks', () => {
  for (const value of ['2000-01-01','2028-02-29','2099-12-31']) {
    assert.equal(validateActivity({...fixture, date:value}), null)
  }
  for (const value of ['','2026-02-29','2026-13-01','2026-12-00','1999-12-31','2100-01-01']) {
    assert.equal(validateActivity({...fixture, date:value}), '请选择有效日期')
  }
  assert.equal(validateActivity(fullDay), null)
  assert.equal(validateActivity({...fixture, start:'00:00', end:'23:59'}), null)
  for (const [start,end] of [['','10:00'],['00:00',''],['9:00','10:00'],['09:60','12:00'],['23:00','24:00']]) {
    assert.equal(validateActivity({...fixture,start,end}), '请检查活动时间')
  }
  for (const end of ['08:59','09:00']) {
    assert.equal(validateActivity({...fixture,end}), '结束时间须晚于开始时间')
  }
})

test('names, places and notes use Unicode length limits and reject invisible control sequences', () => {
  assert.equal(validateActivity({...fixture,title:'   '}), '请输入活动名称')
  for (const [key, count] of [['title',80],['location',120],['notes',500]]) {
    assert.equal(validateActivity({...fixture,[key]:'🌱'.repeat(count)}), null)
    assert.equal(validateActivity({...fixture,[key]:'🌱'.repeat(count+1)}), '活动内容过长')
    assert.ok(validateActivity({...fixture,[key]:'bad\u001btext'}))
  }
})

test('changes survive reload, preserve duplicate titles and move by stable id, never by position', async context => {
  const storage = createStorage(context)
  const { saved } = await changeActivity(null, {...fixture, title:'  读书会  ', password:'not part of this record'})
  assert.deepEqual(readActivities().records,[{id:saved.id, ...fixture}])
  const {saved:second} = await changeActivity(null, fullDay)
  assert.notEqual(second.id, saved.id)
  const { saved:moved } = await changeActivity(saved, {...fixture,date:'2027-01-01'})
  assert.equal(moved.id, saved.id)
  const indexed = indexActivities(readActivities().records)
  assert.deepEqual(indexed.get(date),[second])
  assert.deepEqual(indexed.get('2027-01-01'),[moved])
  await assert.rejects(changeActivity(saved,null), /Changed/)
  await assert.rejects(changeActivity(saved,fixture), /Changed/)
  await changeActivity(second,null)
  assert.deepEqual(readActivities().records,[moved])
  await changeActivity(moved,null)
  assert.equal(storage.getItem(ACTIVITY_STORAGE_KEY),null)
})

test('storage errors do not erase existing data and explicit clear also removes corrupted records', async context => {
  const storage = createStorage(context)
  for (const bad of ['{', 'null', '[]x', JSON.stringify([{...fixture,id:'a'},{...fixture,id:'a'}]),
    JSON.stringify([{...fixture,id:'z',date:'2026-02-29'}])]) {
    storage.setItem(ACTIVITY_STORAGE_KEY, bad)
    assert.equal(readActivities().error,true)
    await assert.rejects(changeActivity(null,fixture))
    assert.equal(storage.getItem(ACTIVITY_STORAGE_KEY),bad)
  }
  await clearActivities()
  const {saved} = await changeActivity(null,fixture)
  storage.setItem = () => { throw new Error('quota') }
  await assert.rejects(changeActivity(saved,fullDay), /quota/)
  assert.deepEqual(readActivities().records,[saved])
  await clearActivities()
  assert.deepEqual(readActivities().records,[])
})

test('early and late events expand the timeline without changing class placement or adding all-day slots', () => {
  const courses = [{name:'first', start_slot:0,end_slot:1}]
  const records = [fullDay,fixture,{...fixture,start:'00:01',end:'00:05'},{...fixture,start:'23:58',end:'23:59'}]
  const result = calendarTimeLayout(new Map([[date,{dayCourses:courses}]]),indexActivities(records),
    FALLBACK_SLOTS, {start:8,end:22},[])
  assert.deepEqual(result.hours,{start:0,end:24,scale:24/14})
  const { activities, styles } = result.lanes.get(date)
  assert.deepEqual(activities.map(row=>row.start),['00:01','09:00','23:58'])
  assert.equal(courses.length,1)
  assert.equal(styles[0].width,'calc(50% - 2px)')
  assert.equal(styles[2].width,styles[0].width)
  assert.notEqual(styles[0].left,styles[2].left)
  assert.equal(styles[1],undefined)
})

test('short events share space according to visible height, including cards clamped at the bottom', () => {
  const records = [['09:00','09:01'],['09:01','09:02'],['23:38','23:39'],['23:58','23:59']]
    .map(([start,end])=>({...fixture,start,end}))
  const {lanes}=calendarTimeLayout(new Map([[date,{dayCourses:[]}]]),indexActivities(records),
    FALLBACK_SLOTS,{start:8,end:22},[])
  const {styles,bounds}=lanes.get(date)
  assert.equal(styles.length,4)
  assert.notEqual(styles[0].left,styles[1].left)
  assert.notEqual(styles[2].left,styles[3].left)
  assert.equal(bounds[3].startMinutes,1438)
  assert.equal(bounds[3].endMinutes,1439)
})

test('mixed text selections exclude personal notes, locations and ids even when the user has no timetable', () => {
  const entry = activityEntry({...fixture, id:'private-id'},t)
  const allDay = activityEntry({...fullDay,title:'外出',id:'private-all'},t)
  assert.equal(calendarItem(entry, '2027-01-01'), null)
  const selected = calendarOptions([entry, allDay, entry],date,'',FALLBACK_SLOTS)
  assert.equal(selected.length,2)
  const exported = calendarShare(selected,'',t)
  assert.equal(exported.document,undefined)
  assert.equal(exported.text, '2026-12-28 · 全天 · 个人活动 · 外出\n2026-12-28 · 09:00-10:30 · 个人活动 · 读书会')
  const course = {id:'id-1',name:'高数',weekday:1,start_slot:0,end_slot:1,week_numbers:[1]}
  const mixed = calendarShare(calendarOptions([{course},entry],date,date,FALLBACK_SLOTS),date,t)
  assert.equal(mixed.document,undefined)
  assert.match(mixed.text,/高数[\s\S]*读书会/)
  assert.doesNotMatch(mixed.text,/私密地点|私人|private-id|笔记/)
})

test('activity lanes clear the visible minimum height of short exams on narrow screens', () => {
  const dayCourses = [{event_kind:'exam', start_time:'08:49', end_time:'08:50'}]
  const states = new Map([[date,{dayCourses}]])
  const projected = narrow => calendarTimeLayout(states, indexActivities([fixture]), FALLBACK_SLOTS,
    {start:8,end:22},[],narrow).lanes.get(date).styles
  assert.notEqual(projected(true)[0].left,projected(true)[1].left)
  const gap = indexActivities([{...fixture,start:'09:30'}])
  assert.deepEqual(calendarTimeLayout(states,gap,FALLBACK_SLOTS,{start:8,end:22},[],false).lanes.get(date).styles,[])
  assert.equal(calendarTimeLayout(states,gap,FALLBACK_SLOTS,{start:8,end:22},[],true).lanes.get(date).styles.length,2)
})

test('storage lock re-reads the current set and rejects stale changes', async context => {
  createStorage(context)
  const keys = []
  window.navigator = {locks: {request: (key, commit) => {
    keys.push(key)
    return Promise.resolve().then(commit)
  }}}
  const { saved } = await changeActivity(null, fixture)
  const [edit,remove] = await Promise.allSettled([changeActivity(saved, fullDay), changeActivity(saved,null)])
  assert.equal(edit.status,'fulfilled')
  assert.equal(remove.status,'rejected')
  assert.equal(readActivities().records[0].start,'')
  await clearActivities()
  assert.deepEqual(keys,Array(4).fill(ACTIVITY_STORAGE_KEY))
})
