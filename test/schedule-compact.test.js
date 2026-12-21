import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import { deflateSync, inflateSync } from 'node:zlib'
import { decodeShare, MAX_SHARE_BYTES } from '../src/schedule-share.js'
import { decodeShareInput, qrPayload } from '../src/schedule-qr.js'

const fixture = name => readFileSync(new URL('../contracts/v1/fixtures/schedule-share-' + name + '.txt', import.meta.url),'utf8').trim()
const plain = courses => 'WTS1:' + JSON.stringify({v:1,start:'2026-09-07',courses})
const wire = raw => 'WTSZ2:' + deflateSync(raw).toString('base64url')
const rawBytes = payload => inflateSync(Buffer.from(payload.slice(6), 'base64url'))
const first = decodeShare(fixture('v1')).courses[0]

test('canonical compact vectors use the same courses as WTS1, retaining order and repetitions', async () => {
  for (const suffix of ['', '-multi']) {
    const compact = fixture('z2' + suffix)
    const original = fixture('v1' + suffix)
    assert.deepEqual(await decodeShareInput(' '+compact+'\n'), decodeShare(original))
    const qr = await qrPayload(original)
    if (!suffix) assert.equal(qr, original)
    else {
      assert.match(qr, /^WTSZ2:/)
      assert.deepEqual(rawBytes(qr), rawBytes(compact))
    }
  }
})

test('compact dictionaries accept one to nine bit indexes, all weeks and exact Unicode', async () => {
  const {packSchedule, unpackSchedule} = await import('../src/schedule-compact.js')
  for (const count of [1, 2, 3, 127, 128, 256, 257, 512]) {
    const courses = Array.from({length:count}, (_,i) => ({
      ...first, n: i === 0 ? 'é' : i === 1 ? 'e\u0301' : '课程 📚 '+i, r: 'B'+i, t: 'A',
      d: i%7+1, s: i%14, e:13, w:i===0 ? Array.from({length:53},(_,j)=>j+1) : [1,3,53],
    }))
    const doc = decodeShare(plain(courses))
    assert.deepEqual(unpackSchedule(packSchedule(doc)), doc)
  }
})

test('rejects malformed compact data and oversized expansion before accepting a preview', async () => {
  const compact = fixture('z2')
  const bytes = rawBytes(compact)
  const changed = (offset,value) => {
    const copy=Buffer.from(bytes)
    copy[offset < 0 ? bytes.length + offset : offset]=value
    return copy
  }
  for (const raw of [
    bytes.subarray(0,-1), Buffer.concat([bytes,Buffer.of(0)]), changed(0,100), changed(1,13), changed(2,8),
    changed(3,0), changed(4,2), changed(5,7), changed(7,216), changed(7,220), changed(20,255),
    changed(-1,0xde), changed(-1,0x21), changed(-2,7), changed(-2,8), changed(-3,1),
    changed(-4,0), changed(-5,0x81), changed(-6,2), changed(-7,0xff),
    Buffer.concat([bytes.subarray(0,3),Buffer.of(129,0),bytes.subarray(4)]),
    Buffer.concat([bytes.subarray(0,3),Buffer.of(128,128,1),bytes.subarray(4)]),
    Buffer.alloc(MAX_SHARE_BYTES + 1), Buffer.from(fixture('v1')), Buffer.from(fixture('z1')),
  ]) {
    await assert.rejects(decodeShareInput(wire(raw)),/invalid|size/,raw.toString('hex',0,32))
  }
  const compressed = Buffer.from(compact.slice(6),'base64url')
  for(const blob of [compressed.subarray(0,-1), Buffer.concat([compressed,compressed]), Buffer.concat([compressed, Buffer.of(0)])]) {
    await assert.rejects(decodeShareInput('WTSZ2:'+blob.toString('base64url')), /invalid/)
  }
  await assert.rejects(decodeShareInput(compact+'='))
  await assert.rejects(decodeShareInput('WTSZ2:'+'a'.repeat(2945)),/size/)
})

test('the reconstructed WTS1 byte budget applies even to a tiny repeated dictionary', async () => {
  const {packSchedule} = await import('../src/schedule-compact.js')
  const row = {...first,n:'数'.repeat(128)}
  const document = {v:1,start:'2026-09-07',courses:Array(512).fill(row)}
  assert.ok(Buffer.byteLength(plain(document.courses))>MAX_SHARE_BYTES)
  const packed = wire(packSchedule(document))
  assert.ok(packed.length<512)
  await assert.rejects(decodeShareInput(packed),/size/)
})

test('only dictionaries are deduplicated and string bytes are not normalized', async () => {
  const {packSchedule, unpackSchedule} = await import('../src/schedule-compact.js')
  const doc = {v:1, start:'2026-09-07', courses:[
    {...first, n:' 课程 ', t:' Teacher ', r:' A '},
    {...first, n:'课程', t:'Teacher', r:'A'},
    {...first, n:'é', t:' Dr ', r:'📚'},
    {...first, n:'e\u0301', t:' Dr ', r:'📚'},
  ]}
  assert.deepEqual(unpackSchedule(packSchedule(doc)), doc)
  assert.deepEqual(await decodeShareInput(wire(packSchedule(doc))), doc)
})

test('prior compression still wins on many short unique room names', async () => {
  const input=plain(Array.from({length:150},(_,i)=>({
    n:'Example', t:'Teacher', r:'Classroom-'+i, d:1, s:0, e:1, w:[1],
  })))
  const output=await qrPayload(input)
  assert.match(output,/^WTSZ1:/)
  assert.deepEqual(await decodeShareInput(output),decodeShare(input))
})

test('single-code sharing chooses the smaller available format with every row intact',async()=>{
  const rows=Array.from({length:55},(_,i)=>({
    n:['课程甲','高等数学','体育','Computer Science'][i%6%4], t:['甲教师','乙教师','Dr. Study','丁教师'][i%6%4],
    r:['教学楼 A101','实验楼 B202','操场','302','图书馆','外语楼'][i%6],
    d:Math.floor(i/11)+1, s:i%6*2, e:i%6*2+1, w:[[1,3,53],[3,4],[5],[6],[7],[8],[9],[10],[11],[1,2,3,4],[12,14,16]][i%11],
  }))
  const input=plain(rows)
  const output=await qrPayload(input)
  assert.match(output,/^WTSZ2:/)
  assert.ok(output.length<=512)
  assert.ok(output.length<6+deflateSync(input).toString('base64url').length)
  assert.deepEqual(await decodeShareInput(output), decodeShare(input))
})
