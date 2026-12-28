import assert from 'node:assert/strict'
import test from 'node:test'
import { readFileSync } from 'node:fs'
import { transformSync } from 'esbuild'
import * as React from 'react'
import * as runtime from 'react/jsx-runtime'
import { renderToStaticMarkup } from 'react-dom/server'
import * as planner from '../src/planner-domain.js'
import * as text from '../src/ui-text.js'
import { sharedCourses } from '../src/schedule-share.js'

const { coursePeriodEnds, timelineAxisLayout, timelineBreakMinutes, FALLBACK_SLOTS: slots } = planner
const lesson = { start_slot: 0, end_slot: 3, time_range: 'stale' }

test('period end times include the last bell and follow real slots, including long breaks', () => {
  const ends = coursePeriodEnds(lesson, slots)
  assert.deepEqual(ends.map(row => row.end), ['08:45','09:35','10:35','11:25'])
  assert.deepEqual(ends.map(row => row.minute), [525,575,635,685])
  assert.deepEqual(ends.map(row => row.label), ['1','2','3','4'])
  assert.deepEqual(ends.map(row => row.breakMinutes), [5,15,5,null])
  assert.deepEqual(coursePeriodEnds({ start_slot:4,end_slot:5 }, slots).map(row => [row.end,row.breakMinutes]), [['12:15',45],['13:45',null]])
  assert.deepEqual(coursePeriodEnds({ start_slot:11,end_slot:13 }, slots).map(row => row.end), ['19:15','20:05','20:55'])
  const alternate = [{index:0,label:'A',start:'08:10',end:'08:47'},{index:1,label:'B',start:'09:05',end:'09:39'}]
  assert.deepEqual(coursePeriodEnds({ ...lesson,end_slot:1 }, alternate).map(row => [row.label,row.minute,row.breakMinutes]), [['A',527,18],['B',579,null]])
  alternate[1].start = '08:47'
  assert.deepEqual(coursePeriodEnds({ ...lesson,end_slot:1 }, alternate).map(row => row.breakMinutes), [null,null])
})

test('include a single valid period and exclude exams, unrelated entries and malformed or overlapping slots', () => {
  assert.deepEqual(coursePeriodEnds({ ...lesson,end_slot:0 }, slots), [
    {index:0,label:'1',end:'08:45',minute:525,breakMinutes:null},
  ])
  for (const value of [null,{}, {...lesson,event_kind:'exam',start_time:'09:10',end_time:'10:20'},
    {...lesson,event_kind:'personal-activity'}, {...lesson,event_kind:'quiz'}, {...lesson,start_slot:-1},
    {...lesson,start_slot:2.5}, {...lesson,end_slot:'2'}, {...lesson,end_slot:14},
    {...lesson,start_slot:4}]) assert.deepEqual(coursePeriodEnds(value, slots),[])
  for (const broken of [null, {...slots[1],index:5}, {...slots[1],end:'09:61'}, {...slots[1],start:'08:44'},
    {...slots[1],end:'08:50'}, {...slots[1],end:['09:35']}]) {
    const corrupted = slots.slice()
    corrupted[1] = broken
    assert.deepEqual(coursePeriodEnds(lesson,corrupted),[])
  }
})

test('shared lessons use the same timetable without changing the shared document', () => {
  const record = { id:'demo', title:'Friend', document:{courses:[{n:'Seminar',s:2,e:4,t:'',r:'',d:1,w:[1]}]} }
  const copy = structuredClone(record)
  const [row] = sharedCourses(record)
  assert.deepEqual(coursePeriodEnds(row, slots).map(period=>[period.end,period.breakMinutes]), [['10:35',5],['11:25',5],['12:15',null]])
  assert.deepEqual(record,copy)
})

test('the shared hour axis deduplicates visible course breaks and separates labels from the live clock', () => {
  const breakMinutes = timelineBreakMinutes([[575,525], [525,540], [420, 720]], 480, 720)
  assert.deepEqual(breakMinutes, [525,540,575])
  const axis = { start:480, end:720, height:240, labelHeight:14, clockHeight:20, breakMinutes }
  const withoutClock = timelineAxisLayout(axis)
  assert.deepEqual(withoutClock.breaks.map(({ tick, center }) => [tick,center]), [[45,45],[60,61],[95,95]])
  assert.equal(withoutClock.hours[1].center, null)
  assert.equal(withoutClock.hours.at(-1).center, 233)

  const nearClock = timelineAxisLayout({ ...axis, currentMinute:533 })
  assert.equal(nearClock.clockCenter, 53)
  assert.deepEqual(nearClock.breaks.map(({ tick, center }) => [tick,center]), [[45,34],[60,72],[95,95]])
  assert.equal(nearClock.hours[1].center, null)

  const exactClock = timelineAxisLayout({ ...axis, currentMinute:540 })
  assert.equal(exactClock.clockCenter, 60)
  assert.deepEqual(exactClock.breaks[1], { minute:540,tick:60,center:null })
  assert.equal(exactClock.hours[1].center, null)
})

test('details show localized period ends and real breaks for personal and shared courses', () => {
  const source = readFileSync(new URL('../src/CoursePeriods.jsx', import.meta.url),'utf8')
  const dependencies = {'react/jsx-runtime':runtime, react:React, './planner-domain.js':planner, './ui-text.js':text}
  const mod = {exports:{}}
  new Function('require','module','exports', transformSync(source,{loader:'jsx',jsx:'automatic',format:'cjs'}).code)(
    key => dependencies[key], mod, mod.exports)
  const render = (course,language) => renderToStaticMarkup(React.createElement(mod.exports.CoursePeriodDetails,{ course, slots, language }))
  assert.match(render(lesson,'zh-Hans'), /每节下课时间.*第 1 节.*08:45.*课间 5 分钟.*第 2 节.*09:35.*课间 15 分钟.*第 3 节.*10:35.*课间 5 分钟.*第 4 节.*11:25/)
  assert.match(render(lesson,'en'), /Period end times.*Period 1.*08:45.*Break 5 min.*Period 4.*11:25<\/time><\/dd>/)
  assert.match(render({...lesson, event_kind:'shared-course', start_slot:4, end_slot:5},'en'), /12:15.*Break 45 min.*13:45<\/time><\/dd>/)
  assert.equal(render({...lesson,event_kind:'exam'},'en'),'')
  assert.equal(render({...lesson,start_slot:4,end_slot:2},'en'),'')
  const single = render({...lesson,end_slot:0},'zh-Hans')
  assert.match(single, /第 1 节.*08:45/)
  assert.doesNotMatch(single, /课间/)
})
