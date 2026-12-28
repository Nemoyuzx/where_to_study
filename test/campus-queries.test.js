import assert from 'node:assert/strict'
import test from 'node:test'
import {readFileSync} from 'node:fs'
import {createRequire} from 'node:module'
import {buildSync} from 'esbuild'
import {createElement} from 'react'
import {renderToStaticMarkup} from 'react-dom/server'
import {campusDates,matchesCampusWeather,classroomDays,pastClassroomSlots,forecastMatch,forecastRooms,forecastSlot,loadTodayClassrooms,safeCampusLink,selectServices} from '../src/campus-domain.js'

const today = '2026-12-14', date = '2026-12-21', campus = '沙河'
const selection = {today, date, campus}
const report = {
  today,date,campus_name:campus,observed_slots:[],sample_dates:['2026-12-14','2026-12-07'],
  rooms:[{room:'101', building:'未来学习大楼', size:55, predicted_slots:[0,1,2,3],
    available_slots:[0],unavailable_slots:[1],
    sample_count_by_slot:[2,2,2,0], free_count_by_slot:[2,0,1,0]}],
}

test('weather is tied to the current campus and both Beijing dates across midnight', () => {
  const weather = {campus_id:'01', days:[{date:'2026-12-31'}, {date:'2027-01-01'}]}
  assert.equal(matchesCampusWeather(weather, '01', '2026-12-31'), true)
  assert.equal(matchesCampusWeather(weather, '04', '2026-12-31'), false)
  assert.equal(matchesCampusWeather(weather, '01', '2027-01-01'), false)
  assert.equal(matchesCampusWeather({...weather, days:[weather.days[0]]}, '01', '2026-12-31'), false)
  assert.equal(matchesCampusWeather({...weather, days:[...weather.days].reverse()}, '01', '2026-12-31'), false)
  assert.equal(matchesCampusWeather(null, '01', '2026-12-31'), false)
})

test('future queries exclude today, late responses, holidays and mixed live data across a year boundary',()=>{
  assert.equal(campusDates(today,7).at(-1),date)
  assert.equal(campusDates('2026-12-31',6).at(-1),'2027-01-06')
  for (const change of [{today:'2027-01-01'},{campus_name:'西土城'},{observed_slots:[1]},{date:'2027-01-06'}]) {
    assert.throws(()=>forecastRooms({...report,...change},selection))
  }
  for (const day of [today,'2027-01-08']) assert.throws(()=>forecastRooms({...report,date:day},{...selection,date:day}))
  assert.deepEqual(forecastRooms({...report,is_holiday:true},selection),[])
  assert.deepEqual(forecastRooms({...report,sample_dates:[]},selection),[])
})

test('free requires every selected slot to be free, missing, tied or contradictory slots remain unknown',()=>{
  const [room]=forecastRooms(report,selection)
  assert.equal(room.name,'主楼-101')
  assert.equal(forecastMatch(room,[0]),'空闲')
  assert.equal(forecastMatch(room,[0,1,2]),'占用')
  for (const chosen of [[],[0,2],[3],[8]]) assert.equal(forecastMatch(room,chosen),'未知')
  for (const change of [{unavailable_slots:[0]}, {free_count_by_slot:[3]}, {predicted_slots:[]}]) {
    assert.equal(forecastSlot({...room,...change},0),'未知')
  }
})

function loadComponents() {
  const js = buildSync({entryPoints:['src/CampusQueries.jsx'], bundle:true, platform:'node', format:'cjs',
    packages:'external', jsx:'automatic', write:false}).outputFiles[0].text
  const mod={exports:{}}
  new Function('require','module','exports',js)(createRequire(import.meta.url),mod,mod.exports)
  return mod.exports
}
const {ClassroomResults,ClassroomWeekdays,ServiceHours}=loadComponents()
const t=x=>x

test('today starts from the same-campus cache or requests the desktop backend without credentials', async () => {
  const campusId = '04'
  const fresh = {
    target_date: today,
    fetched_at: `${today}T09:42:00+08:00`,
    provider: 'sjd',
    realtime: true,
    campuses: [{campus_id: campusId, target_date: today, rooms: []}],
  }
  const request = ['fetch_classrooms', {campus_id: campusId, target_date: today}]
  const cacheLoad = ['load_saved_classrooms']
  for (const [saved, refresh, expected] of [
    [fresh, false, [cacheLoad]],
    [fresh, true, [request]],
    [null, false, [cacheLoad, request]],
    [new Error('cache unavailable'), false, [cacheLoad, request]],
    [{...fresh, target_date: '2026-12-13'}, false, [cacheLoad, request]],
    [{...fresh, campuses: [{campus_id: '01', rooms: []}]}, false, [cacheLoad, request]],
  ]) {
    const calls = []
    const command = async (...args) => {
      calls.push(args)
      if (args[0] === 'fetch_classrooms') return fresh
      if (saved instanceof Error) throw saved
      return saved
    }
    assert.equal(await loadTodayClassrooms(command, {today,campusId,refresh}), fresh)
    assert.deepEqual(calls, expected)
  }
  await assert.rejects(loadTodayClassrooms(async () => ({...fresh, target_date: date}),
    {today,campusId,refresh:true}), /当天空教室获取失败/)
})

