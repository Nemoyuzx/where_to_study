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

const { coursePeriodEnds, periodMarkerLayout, FALLBACK_SLOTS: slots } = planner
const lesson = { start_slot: 0, end_slot: 3, time_range: 'stale' }

test('period end times include the last bell and follow real slots, including long breaks', () => {
  const ends = coursePeriodEnds(lesson, slots)
  assert.deepEqual(ends.map(row => row.end), ['08:45','09:35','10:35','11:25'])
  assert.deepEqual(ends.map(row => row.minute), [525,575,635,685])
  assert.deepEqual(ends.map(row => row.label), ['1','2','3','4'])
  assert.deepEqual(coursePeriodEnds({ start_slot:4,end_slot:5 }, slots).map(row => row.end), ['12:15','13:45'])
  assert.deepEqual(coursePeriodEnds({ start_slot:11,end_slot:13 }, slots).map(row => row.end), ['19:15','20:05','20:55'])
  const alternate = [{index:0,label:'A',start:'08:10',end:'08:47'},{index:1,label:'B',start:'09:05',end:'09:39'}]
  assert.deepEqual(coursePeriodEnds({ ...lesson,end_slot:1 }, alternate).map(row => [row.label,row.minute]), [['A',527],['B',579]])
})

test('exclude a single slot, exams, unrelated entries and malformed or overlapping slots', () => {
  for (const value of [null,{}, {...lesson,event_kind:'exam',start_time:'09:10',end_time:'10:20'},
    {...lesson,event_kind:'personal-activity'}, {...lesson,event_kind:'quiz'}, {...lesson,start_slot:-1},
    {...lesson,start_slot:2.5}, {...lesson,end_slot:'2'}, {...lesson,end_slot:14}, {...lesson,end_slot:0},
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
  assert.deepEqual(coursePeriodEnds(row, slots).map(period=>period.end), ['10:35','11:25','12:15'])
  assert.deepEqual(record,copy)
})

test('layout uses actual minutes and reserves space for the overall clock, deadline and room', () => {
  const ends = coursePeriodEnds(lesson, slots)
  const { marks, placeTop, placeHeight } = periodMarkerLayout(ends,480,685,110,205,60,[{top:86,bottom:104}])
  assert.equal(marks.length,3)
  assert.equal(marks[0].mode,'shift')
  assert.ok(45+marks[0].offset-7 >= 62)
  assert.equal(marks[1].mode,'shift')
  assert.ok(95+marks[1].offset-7 >= 106)
  assert.deepEqual(marks[2],{mode:'full',offset:0})
  for (const [i,mark] of marks.entries()) {
    const y = ends[i].minute - 480 + mark.offset
    assert.ok(y+7 <= placeTop || y-7 >= placeTop+placeHeight)
  }
  assert.ok(placeHeight >= 30)
  const narrow = periodMarkerLayout(ends,480,685,25,205,75)
  assert.ok(narrow.marks.every(m => m.mode === 'tick'))
  assert.equal(periodMarkerLayout(ends,480,685,100,205,100).marks[0].mode,'tick')
})

test('details show localized period numbers and the final bell only for multi-period lessons', () => {
  const source = readFileSync(new URL('../src/CoursePeriods.jsx', import.meta.url),'utf8')
  const dependencies = {'react/jsx-runtime':runtime, react:React, './planner-domain.js':planner, './ui-text.js':text}
  const mod = {exports:{}}
  new Function('require','module','exports', transformSync(source,{loader:'jsx',jsx:'automatic',format:'cjs'}).code)(
    key => dependencies[key], mod, mod.exports)
  const render = (course,language) => renderToStaticMarkup(React.createElement(mod.exports.CoursePeriodDetails,{ course, slots, language }))
  assert.match(render(lesson,'zh-Hans'), /每节下课时间.*第 1 节.*08:45.*第 2 节.*09:35.*第 3 节.*10:35.*第 4 节.*11:25/)
  assert.match(render(lesson,'en'), /Period end times.*Period 1.*08:45.*Period 4.*11:25/)
  assert.equal(render({...lesson,event_kind:'exam'},'en'),'')
  assert.equal(render({...lesson,end_slot:0},'zh-Hans'),'')
})
