import assert from 'node:assert/strict'
import test from 'node:test'
import {readFileSync} from 'node:fs'
import jsQR from 'jsqr'
import {deflateSync} from 'node:zlib'
import {randomBytes} from 'node:crypto'
import {appendShared, courseLaneStyles, decodeShare, encodeShare, exportGroups, MAX_SHARE_BYTES, overlayLookup, readShared, sharedCourses, writeShared} from '../src/schedule-share.js'
import {createScheduleLookup, FALLBACK_SLOTS} from '../src/planner-domain.js'
import {decodeShareInput, qrDisplayWidth, qrForText, qrPayload} from '../src/schedule-qr.js'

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

async function scan(message) {
  const qr=await qrForText(message)
  const size=(qr.getModuleCount()+8)*5
  const rgba=new Uint8ClampedArray(size*size*4).fill(255)
  for(let y=20;y<size-20;y++) for(let x=20;x<size-20;x++) {
    if(qr.isDark(Math.floor(y/5)-4,Math.floor(x/5)-4)){
      const index=(y*size+x)*4
      rgba.fill(0,index,index+3)
    }
  }
  return jsQR(rgba,size,size)?.data
}

const packed = readFileSync(new URL('../contracts/v1/fixtures/schedule-share-z1.txt',import.meta.url),'utf8').trim()
const wrapped = bytes => 'WTSZ1:' + Buffer.from(bytes).toString('base64url')
const compress = raw => wrapped(deflateSync(raw, {level:9}))

test('small shares remain plain UTF-8 QR codes and old text can still be imported', async () => {
  const message = text.replace('数学','数学 📚')
  assert.equal(await scan(message),message)
  assert.deepEqual(await decodeShareInput(message),decodeShare(message))
  assert.deepEqual(await decodeShareInput(packed+'\n'),doc)
})

test('an entire semester of 55 appointments fits in a single lossless offline QR', async () => {
  const shared = { ...doc, courses: Array.from({length:55}, (_,i) => ({
    n: ['课程 A','课程 B','课程 C','课程 D'][i%4], t:'教师 '+(i%6), r:'实验楼 '+(i%7),
    d:i%7+1, s:i%12, e:i%12+1, w:i===54?[1,3,53]:[i%18+1],
  })) }
  const message = 'WTS1:'+JSON.stringify(shared)
  assert.ok(Buffer.byteLength(message)>2950)
  const result = await scan(message)
  assert.match(result,/^WTSZ2:[A-Za-z0-9_-]+$/)
  assert.ok(result.length<1500)
  assert.ok(result.length < compress(message).length)
  assert.deepEqual(await decodeShareInput(compress(message)), shared)
  assert.deepEqual(await decodeShareInput(result),shared)
})

test('compressed input is bounded, verified and goes through the original schema exactly once', async () => {
  const bytes=deflateSync(text)
  const corrupt=Buffer.from(bytes)
  corrupt[corrupt.length-1]^=1
  const invalidUtf8=Buffer.concat([Buffer.from('WTS1:'), Buffer.from([0xff])])
  for (const raw of ['WTSZ1:', packed+'=', packed.slice(0,-1)+'!', 'WTSZ1:'+'A'.repeat(2945),
    wrapped(bytes.subarray(0,-1)), wrapped(corrupt), wrapped(Buffer.concat([bytes,bytes])),
    wrapped(Buffer.concat([bytes,Buffer.of(0)])), compress(invalidUtf8), compress(packed),
    compress(text+'\n'), compress(' '+text), compress(text.replace('"v":1','"v":1,"v":1')),
    compress(text.replace('"d":1','"d":9')),compress(text.replace('"r":','"password":"not-allowed","r":')),
    compress(text+' '.repeat(MAX_SHARE_BYTES))]) {
    await assert.rejects(decodeShareInput(raw))
  }
})

test('a QR never drops appointments to fit and large text stays usable',async()=>{
  const document={ ...doc, courses:Array.from({length:55},()=>({
    ...doc.courses[0], n:randomBytes(80).toString('hex').slice(0,120),
  })) }
  const message='WTS1:'+JSON.stringify(document)
  await assert.rejects(qrForText(message),/size/)
  assert.deepEqual(await decodeShareInput(message),document)
})

