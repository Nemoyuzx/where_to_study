import {useEffect, useMemo, useRef, useState} from 'react'
import {Clock3, ExternalLink, Loader2, RefreshCw} from 'lucide-react'
import {assignmentTime} from './course-domain.js'
import {campusDates, forecastMatch, forecastRooms, forecastSlot, safeCampusLink, selectServices} from './campus-domain.js'
import {uiDateLocale} from './ui-languages.js'
import {shanghaiClockMinutes} from './query-domain.js'
import {slotsToRanges} from './planner-domain.js'

export function DateChoice({today, date, onChange, days, label, language, t}) {
  const formatter = new Intl.DateTimeFormat(uiDateLocale(language), {
    timeZone: 'UTC', month: 'short', day: 'numeric', weekday: 'short',
  })
  return <label className="campus-field">{label}
    <select value={date} onChange={e => onChange(e.target.value)}>
      {campusDates(today, days).map((value, i) => <option key={value} value={value}>
        {i < 2 ? t(i ? '明天' : '今天') + ' · ' : ''}{formatter.format(new Date(value + 'T00:00:00Z'))}
      </option>)}
    </select>
  </label>
}

function SourceLink({href, children}) {
  const url = safeCampusLink(href)
  return url ? <a href={url} target="_blank" rel="noreferrer">{children} <ExternalLink size={12}/></a> : <span>{children}</span>
}

function ServiceRow({entry, report, t, language}) {
  const {status, periods} = entry
  const {next} = status
  const state = status.state
  const label = state === 'pending' ? '待确认' : state === 'closed' ? '未开放'
    : entry.self_service ? status.label : '开放中'
  const action = next && (['转自助','转常规'].includes(next.action) ? next.action : state === 'open' ? '关门' : '开门')
  return <article className="service-row">
    <div className="service-name">
      <strong>{entry.room}</strong>
      {entry.location && <small>{entry.location}</small>}
      {entry.weekdays_only && <small>{t('仅工作日')}</small>}
    </div>
    <div className="service-periods">
      {periods.length > 0 && <div className="service-track" aria-hidden="true" dir="ltr">
        {periods.map(p => <i key={p.start} style={{left:position(p.start),width:position(p.end, p.start)}}/>)}
        <b style={{left:position(report.time)}}/>
      </div>}
      <div className="service-ranges">
        {periods.map(p => <span key={p.start} className={state==='open' && p.start<=report.time && report.time<p.end ? 'current' : ''}>
          {p.meal && t(p.meal)+' '}<bdi dir="ltr">{p.start}–{p.end}</bdi>
        </span>)}
      </div>
      {entry.hours?.length > 1 && <small>{entry.hours.map(h => `${h.label || ''} ${h.start}–${h.end}`).join(' · ')}</small>}
      {entry.note && <small>{entry.note}</small>}
      {entry.category !== '食堂' && entry.source?.label && <small><SourceLink href={entry.source.url}>{entry.source.label}</SourceLink></small>}
    </div>
    <div className="service-state" data-state={state}>
      <strong>{language === 'zh-Hans' ? status.label : t(label)}</strong>
      {entry.reference && <small>{t('仅供参考')}</small>}
      {next && <small>{next.date !== report.date && next.date.slice(5)+' '}<bdi dir="ltr">{next.time}</bdi> {language === 'zh-Hans' ? next.action : t(action)}</small>}
    </div>
  </article>
}

function position(end, start = '00:00') {
  const minutes = clock => Number(clock.slice(0,2))*60 + Number(clock.slice(3,5))
  return (minutes(end)-minutes(start))/14.4 + '%'
}

