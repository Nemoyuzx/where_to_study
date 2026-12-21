// Binary payload for WTSZ2 only. The text codec remains the authority on dates,
// fields, slot bounds, normalized weeks and the maximum expanded schedule size.
import {decodeShare, MAX_SHARE_BYTES, SHARE_PREFIX} from './schedule-share.js'

const utf8 = new TextEncoder()
const width = count => 32 - Math.clz32(count - 1)
const check = valid => { if (!valid) throw new Error('invalid') }

function dictionary(entries) {
  const values = []
  const indexes = new Map()
  const ids = entries.map(value => {
    const key = JSON.stringify(value)
    if (!indexes.has(key)) {
      indexes.set(key, values.length)
      values.push(value)
    }
    return indexes.get(key)
  })
  return {values, ids}
}

// The bit stream restarts at a byte boundary for each column. At most nine
// new bits are held alongside the remaining seven bits of the previous ID.
function writeColumn(output, ids, bits) {
  let value = 0, used = 0
  for (const id of ids) {
    value |= id << used
    used += bits
    while (used >= 8) {
      output.push(value & 255)
      value >>>= 8
      used -= 8
    }
  }
  if (used) output.push(value)
}

// Input is a validated WTS1 document, not an arbitrary user object.
export function packSchedule({start, courses}) {
  const [year, month, day] = start.split('-').map(Number)
  const output = [year - 2000, month, day]
  function integer(value) {
    if (value >= 128) output.push((value & 127) | 128)
    output.push(value < 128 ? value : value >>> 7)
  }
  function string(value) {
    const bytes = utf8.encode(value)
    if (value.length * 2 < bytes.length) {
      integer(value.length * 4 + 1)
      for (let i = 0; i < value.length; i++) {
        const unit = value.charCodeAt(i)
        output.push(unit & 255, unit >>> 8)
      }
    } else {
      integer(bytes.length * 2)
      output.push(...bytes)
    }
  }
  integer(courses.length)
  const subjects = dictionary(courses.map(({n,t}) => [n,t]))
  const rooms = dictionary(courses.map(c => c.r))
  const weeks = dictionary(courses.map(c => c.w))
  integer(subjects.values.length)
  for (const [name, teacher] of subjects.values) {
    string(name)
    string(teacher)
  }
  integer(rooms.values.length)
  for (const room of rooms.values) string(room)
  integer(weeks.values.length)
  for (const list of weeks.values) {
    const first = list[0], last = list.at(-1)
    if (list.length === 1) output.push(first)
    else if (last - first + 1 === list.length) output.push(64 + first, last)
    else output.push(128 + list.length, ...list)
  }
  for (const table of [subjects, rooms, weeks]) writeColumn(output, table.ids, width(table.values.length))
  writeColumn(output, courses.map(c => c.d - 1), 3)
  for (const row of courses) output.push(row.s << 4 | row.e)
  if (output.length > MAX_SHARE_BYTES) throw new Error('size')
  return Uint8Array.from(output)
}

export function unpackSchedule(raw) {
  if (raw.length > MAX_SHARE_BYTES) throw new Error('size')
  let offset = 0
  function byte() {
    check(offset < raw.length)
    return raw[offset++]
  }
  function integer() {
    const lo = byte()
    if (lo < 128) return lo
    const hi = byte()
    check(hi > 0 && hi < 128)
    return (lo & 127) | hi << 7
  }
  const year = byte(), month = byte(), day = byte(), count = integer()
  check(year < 100 && count > 0 && count <= 512)
  const start = [2000 + year, month, day].map(n => String(n).padStart(2,'0')).join('-')
  const decoders = ['utf-8','utf-16le'].map(name => new TextDecoder(name,{fatal:true,ignoreBOM:true}))
  function string() {
    const tag = integer(), length = tag >>> 1, encoding = tag & 1
    check(length <= (encoding ? 256 : 384) && offset + length <= raw.length)
    const value = decoders[encoding].decode(raw.subarray(offset, offset + length))
    offset += length
    check(value.length <= 128)
    return value
  }
  function table(read) {
    const length = integer()
    check(length >= 1 && length <= count)
    return Array.from({length}, read)
  }
  const subjects = table(() => [string(),string()])
  const rooms = table(string)
  const weeks = table(() => {
    const tag = byte()
    if (tag <= 53) return [tag]
    if (tag >= 65 && tag <= 116) {
      const first = tag - 64, last = byte()
      check(first < last && last <= 53)
      return Array.from({length:last - first + 1}, (_,i) => first + i)
    }
    check(tag >= 130 && tag <= 181)
    return Array.from({length:tag - 128}, byte)
  })
  function column(size) {
    const bits = width(size)
    let value = 0, available = 0
    const result = Array.from({length:count}, () => {
      while (available < bits) {
        value |= byte() << available
        available += 8
      }
      const index = value & ((1 << bits) - 1)
      check(index < size)
      value >>>= bits
      available -= bits
      return index
    })
    check(value === 0)
    return result
  }
  const a = column(subjects.length), b = column(rooms.length), c = column(weeks.length), days = column(7)
  check(offset + count === raw.length)
  const courses = days.map((weekday,i) => {
    const [n,t] = subjects[a[i]], slot = byte()
    return {n,t,r:rooms[b[i]],w:weeks[c[i]],d:weekday+1,s:slot >>> 4,e:slot & 15}
  })
  const doc = decodeShare(SHARE_PREFIX + JSON.stringify({v:1,start,courses}))
  // Reject noncanonical dictionaries, string encodings and week lists, including
  // unreferenced fields. Re-encode only the bounded binary, never the zlib stream.
  const canonical = packSchedule(doc)
  check(canonical.length === raw.length && canonical.every((v,i) => v === raw[i]))
  return doc
}
