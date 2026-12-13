import assert from 'node:assert/strict'
import test from 'node:test'
import {createRequire} from 'node:module'
import {buildSync} from 'esbuild'
import {createElement} from 'react'
import {renderToStaticMarkup} from 'react-dom/server'
import {campusDates,forecastMatch,forecastRooms,forecastSlot,safeCampusLink,selectServices} from '../src/campus-domain.js'

const today = '2026-12-31', date = '2027-01-07', campus = '沙河'
const selection = {today, date, campus}
const report = {
  today,date,campus_name:campus,observed_slots:[],sample_dates:['2026-12-24','2026-12-17'],
  rooms:[{room:'101', building:'未来学习大楼', size:55, predicted_slots:[0,1,2,3],
    available_slots:[0],unavailable_slots:[1],
    sample_count_by_slot:[2,2,2,0], free_count_by_slot:[2,0,1,0]}],
}

test('future queries exclude today, late responses, holidays and mixed live data across a year boundary',()=>{
  assert.equal(campusDates(today,7).at(-1),date)
  assert.equal(campusDates(today,6).at(-1),'2027-01-06')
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

test('the rendered classroom list and expanded schedule do not publish historical dates or voting evidence',()=>{
  const js = buildSync({entryPoints:['src/CampusQueries.jsx'], bundle:true, platform:'node', format:'cjs',
    packages:'external', jsx:'automatic', write:false}).outputFiles[0].text
  const mod={exports:{}}
  new Function('require','module','exports',js)(createRequire(import.meta.url),mod,mod.exports)
  const rooms=forecastRooms(report,selection)
  const slots=Array.from({length:4},(_,index)=>({index,start:'08:00',end:'08:45'}))
  const render=(overrides={})=>renderToStaticMarkup(createElement(mod.exports.ForecastResults,{
    forecast:{report,rooms,...overrides}, rooms, selected:[0], slots,t:x=>x,
  }))
  const html=render()
  for(const text of ['主楼-101','08:00','空闲','占用','未知']) assert.ok(html.includes(text))
  assert.doesNotMatch(html,/2026-12|12-24|12-17|样本|依据|票数|sample_|free_count/)
  assert.match(render({rooms:[]}),/暂无预测数据/)
  assert.match(render({report:{is_holiday:true}}),/法定节假日/)
  assert.match(render({error:true}),/重试/)
  assert.match(render({loading:true}),/正在加载/)
})

test('service lookup normalizes floor names, combines category and location, keeps pending hours visible',()=>{
  const entry = {category:'生活服务',place:'A区',group:'生活服务',room:'一层澡堂',status:{state:'open'}}
  const data = {campus,entries:[entry,{...entry,place:'B区',status:{state:'closed'}},
    {...entry,place:'C区',room:'便利店',status:{state:'pending'}}]}
  const select=options=>selectServices(data,{search:'',onlyOpen:true,...options})
  assert.deepEqual(select({search:'浴室 １F'}).groups.get(entry.group),[entry])
  assert.equal(select({place:'B区'}).groups.size,0)
  assert.equal(select({place:'C区'}).canFilterOpen,false)
  assert.equal(select({place:'C区'}).groups.get(entry.group)[0].room,'便利店')
  assert.equal(select({category:entry.category,onlyOpen:false}).groups.get(entry.group).length,3)
  assert.equal(safeCampusLink('https://hq.bupt.edu.cn/a'),'https://hq.bupt.edu.cn/a')
  for(const link of ['http://hq.bupt.edu.cn','https://where-to-study.cn.example.net','https://u@hq.bupt.edu.cn/',
    'https://hq.bupt.edu.cn:9999','javascript:alert(1)']) assert.equal(safeCampusLink(link),null)
})
