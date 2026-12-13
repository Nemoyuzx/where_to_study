import assert from 'node:assert/strict'
import test from 'node:test'
import {readFileSync} from 'node:fs'
import jsQR from 'jsqr'
import {appendShared, courseLaneStyles, decodeShare, encodeShare, exportGroups, MAX_SHARE_BYTES, overlayLookup, readShared, sharedCourses, writeShared} from '../src/schedule-share.js'
import {createScheduleLookup, FALLBACK_SLOTS} from '../src/planner-domain.js'
import {qrForText} from '../src/schedule-qr.js'

const text=readFileSync(new URL('../contracts/v1/fixtures/schedule-share-v1.txt',import.meta.url),'utf8').trim()
const doc=decodeShare(text)
const first={id:'private',name:'数学',teacher:'张老师',room:'教1',weekday:1,start_slot:0,end_slot:1,week_numbers:[1,3],
  source_course_id:'do not share',exam_week_numbers:[7],assignment:'personal'}
const schedule={term_start_date:doc.start,account:'not for export',courses:[first,{...first,event_kind:'exam'},
  {...first,event_kind:'shared-course',event_date:'2026-09-07'}, {...first,sharedOwner:'hidden'}, {...first,name:'历史'}]}

test('the mobile fixture round trips, only chosen ordinary rows enter a share',()=>{
  const choices=exportGroups(schedule)
  assert.equal(choices.length,2)
  assert.equal(encodeShare(schedule,new Set([choices[0].key])),text)
  assert.equal(decodeShare(encodeShare(schedule)).courses.length,2)
  assert.throws(()=>encodeShare(schedule,new Set()))
  const multi=decodeShare(encodeShare({...schedule,courses:[first,{...first,weekday:7,start_slot:13,end_slot:13,week_numbers:[53]}]}))
  assert.equal(multi.courses[1].w[0],53)
  assert.equal(multi.courses[1].e,13)
  assert.deepEqual(decodeShare(text+'\n'),doc)
})

test('a quoted title can contain escaped quotes, backslashes and colons',()=>{
  const name='实验 "对象": \\A'
  const value=text.replace('"数学"',JSON.stringify(name))
  assert.equal(decodeShare(value).courses[0].n,name)
  assert.throws(()=>decodeShare(value.replace('"n":','"\\u006e":"first","n":')))
})

test('reject unexpected data, malformed dates and periods, repeated keys, control characters and huge imports',()=>{
  for (const raw of ['','{}',text.replace('WTS1:','WTS2:'),text.replace('"v":1','"v":2'),
    text.replace('"n":','"\\u006e":"alias","n":'),text.replace('"v":','"v":1,"v":'),
    text.replace('"v":1','"v":1,"account":"hidden"'),text.replace('2026-09-07','2026-09-08'),
    text.replace('2026-09-07','2026-02-31'),text.replace('数学','a\\nX'),text.replace('数学','x\\u2028'),
    text.replace('数学',' '.repeat(10)),text.replace('数学','课'.repeat(129)),
    text.replace('[1,3]','['+Array(54).fill('1').join(',')+']'),text.replace('[1,3]','[0,54]'),
    text.replace('"d":1','"d":1.3'),text.replace('"e":1','"e":14'),text.replace('"s":0','"s":2'),
    'WTS1:'+JSON.stringify({...doc,courses:Array(513).fill(doc.courses[0])}),
    'WTS1:'+JSON.stringify({...doc,courses:[]}),text+' '.repeat(MAX_SHARE_BYTES)]) {
    assert.throws(()=>decodeShare(raw))
  }
})

test('friend schedules project from their own Monday, default hidden, never affect owner busy periods',()=>{
  const personal=createScheduleLookup([{...first,name:'自己',start_slot:0,end_slot:0,week_numbers:[2]}],'2026-08-31')
  const records=appendShared([],doc,'小林','local-id')
  assert.equal(overlayLookup(personal,records),personal)
  assert.throws(()=>appendShared(records,decodeShare(text.replace('[1,3]','[3,1,3]')),'M','another'),/duplicate/)
  const visible=overlayLookup(personal,[{...records[0],enabled:true}])
  const on=visible.stateFor('2026-09-07')
  assert.deepEqual(on.dayCourses.map(item=>item.name),['自己','小林 · 数学'])
  assert.deepEqual(on.busySlots,[0])
  assert.equal(visible.courseCountFor('2026-09-21'),1)
  assert.equal(visible.courseCountFor('2026-09-14'),0)
  assert.equal(personal.courseCountFor('2026-09-07'),1)
  assert.equal(exportGroups({courses:sharedCourses(records[0])}).length,0)
  const styles=courseLaneStyles(on.dayCourses,FALLBACK_SLOTS)
  assert.notEqual(styles[0].left,styles[1].left)
  assert.equal(styles[0].width,styles[1].width)
  assert.deepEqual(courseLaneStyles([first],FALLBACK_SLOTS),[])
})

test('saved records survive reload and local clearing with corrupt records isolated',()=>{
  let value=null
  globalThis.window={localStorage:{getItem:()=>value,setItem:(_,v)=>{value=v},removeItem:()=>{value=null}}}
  try {
    const rows=appendShared([],doc,'Example','x')
    writeShared(rows)
    assert.deepEqual(readShared().records,rows)
    writeShared([])
    assert.deepEqual(readShared(),{records:[]})
    value='[{}]'
    assert.deepEqual(readShared(),{records:[],error:true})
  } finally {delete globalThis.window}
})

test('a UTF-8 QR code can be decoded offline without sending an image or account to any server',async()=>{
  const message=text.replace('数学','数学 📚')
  const qr=await qrForText(message)
  const size=(qr.getModuleCount()+8)*5
  const rgba=new Uint8ClampedArray(size*size*4).fill(255)
  for(let y=20;y<size-20;y++) for(let x=20;x<size-20;x++) {
    if(qr.isDark(Math.floor(y/5)-4,Math.floor(x/5)-4)){
      const index=(y*size+x)*4
      rgba.fill(0,index,index+3)
    }
  }
  assert.equal(jsQR(rgba,size,size).data,message)
  await assert.rejects(qrForText('WTS1:'+JSON.stringify({...doc,courses:Array(50).fill(doc.courses[0])})),/size/)
})