test('a classroom cache read retired by a date or account change cannot start a network request', async () => {
  const controller = new AbortController()
  const command = async name => {
    assert.equal(name, 'load_saved_classrooms')
    controller.abort()
    return null
  }
  await assert.rejects(loadTodayClassrooms(command, {today,campusId:'04',signal:controller.signal}),
    {name:'AbortError'})
})

test('today uses the planner’s loading and retry styles without a sign-in prompt', () => {
  const render = todayStatus => renderToStaticMarkup(createElement(ClassroomResults, {
    today:todayStatus, rooms:[], needsBuildingSelection:false, selected:[0],
    slots:[{index:0,start:'08:00',end:'08:45'}], t,
  }))
  assert.match(render({loading:true}), /query-loading.*正在加载/)
  assert.match(render({error:true}), /query-error.*当天空教室获取失败.*重试/)
  assert.match(render({loading:true,classrooms:{rooms:[]}}), /暂无匹配空教室/)
  assert.doesNotMatch(render({error:true}), /账号|密码|登录|预测/)
})

test('both sources share the original room cards and expose only the requested time, with no detail controls',()=>{
  const rooms=forecastRooms(report,selection)
  const slots=[{index:0,start:'08:00',end:'08:45'},{index:1,start:'08:50',end:'09:35'}]
  const render=forecast=>renderToStaticMarkup(createElement(ClassroomResults,{forecast,rooms,selected:[0],slots,t}))
  const html=render({report,rooms})
  assert.equal(html,render(null))
  for(const text of ['主楼-101','08:00-08:45','55 座','room-card']) assert.ok(html.includes(text))
  assert.doesNotMatch(html,/2026-12|08:50|样本|依据|票数|sample_|free_count|全天|只看空闲|<details|<button/)
  assert.match(render({rooms:[]}),/暂无预测数据/)
  assert.match(render({error:true}),/重试/)
  assert.match(render({loading:true}),/正在加载/)
})

test('weekday strip has only the next occurrence of each day and disappears outside teaching weeks',()=>{
  const render=day=>renderToStaticMarkup(createElement(ClassroomWeekdays,
    {days:classroomDays(day),date:day,language:'zh-Hans',t}))
  const html=render(today)
  assert.deepEqual([...html.matchAll(/>(今天|周.)<\/button>/g)].map(m=>m[1]),['今天','周二','周三','周四','周五','周六','周日','周一'])
  assert.doesNotMatch(html,/<select|2026|12月/)
  assert.equal((html.match(/aria-pressed="true"/g)||[]).length,1)
  for (const day of ['2026-09-20','2026-10-04','2026-12-31','2027-01-05','2027-02-28','2027-06-21','2027-09-20']) {
    assert.equal(render(day),'')
  }
  assert.deepEqual(classroomDays('2027-06-18'),['2027-06-18','2027-06-19','2027-06-20'])
  assert.deepEqual(classroomDays('2027-04-02').slice(0,2),['2027-04-02','2027-04-06'])
  assert.equal(classroomDays('2027-03-01').length,8)
  assert.equal(classroomDays('2027-06-08').includes('2027-06-09'),false)
  assert.deepEqual(classroomDays(today,new Set([today])),[today])
  assert.equal(classroomDays(today,new Set([date])).includes(date),false)
  assert.deepEqual(forecastRooms({...report,today:'2027-01-05',date:'2027-01-06'},
    {today:'2027-01-05',date:'2027-01-06',campus}),[])
})

test('campus clients share confirmed teaching windows and holiday exclusions',()=>{
  const read=path=>readFileSync(new URL('../'+path,import.meta.url),'utf8')
  const windows=JSON.parse(read('contracts/v1/classroom-teaching-windows.json'))
  const breaks=JSON.parse(read('contracts/v1/classroom-teaching-breaks.json'))
  for (const path of ['native/android/app/src/main/java/com/nemoyu/wheretostudy/nativeapp/CampusPublicQueries.kt',
    'native/harmony/entry/src/main/ets/net/CampusPublicClient.ets']) {
    const source=read(path)
    for (const [first,last] of [...windows,...breaks]) assert.match(source,new RegExp(first+'[^0-9]{1,10}'+last),path+' '+first)
  }
  const apple=read('native/apple/Sources/Shared/CampusPublicDataClient.swift')
  for (const [first,last] of windows) assert.match(apple,new RegExp(first+'[^0-9]{1,10}'+last))
  for (const day of ['today','date']) assert.ok(apple.includes('!HolidayOfflineFallback.restDates.contains('+day+')'))
  const restDays=Object.values(JSON.parse(read('contracts/v1/holiday-offline.json'))).flatMap(year=>year.items)
    .filter(item=>item.type==='holiday' && windows.some(([a,b])=>a<=item.date&&item.date<=b))
    .map(item=>item.date)
  const days=breaks.flatMap(([start,end])=>campusDates(start,Math.round((Date.parse(end)-Date.parse(start))/86400000)))
  assert.deepEqual(restDays,days)
})