export function ServiceHours({command, now, today, language, t}) {
  const [campus,setCampus] = useState('西土城')
  const [chosenDate,setDate] = useState('')
  const [time,setTime] = useState('')
  const [category,setCategory] = useState('')
  const [place,setPlace] = useState('')
  const [search,setSearch] = useState('')
  const [onlyOpen,setOpen] = useState(false)
  const [attempt,retry] = useState(0)
  const refreshed = useRef(0)
  const [result,setResult] = useState(null)
  const date = campusDates(today,6).includes(chosenDate) ? chosenDate : today
  const minute = shanghaiClockMinutes(now)
  const clock = time || [Math.floor(minute/60), minute%60].map(n=>String(n).padStart(2,'0')).join(':')
  const key = JSON.stringify([today,campus,date,clock,attempt])
  const snapshotAge = Math.floor(now.getTime() / 300000)
  const current = result?.key === key ? result : null
  const report = current?.report
  useEffect(() => {
    let live = true
    const refresh = attempt !== refreshed.current
    refreshed.current = attempt
    command('get_campus_service_hours', {campus,date,time:clock,refresh}).then(data => {
      if (data?.campus !== campus || data.today !== today || data.date !== date || data.time !== clock ||
          !Array.isArray(data.entries)) throw new Error('服务时间暂不可用')
      if (live) setResult({key,report:data})
    }).catch(() => { if (live) setResult({key,report:null}) })
    return () => { live = false }
  },[key,command,campus,date,clock,today,attempt,snapshotAge])
  const {categories,places,groups,canFilterOpen} = useMemo(() => selectServices(report,
    {category,place,search,onlyOpen}), [report,category,place,search,onlyOpen])
  const reset = () => { setPlace('');setCategory('');setSearch('');setOpen(false) }
  return <section className="query-events campus-services" id="campus-service-hours" role="tabpanel" aria-label={t('服务时间')}>
    <header className="query-section-header">
      <div><span>{t('北京时间')} · {clock}</span><h2>{t('服务时间')}</h2></div>
      <button type="button" disabled={!current} onClick={()=>retry(n=>n+1)} aria-label={t('刷新')}><RefreshCw size={17}/></button>
    </header>
    <div className="campus-filters">
      <div className="campus-options" role="group" aria-label={t('校区')}>
        {['西土城','沙河'].map(c=><button type="button" key={c} aria-pressed={c===campus} className={c===campus?'active':''}
          onClick={()=>{setCampus(c);setPlace('');setCategory('')}}>{t(c)}</button>)}
      </div>
      <DateChoice {...{today,date,language,t}} days={6} label={t('查询日期')} onChange={setDate}/>
      <label className="campus-field">{t('查询时间')}<input type="time" value={clock} onChange={e=>setTime(e.target.value)}/></label>
      <button className="campus-action" type="button" onClick={()=>{setTime('');setDate('')}}><Clock3 size={15}/>{t('当前时间')}</button>
    </div>
    <div className="campus-filters">
      <label className="campus-field">{t('分类')}<select value={categories.includes(category)?category:''}
        onChange={e=>{setCategory(e.target.value);setPlace('')}}>
        <option value="">{t('全部')}</option>{categories.map(c=><option key={c} value={c}>{t(c)}</option>)}
      </select></label>
      <label className="campus-field">{t('地点')}<select value={places.includes(place)?place:''} onChange={e=>setPlace(e.target.value)}>
        <option value="">{t('全部')}</option>{places.map(p=><option key={p} value={p}>{p}</option>)}
      </select></label>
      <label className="campus-field">{t('搜索地点')}<input type="search" maxLength={100} value={search} onChange={e=>setSearch(e.target.value)}/></label>
      <label className="campus-toggle"><input type="checkbox" checked={onlyOpen && canFilterOpen} disabled={!canFilterOpen}
        onChange={e=>setOpen(e.target.checked)}/>{t('仅看开放')}</label>
    </div>
    <p className="query-source-note">{t('按常规时段估算，以现场和学校通知为准。')} {report?.demo && t('示例数据')}</p>
    {!current ? <div className="query-loading" role="status"><Loader2 className="spin"/>{t('正在加载…')}</div> :
      !report ? <div className="query-error" role="alert">{t('服务时间暂不可用')} <button type="button" onClick={()=>retry(n=>n+1)}>{t('重试')}</button></div> :
      <>
        {report.warning && <p className="campus-caution" role="status">{language==='zh-Hans'?report.warning:t('暂时无法核对最新时刻表。')}</p>}
        {Array.from(groups,([heading,entries]) => <section className="service-group" key={heading}>
          <h3>{entries[0].category==='食堂'?heading:t(heading)} <small>{entries.length}</small></h3>
          {entries.map(entry => <ServiceRow key={JSON.stringify([entry.place,entry.room,entry.location])} {...{entry,report,language,t}}/>)}
        </section>)}
        {!groups.size && <div className="query-empty">{t('暂无匹配地点')} <button className="campus-action" type="button" onClick={reset}>{t('重置筛选')}</button></div>}
        <footer className="query-source-note">
          <span>{t('更新时间')} · {assignmentTime(report.checked_at)} · {t('北京时间')}</span>
          {!report.demo && <div className="campus-links">
            <SourceLink href={report.source}>{t('数据来源')}</SourceLink>
            <SourceLink href={report.image_url}>{t('食堂原表')}</SourceLink>
            <SourceLink href={report.notices_url}>{t('后勤公告')}</SourceLink>
          </div>}
          {report.notices.map(n=><p key={n.url}><SourceLink href={n.url}>{n.published} · {n.title}</SourceLink></p>)}
        </footer>
      </>}
    <SourceLink href="https://where-to-study.cn/dining">{t('查看官网')}</SourceLink>
  </section>
}

