import {createScheduleLookup, courseTimeBounds, FALLBACK_SLOTS, isValidTermStartDate} from './planner-domain.js'

export const SHARE_PREFIX = 'WTS1:'
export const MAX_SHARE_BYTES = 128 * 1024
const MAX_RECORDS = 16
export const SHARED_STORAGE_KEY = 'wts-shared-timetables-v1'
const bytes = new TextEncoder()
function check(value, code='invalid') { if (!value) throw new Error(code) }
function exactKeys(object,keys) {
  return object && typeof object === 'object' && !Array.isArray(object) &&
    Object.keys(object).length===keys.length && keys.every(key=>Object.hasOwn(object,key))
}
function integer(value,min,max) { return Number.isInteger(value) && value>=min && value<=max }
function field(value,required=false) {
  check(typeof value==='string' && value.length<=128 && !/[\u0000-\u001f\u007f-\u009f\u2028\u2029\u202a-\u202e\u2066-\u2069\ud800-\udfff]/u.test(value))
  check(!required || value.trim().length>0)
  return value
}
function normalize(doc) {
  check(exactKeys(doc,['v','start','courses']) && doc.v===1 && typeof doc.start==='string' &&
    /^20\d\d-\d\d-\d\d$/.test(doc.start) && isValidTermStartDate(doc.start) &&
    new Date(doc.start+'T00:00:00Z').getUTCDay()===1)
  check(Array.isArray(doc.courses) && integer(doc.courses.length,1,512))
  const courses=doc.courses.map(row=>{
    check(exactKeys(row,['n','t','r','d','s','e','w']) && integer(row.d,1,7) &&
      integer(row.s,0,13) && integer(row.e,row.s,13) && Array.isArray(row.w) &&
      integer(row.w.length,1,53) && row.w.every(week=>integer(week,1,53)))
    return {n:field(row.n,true),t:field(row.t),r:field(row.r),d:row.d,s:row.s,e:row.e,
      w:[...new Set(row.w)].sort((a,b)=>a-b)}
  })
  return {v:1,start:doc.start,courses}
}

export function decodeShare(text) {
  check(typeof text==='string' && text.length<=MAX_SHARE_BYTES && bytes.encode(text).length<=MAX_SHARE_BYTES,'size')
  const input=text.trim()
  check(input.startsWith(SHARE_PREFIX) && !/[\r\n\u2028\u2029]/u.test(input))
  const json=input.slice(SHARE_PREFIX.length)
  let doc
  try {doc=JSON.parse(json)} catch {throw new Error('invalid')}
  const normalized=normalize(doc)
  // JSON.parse accepts repeated member names. In this fixed schema, a valid
  // document contains exactly three top-level keys and seven per row.
  let members=0, quoted=false
  for (let i=0; i<json.length; i++) {
    if (quoted && json[i]==='\\') i++
    else if (json[i]==='"') quoted=!quoted
    else if (!quoted && json[i]===':') members++
  }
  check(members===3+7*normalized.courses.length)
  return normalized
}

export function exportGroups(schedule) {
  const groups=new Map()
  for (const course of schedule?.courses || []) {
    if ((course.event_kind && course.event_kind!=='course') || course.event_date || course.sharedOwner || course.sharedId || !course.week_numbers?.length) continue
    const key=JSON.stringify([course.name,course.teacher || ''])
    if (!groups.has(key)) groups.set(key,{key,name:course.name,teacher:course.teacher,rows:[]})
    groups.get(key).rows.push(course)
  }
  return [...groups.values()]
}

export function encodeShare(schedule,selection) {
  const courses=exportGroups(schedule).filter(group=>!selection || selection.has(group.key))
    .flatMap(group=>group.rows.map(row=>({n:row.name,t:row.teacher||'',r:row.room||'',
      d:row.weekday,s:row.start_slot,e:row.end_slot,w:row.week_numbers})))
  const text=SHARE_PREFIX+JSON.stringify(normalize({v:1,start:schedule?.term_start_date,courses}))
  check(bytes.encode(text).length<=MAX_SHARE_BYTES,'size')
  return text
}