test('preview width fits the available space and aligns every module to the pixel grid', () => {
  for (const ratio of [1, 1.25, 2, 3]) for (const width of [216, 256, 320, 420]) {
    const size = qrDisplayWidth(117, width, ratio)
    assert.ok(size <= width && size > 0)
    assert.equal(Number.isInteger(size * ratio / 117), true)
  }
})

test('QR selection respects the 512 UTF-8 byte boundary and full-size expansion limit',async()=>{
  const inner = size => text.slice(0,-1)+' '.repeat(size - Buffer.byteLength(text))+'}'
  assert.equal(await qrPayload(inner(512)), inner(512))
  assert.match(await qrPayload(inner(513)), /^WTSZ2:/)
  assert.deepEqual(await decodeShareInput(compress(inner(MAX_SHARE_BYTES))), doc)
  await assert.rejects(decodeShareInput(compress(inner(MAX_SHARE_BYTES+1))),/size/)
  await assert.rejects(decodeShareInput(compress('\uFEFF'+text)))
  const noncanonical = packed.slice(0,-1) + 'x'
  assert.deepEqual(Buffer.from(noncanonical.slice(6),'base64url'), Buffer.from(packed.slice(6),'base64url'))
  await assert.rejects(decodeShareInput(noncanonical))
})

test('simultaneous library changes use fresh records, reject stale edits and preserve unreadable data',async()=>{
  let storage=null
  const calls=[]
  const {updateShared,editShared,SHARED_STORAGE_KEY}=await import('../src/schedule-share.js')
  const descriptor=Object.getOwnPropertyDescriptor(globalThis,'navigator')
  globalThis.window={localStorage:{getItem:()=>storage,setItem:(_,v)=>{storage=v},removeItem:()=>{storage=null}}}
  let queue=Promise.resolve()
  const locks={request:(key,change)=>{
    calls.push(key)
    const job=queue.then(change)
    queue=job.catch(()=>{})
    return job
  }}
  Object.defineProperty(globalThis,'navigator',{configurable:true,value:{locks}})
  try {
    const second={...doc,start:'2026-09-14'}
    const [a,b]=await Promise.all([
      updateShared(rows=>appendShared(rows,doc,'A','a')),
      updateShared(rows=>appendShared(rows,second,'B','b')),
    ])
    assert.deepEqual(calls,[SHARED_STORAGE_KEY,SHARED_STORAGE_KEY])
    assert.equal(a.length,1)
    assert.equal(b.length,2)
    const enabled=await updateShared(rows=>editShared(rows,a[0],true))
    assert.equal(enabled[1].title,'B')
    await assert.rejects(updateShared(rows=>editShared(rows,a[0])),/changed/)
    await assert.rejects(updateShared(rows=>editShared(rows,{...enabled[0],document:second})),/changed/)
    assert.deepEqual(readShared().records,enabled)
    await updateShared(rows=>editShared(rows,enabled[0]))
    assert.deepEqual(readShared().records,[b[1]])
    storage='invalid data'
    await assert.rejects(updateShared(()=>[]),/storage/)
    assert.equal(storage,'invalid data')
  } finally {
    delete globalThis.window
    if(descriptor)Object.defineProperty(globalThis,'navigator',descriptor)
    else delete globalThis.navigator
  }
})

test('overlay orders by actual exam time and shared classes stay out of exports',()=>{
  const date=doc.start
  const exams=[{...first,event_kind:'exam',event_date:date,start_time:'14:15',end_time:'15:00',name:'Late'}]
  const record=appendShared([], doc, 'Friend', 'a')[0]
  const lookup=overlayLookup(createScheduleLookup(exams,date),[{...record,enabled:true}])
  assert.deepEqual(lookup.stateFor(date).dayCourses.map(item=>item.name),['Friend · 数学','Late'])
  assert.equal(exportGroups({courses:[{...first,sharedId:'a'}]}).length,0)
})