// The key protects against late responses, including returning to today
// during a request. Only public campus names and dates cross this boundary.
export function useRoomForecast(command, campus, date, today) {
  const [result, setResult] = useState(null)
  const [attempt, retry] = useState(0)
  const key = campus && date > today ? JSON.stringify([campus,date,today,attempt]) : ''
  useEffect(() => {
    if (!key) { setResult(null); return }
    let active = true
    command('get_classroom_forecast', {campus,date}).then(report => {
      if (!active) return
      const rooms = forecastRooms(report, {today,date,campus})
      setResult({key,report,rooms})
    }).catch(() => { if (active) setResult({key,error:true,rooms:[]}) })
    return () => { active = false }
  }, [key,command,campus,date,today])
  const current = result?.key === key ? result : null
  return {...current, loading: Boolean(key && !current), retry: () => retry(n => n + 1)}
}

export function ForecastResults({forecast, rooms, selected, slots, t}) {
  const {report,loading,error,retry} = forecast
  const [onlyFree,setOnlyFree] = useState(true)
  if (loading) return <div className="query-loading" role="status"><Loader2 className="spin"/>{t('正在加载…')}</div>
  if (error || !report) return <div className="query-error" role="alert">{t('空教室预测暂不可用')}
    <button type="button" onClick={retry}>{t('重试')}</button></div>
  if (report.is_holiday) return <p className="empty-state">{t('法定节假日不提供预测')}</p>
  if (!forecast.rooms.length) return <p className="empty-state">{t('暂无预测数据')}</p>
  const matches = rooms.filter(room => forecastMatch(room,selected) === '空闲')
  const visible = onlyFree ? matches : rooms
  const unknown = rooms.length && rooms.every(room => forecastMatch(room,selected) === '未知')
  return <>
    <div className="forecast-options">
      <div>{t('匹配教室')} <bdi>{matches.length} / {rooms.length}</bdi></div>
      <label className="campus-toggle"><input type="checkbox" checked={onlyFree}
        onChange={e=>setOnlyFree(e.target.checked)}/>{t('只看空闲')}</label>
    </div>
    {!selected.length ? <div className="empty-state">{t('未选择节次')}</div> :
      !visible.length ? <div className="empty-state">{t(unknown ? '暂无预测数据' : '没有符合条件的教室')}</div> :
      <div className="forecast-list">{visible.map(room => {
        const match = forecastMatch(room,selected)
        const ranges = slotsToRanges(slots.map(slot => slot.index).filter(i => forecastSlot(room,i) === '空闲'),slots)
        return <details key={room.id}>
          <summary>
            <strong>{room.name}</strong>
            <span>{room.size ? `${room.size} ${t('座')}` : t('座位未知')}</span>
            <span className="forecast-ranges" dir="ltr">{ranges.length ? ranges.map((range,index)=>
              <bdi key={range.start}>{index ? ' / ' : ''}{range.label}</bdi>) : '—'}</span>
            <b data-free={match==='空闲'}>{t(match)}</b>
          </summary>
          <div className="forecast-detail">
            <div>{t('教室全天安排')}</div>
            <ol>{slots.map(slot => {
              const i = slot.index
              const state = forecastSlot(room,i)
              return <li key={i} className={selected.includes(i)?'picked':''}>
                <bdi dir="ltr">{i+1} · {slot.start}–{slot.end}</bdi>
                <b data-free={state==='空闲'}>{t(state)}</b>
              </li>
            })}</ol>
          </div>
        </details>
      })}</div>}
  </>
}