function signature(doc) {
  return JSON.stringify([doc.start,doc.courses.map(row=>JSON.stringify(row)).sort()])
}
export function appendShared(records,document,title,id) {
  const doc=normalize(document)
  const key=signature(doc)
  check(records.length<MAX_RECORDS,'limit')
  check(!records.some(r=>signature(r.document)===key),'duplicate')
  return [...records,{id,title:field(title,true).trim(),enabled:false,document:doc}]
}
export function readShared() {
  try {
    const text=window.localStorage.getItem(SHARED_STORAGE_KEY)
    if (!text) return {records:[]}
    check(text.length<=(MAX_SHARE_BYTES+512)*MAX_RECORDS)
    const saved=JSON.parse(text)
    check(Array.isArray(saved) && saved.length<=MAX_RECORDS)
    const ids=new Set()
    const records=saved.map(({id,title,enabled,document})=>{
      check(typeof id==='string' && /^[a-z0-9-]{1,64}$/i.test(id) && !ids.has(id) && typeof enabled==='boolean')
      ids.add(id)
      return {id,title:field(title,true).trim(),enabled,document:decodeShare(SHARE_PREFIX+JSON.stringify(document))}
    })
    return {records}
  } catch {return {records:[],error:true}}
}
export function writeShared(records) {
  if (records.length) window.localStorage.setItem(SHARED_STORAGE_KEY,JSON.stringify(records))
  else window.localStorage.removeItem(SHARED_STORAGE_KEY)
}

// Read the current library inside the write lock, never overwrite it with a
// tab's last render. Only the specific record seen by the user can be edited.
export async function updateShared(change) {
  const commit = () => {
    const current = readShared()
    check(!current.error, 'storage')
    const next = change(current.records)
    writeShared(next)
    return next
  }
  const locks = globalThis.navigator?.locks
  return locks ? locks.request(SHARED_STORAGE_KEY, commit) : commit()
}

export function editShared(records, expected, enabled) {
  const index = records.findIndex(r => r.id === expected.id)
  const current = records[index]
  check(current && current.title === expected.title && current.enabled === expected.enabled
    && signature(current.document) === signature(expected.document), 'changed')
  if (enabled === undefined) return records.filter((_,i) => i !== index)
  return records.map((record,i) => i === index ? {...record,enabled} : record)
}

export function sharedCourses(record) {
  return record.document.courses.map((row,i)=>({
    id:'friend-'+record.id+'-'+i, sharedOwner:record.title, sharedId:record.id,
    name:record.title+' · '+row.n, teacher:row.t,room:row.r,
    week_numbers:row.w, weekday:row.d,start_slot:row.s,end_slot:row.e,
    section_text:[row.s+1,row.e+1].join('–'),
    time_range:FALLBACK_SLOTS[row.s].start+'-'+FALLBACK_SLOTS[row.e].end,
  }))
}

// Only calendar views use this lookup. The planner, reminders, edits and
// outgoing shares still consume the untouched personal schedule.
export function overlayLookup(personal,records) {
  const layers=records.filter(record=>record.enabled)
    .map(record=>createScheduleLookup(sharedCourses(record),record.document.start))
  if (!layers.length) return personal
  function stateFor(date) {
    const state=personal.stateFor(date)
    const others=layers.flatMap(layer=>layer.coursesFor(date))
    if (!others.length) return state
    return {...state,dayCourses:[...state.dayCourses,...others].sort((a,b) =>
      (courseTimeBounds(a,FALLBACK_SLOTS).startMinutes ?? -1)
      - (courseTimeBounds(b,FALLBACK_SLOTS).startMinutes ?? -1))}
  }
  return {stateFor,courseCountFor:date=>layers.reduce((n,layer)=>n+layer.courseCountFor(date),personal.courseCountFor(date))}
}

// Personal events and shared courses can overlap existing lessons. Calculate
// lanes for those groups without mutating the underlying timetable.
export function courseLaneStyles(rows, slots, activities = [], minimumCourseMinutes = 0) {
  if (!activities.length && !rows.some(row=>row.sharedOwner)) return []
  const styles=[]
  const blocks = rows.map((row, i) => {
    const bounds = courseTimeBounds(row, slots)
    const minimum = activities.length && bounds.timed ? minimumCourseMinutes : 0
    return { ...bounds, i, endMinutes: minimum
      ? Math.max(bounds.endMinutes, bounds.startMinutes + minimum) : bounds.endMinutes }
  })
    .concat(activities.map((bounds, index) => ({...bounds, i: rows.length + index})))
    .filter(block=>block.timed).sort((a,b)=>a.startMinutes-b.startMinutes)
  let group=[],ends=[],until=-1
  function flush() {
    if (ends.length>1 && group.some(item=>item.i >= rows.length || rows[item.i].sharedOwner)) {
      for (const {i,lane} of group) {
        styles[i]={left:'calc('+lane*100/ends.length+'% + 1px)',right:'auto',width:'calc('+100/ends.length+'% - 2px)'}
      }
    }
    group=[];ends=[]
  }
  for (const block of blocks) {
    if (block.startMinutes>=until) flush()
    let lane=ends.findIndex(end=>end<=block.startMinutes)
    if (lane<0) lane=ends.length
    ends[lane]=block.endMinutes
    group.push({i:block.i,lane})
    until=Math.max(until,block.endMinutes)
  }
  flush()
  return styles
}