test('past-period selection uses Beijing end times, keeps ongoing periods and never affects a future query',()=>{
  const slots=[{index:0,end:'08:45'},{index:1,end:'09:35'}]
  const atEnd=new Date('2026-12-14T00:45:00Z')
  assert.deepEqual([...pastClassroomSlots(slots,new Date(atEnd-1),true,false)],[])
  assert.deepEqual([...pastClassroomSlots(slots,atEnd,true,false)],[0])
  assert.deepEqual([...pastClassroomSlots(slots,atEnd,true,true)],[])
  assert.deepEqual([...pastClassroomSlots(slots,atEnd,false,false)],[])
  assert.deepEqual([...pastClassroomSlots(slots,new Date('2026-12-14T15:59:59Z'),true,false)],[0,1])
  assert.deepEqual([...pastClassroomSlots(slots,new Date('2026-12-14T16:00:00Z'),true,false)],[])
})

test('service campus and category groups sit beside the heading, before the compact filter row',()=>{
  const html=renderToStaticMarkup(createElement(ServiceHours,{today,now:new Date('2026-12-14T04:30:00Z'),language:'zh-Hans',t}))
  const header=html.split('</header>')[0]
  assert.match(header,/服务时间<\/h2>.*aria-label="校区".*aria-label="分类"/)
  assert.equal((header.match(/role="group"/g)||[]).length,2)
  assert.match(html,/12:30/)
  assert.match(html,/<\/header><div class="campus-filters">.*查询日期.*搜索地点.*仅看开放/)
  assert.doesNotMatch(html,/查询时间|当前时间|type="time"|>地点</)
  assert.equal((html.match(/<select[ >]/g)||[]).length,1)
})

test('service lookup normalizes floor names, combines category and location, keeps pending hours visible',()=>{
  const entry = {category:'生活服务',place:'A区',group:'生活服务',room:'一层澡堂',status:{state:'open'}}
  const data = {campus,entries:[entry,{...entry,place:'B区',status:{state:'closed'}},
    {...entry,place:'C区',room:'便利店',status:{state:'pending'}}]}
  const select=options=>selectServices(data,{search:'',onlyOpen:true,...options})
  assert.deepEqual(select({search:'浴室 １F'}).groups.get(entry.group),[entry])
  assert.equal(select({search:'B区'}).groups.size,0)
  assert.equal(select({search:'C区'}).canFilterOpen,false)
  assert.equal(select({search:'C区'}).groups.get(entry.group)[0].room,'便利店')
  assert.equal(select({category:entry.category,onlyOpen:false}).groups.get(entry.group).length,3)
  assert.equal(safeCampusLink('https://hq.bupt.edu.cn/a'),'https://hq.bupt.edu.cn/a')
  for(const link of ['http://hq.bupt.edu.cn','https://where-to-study.cn.example.net','https://u@hq.bupt.edu.cn/',
    'https://hq.bupt.edu.cn:9999','javascript:alert(1)']) assert.equal(safeCampusLink(link),null)
})

test('public query tabs use compact labels on narrow screens and retain the full accessible destinations',()=>{
  const source=readFileSync(new URL('../src/QueryHub.jsx',import.meta.url),'utf8')
  const css=readFileSync(new URL('../src/App.css',import.meta.url),'utf8')
  const tabs=source.slice(source.indexOf('className="query-hub-segments public-query-tabs"'),source.indexOf("{tab === 'services' ? <ServiceHours"))
  assert.equal(tabs.match(/role="tab" aria-label=/g)?.length,3)
  assert.equal(tabs.match(/<QueryTabLabel /g)?.length,3)
  assert.match(source,/en: \['Shuttle', 'Events', 'Hours'\]/)
  assert.match(css,/\.public-query-tabs\s*\{[^}]*repeat\(3, minmax\(0, 1fr\)\)/)
  assert.match(css,/\.public-query-tabs button\s*\{[^}]*white-space: nowrap/)
  assert.match(css,/\.service-select svg\s*\{[^}]*inset-inline-end: 10px/)
})
