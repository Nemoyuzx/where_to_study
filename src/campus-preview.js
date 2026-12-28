// Browser preview has no Rust host. Keep the same demo boundary as the
// preview timetable and never silently mix demonstration rows with live IPC.
import {addDays, shanghaiDateString, fallbackHolidayItems} from './planner-domain.js'

export function campusPreview(command, {campus, date, time}) {
  const today = shanghaiDateString()
  const west = campus === '西土城'
  if (command === 'get_classroom_forecast') {
    const samples = [addDays(date, -7), addDays(date, -14)]
    const rooms = ['101','203','306','407'].map((room,i) => {
      const building = west ? (i<2 ? '教1':'教2') : (i<2 ? '综合教学楼N':'综合教学楼S')
      const counts = Array.from({length:14},(_,slot) => (slot+i)%4 === 3 ? 0 : 2)
      const free = counts.map((n,slot) => n && (slot+i)%3)
      const indices = counts.map((_,slot)=>slot)
      return {building,room,size:40+20*i, predicted_slots:indices,
        sample_count_by_slot:counts, free_count_by_slot:free,
        available_slots:indices.filter(s=>2*free[s]>counts[s]),
        unavailable_slots:indices.filter(s=>2*free[s]<counts[s])}
    })
    return {today,date,campus_name:campus,demo:true,is_holiday:false,observed_slots:[],sample_dates:samples,rooms}
  }
  const day = new Date(date+'T00:00:00Z').getUTCDay()
  const calendar = fallbackHolidayItems(Number(date.slice(0,4)))
  const holiday = calendar.some(item => item.date === date && item.type === 'holiday')
  const warning = !calendar.length ? '节假日安排未确认，仅供参考'
    : holiday ? '节假日可能调整开放时间，请查看后勤通知。' : null
  const meals = [{meal:'早餐',start:'07:00',end:'09:00'},{meal:'午餐',start:'11:00',end:'13:00'},{meal:'晚餐',start:'17:00',end:'18:30'}]
  const entries = [
    ['食堂',west?'学生食堂':'沙河食堂','一层',meals],
    ['食堂',west?'学生食堂':'沙河食堂','二层',meals.slice(1)],
    ['商铺','示例商店','示例商店',[{start:'08:00',end:'21:00'}]],
    ['体育场馆','体育馆','羽毛球场',[{start:'09:00',end:day===0?'17:00':'21:00'}]],
  ].map(([category,place,room,periods])=>{
    const active=periods.find(p=>time>=p.start && time<p.end)
    const next=periods.find(p=>p.start>time)
    return {category,group:category==='食堂'?place:category,place,room,periods,reference:true,
      status:warning ? {state:'pending',label:'待确认',next:null} : {state:active?'open':'closed',label:active?'开放中':'未开放',
        next:active?{date,time:active.end,action:'关门'}:next?{date,time:next.start,action:'开门'}:null}}
  })
  return {campus,today,date,time,checked_at:new Date().toISOString(),warning,entries,notices:[],demo:true}
}
