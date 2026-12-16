import {shanghaiClockMinutes} from './query-domain.js'
import {addDays, displayBuildingName, getCampusClassrooms, normalizeClassroomsCache, parseTimeMinutes} from './planner-domain.js'
import teachingWindows from '../contracts/v1/classroom-teaching-windows.json' with {type:'json'}
import breaks from '../contracts/v1/classroom-teaching-breaks.json' with {type:'json'}

export function campusDates(today, lastOffset) {
  return Array.from({length: lastOffset + 1}, (_, index) => addDays(today, index))
}

// Public classroom availability follows the campus calendar even when no
// personal timetable has been loaded. Only today is available outside it.
export function classroomDays(today, holidays = new Set()) {
  const term = teachingWindows.find(([start,end]) => start <= today && today <= end)
  const off = day => holidays.has(day) || breaks.some(([start,end]) => start <= day && day <= end)
  if (!term || off(today)) return [today]
  return campusDates(today,7).filter(day => day <= term[1] && !off(day))
}

export function todayClassroomsCache(data, today, campusId) {
  const cache = normalizeClassroomsCache(data)
  const campus = cache?.target_date === today ? getCampusClassrooms(cache, campusId) : null
  return campus && Array.isArray(campus.rooms) ? cache : null
}

export async function loadTodayClassrooms(command, {today, campusId, refresh, signal}) {
  if (!refresh) {
    const saved = await command('load_saved_classrooms').catch(() => null)
    const cached = todayClassroomsCache(saved, today, campusId)
    if (cached) return cached
  }
  signal?.throwIfAborted()
  const data = await command('fetch_classrooms', {campus_id: campusId, target_date: today})
  const cache = todayClassroomsCache(data, today, campusId)
  if (!cache) throw new Error('当天空教室获取失败')
  return cache
}

export function pastClassroomSlots(slots, now, skipPast, isForecast) {
  if (isForecast || !skipPast) return new Set()
  const minutes = shanghaiClockMinutes(now)
  return new Set(slots.filter(slot => parseTimeMinutes(slot.end) <= minutes).map(slot => slot.index))
}

// A label without evidence of a majority is unknown, even if the room exists.
export function forecastSlot(room, index) {
  if (!room.predicted_slots?.includes(index)) return '未知'
  const count = room.sample_count_by_slot?.[index]
  const free = room.free_count_by_slot?.[index]
  if (!Number.isInteger(count) || !Number.isInteger(free) || count <= 0 || free < 0 || free > count) return '未知'
  const available = room.available_slots?.includes(index)
  const occupied = room.unavailable_slots?.includes(index)
  if (free * 2 > count && available && !occupied) return '空闲'
  if (free * 2 < count && occupied && !available) return '占用'
  return '未知'
}

export function forecastRooms(report, {today, date, campus}) {
  if (report?.today !== today || report.date !== date || report.campus_name !== campus ||
      date <= today || date > addDays(today, 7) || !Array.isArray(report.sample_dates) ||
      !Array.isArray(report.rooms) || !Array.isArray(report.observed_slots) || report.observed_slots.length) {
    throw new Error('空教室预测暂不可用')
  }
  if (!classroomDays(today).includes(date) || report.is_holiday || !report.sample_dates.length) return []
  return report.rooms.map(room => ({
    ...room,
    id: JSON.stringify([date, campus, room.building, room.room]),
    name: displayBuildingName(`${room.building}-${room.room}`),
  }))
}

export function forecastMatch(room, selected) {
  if (!selected.length) return '未知'
  const states = selected.map(index => forecastSlot(room, index))
  if (states.includes('占用')) return '占用'
  return states.includes('未知') ? '未知' : '空闲'
}

export function serviceSearchKey(text) {
  return text.normalize('NFKC').replaceAll('浴室', '澡堂')
    .replace(/([一二三四五六七八九\d])(?:层|楼|F)/gi, (_, n) =>
      (/\d/.test(n) ? n : '〇一二三四五六七八九'.indexOf(n)) + '层').toLowerCase()
}

export function selectServices(report, {category, search, onlyOpen}) {
  const entries = report?.entries || []
  const categories = [...new Set(entries.map(row => row.category))]
  const scoped = entries.filter(row => !categories.includes(category) || category === row.category)
  const words = serviceSearchKey(search).trim().split(/\s+/).filter(Boolean)
  const matches = scoped.filter(entry => {
    const {category, room, place: location, aliases} = entry
    const key = serviceSearchKey([report.campus, category, location, room, entry.location, aliases].join(' '))
    return words.every(word => key.includes(word))
  })
  const canFilterOpen = matches.some(row => row.status.state !== 'pending')
  const groups = new Map()
  for (const entry of matches) {
    if (onlyOpen && canFilterOpen && entry.status.state !== 'open') continue
    if (!groups.has(entry.group)) groups.set(entry.group, [])
    groups.get(entry.group).push(entry)
  }
  return {categories, canFilterOpen, groups}
}

export function safeCampusLink(value) {
  try {
    const url = new URL(value)
    const hosts = ['where-to-study.cn', 'hq.bupt.edu.cn', 'www.bupt.edu.cn', 'guide.byrdocs.org', 'www.xiaohongshu.com', 'zgtjh.com.cn']
    if (url.protocol === 'https:' && !url.username && !url.password && !url.port && hosts.includes(url.hostname)) return url.href
  } catch { /* A missing or unrecognized source remains a plain label. */ }
  return null
}
