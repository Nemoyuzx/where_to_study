import {useCallback, useEffect, useMemo, useRef, useState} from 'react'
import {ChevronDown, ExternalLink, Loader2, RefreshCw} from 'lucide-react'
import {assignmentTime} from './course-domain.js'
import {campusDates, classroomDays, forecastRooms, loadTodayClassrooms, safeCampusLink, selectServices, todayClassroomsCache} from './campus-domain.js'
import {uiDateLocale} from './ui-languages.js'
import {shanghaiClockMinutes} from './query-domain.js'
import {displayBuildingName, getCampusClassrooms, isValidAccountScope, slotsToRanges} from './planner-domain.js'

function ServiceSelect({label, value, onChange, children}) {
  return <label className="campus-field">{label}
    <span className="service-select">
      <select value={value} onChange={e => onChange(e.target.value)}>{children}</select>
      <ChevronDown aria-hidden="true" size={15}/>
    </span>
  </label>
}

function DateChoice({today, date, onChange, days, label, language, t}) {
  const base = {timeZone:'UTC', month:'numeric', day:'numeric'}
  const formatter = new Intl.DateTimeFormat(uiDateLocale(language), {...base,weekday:'short'})
  const shortDate = new Intl.DateTimeFormat(uiDateLocale(language), base)
  return <ServiceSelect label={label} value={date} onChange={onChange}>
    {campusDates(today, days).map((value, i) => {
      const day = new Date(value + 'T00:00:00Z')
      return <option key={value} value={value}>
        {i < 2 ? t(i ? '明天' : '今天') + ' · ' + shortDate.format(day) : formatter.format(day)}
      </option>
    })}
  </ServiceSelect>
}

function SourceLink({href, children}) {
  const url = safeCampusLink(href)
  return url ? <a href={url} target="_blank" rel="noreferrer">{children} <ExternalLink size={12}/></a> : <span>{children}</span>
}

const compactCategories = {'食堂':'Dining', '生活场馆':'Amenities', '体育场馆':'Sports'}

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
  const [category,setCategory] = useState('')
  const [search,setSearch] = useState('')
  const [onlyOpen,setOpen] = useState(false)
  const [attempt,retry] = useState(0)
  const refreshed = useRef(0)
  const [result,setResult] = useState(null)
  const date = campusDates(today,6).includes(chosenDate) ? chosenDate : today
  const minute = shanghaiClockMinutes(now)
  const clock = [Math.floor(minute/60), minute%60].map(n=>String(n).padStart(2,'0')).join(':')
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
  const filterData = result?.report?.campus === campus ? result.report : null
  const {categories,groups,canFilterOpen} = useMemo(() => selectServices(filterData,
    {category,search,onlyOpen}), [filterData,category,search,onlyOpen])
  const reset = () => { setCategory('');setSearch('');setOpen(false) }
  return <section className="query-events campus-services" id="campus-service-hours" role="tabpanel" aria-label={t('服务时间')}>
    <header className="query-section-header service-header">
      <div className="service-title"><span>{t('北京时间')} · {clock}</span><h2>{t('服务时间')}</h2></div>
      <div className="campus-options service-campus" role="group" aria-label={t('校区')}>
        {['西土城','沙河'].map(c=><button type="button" key={c} aria-pressed={c===campus} className={c===campus?'active':''}
          onClick={()=>{if (c!==campus) {setCampus(c);setCategory('')}}}>{t(c)}</button>)}
      </div>
      <div className="campus-options service-categories" role="group" aria-label={t('分类')}>
        {['',...categories].map(c=>{
          const active=(categories.includes(category)?category:'')===c
          const full=t(c || '全部')
          const compact=language==='en' && compactCategories[c]
          return <button type="button" key={c} aria-pressed={active} aria-label={full} className={active?'active':''}
            onClick={()=>setCategory(c)}>
            {compact ? <><span className="category-full">{full}</span><span className="category-short">{compact}</span></> : full}
          </button>
        })}
      </div>
      <button type="button" disabled={!current} onClick={()=>retry(n=>n+1)} aria-label={t('刷新')}><RefreshCw size={17}/></button>
    </header>
    <div className="campus-filters">
      <DateChoice {...{today,date,language,t}} days={6} label={t('查询日期')} onChange={setDate}/>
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
  const key = campus && date > today && classroomDays(today).includes(date) ? JSON.stringify([campus,date,today,attempt]) : ''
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

export function useTodayClassrooms(command, {campusId, today, enabled, listen}) {
  const [cache, setCache] = useState(null)
  const [status, setStatus] = useState(null)
  const [cacheRevision, setCacheRevision] = useState(0)
  const cached = useRef(null)
  const pending = useRef(null)
  const updateRevision = useRef(0)
  const refreshAfterReset = useRef(false)
  const key = `${today}:${campusId}`

  const publish = useCallback(data => {
    cached.current = data
    setCache(data)
  }, [])
  const cancel = useCallback(() => {
    updateRevision.current += 1
    pending.current?.abort()
    pending.current = null
  }, [])
  const reset = useCallback(() => {
    cancel()
    publish(null)
    setStatus(null)
    refreshAfterReset.current = true
    setCacheRevision(revision => revision + 1)
  }, [cancel, publish])

  const load = useCallback(async (refresh = false) => {
    if (!enabled || pending.current || (!refresh && todayClassroomsCache(cached.current, today, campusId))) return
    const controller = new AbortController()
    pending.current = controller
    updateRevision.current += 1
    setStatus({key, loading: true})
    try {
      const data = await loadTodayClassrooms(command, {today, campusId, refresh, signal: controller.signal})
      if (!controller.signal.aborted) {
        publish(data)
        setStatus(null)
      }
    } catch {
      if (!controller.signal.aborted) setStatus({key, error: true})
    } finally {
      if (pending.current === controller) pending.current = null
    }
  }, [command, enabled, today, campusId, key, publish])

  useEffect(() => {
    if (!enabled) return
    const refresh = refreshAfterReset.current
    refreshAfterReset.current = false
    void load(refresh)
    function retryOnFocus() {
      if (!document.hidden) void load()
    }
    window.addEventListener('focus', retryOnFocus)
    document.addEventListener('visibilitychange', retryOnFocus)
    return () => {
      cancel()
      window.removeEventListener('focus', retryOnFocus)
      document.removeEventListener('visibilitychange', retryOnFocus)
    }
  }, [enabled, load, cancel, cacheRevision])

  useEffect(() => {
    if (!enabled || !listen) return
    let active = true
    const release = listen('classrooms:auto-fetched', ({payload}) => {
      const scope = payload?.account_scope
      if (!active || pending.current || (scope !== 'public-classrooms-v1' && !isValidAccountScope(scope))) return
      const revision = ++updateRevision.current
      void command('load_saved_classrooms_for_scope', {account_scope: scope}).then(data => {
        if (!active || revision !== updateRevision.current) return
        const next = todayClassroomsCache(data, today, campusId)
        if (next) {
          publish(next)
          setStatus(null)
        }
      }).catch(() => {})
    })
    return () => {
      active = false
      void release.then(unlisten => unlisten()).catch(() => {})
    }
  }, [enabled, listen, command, today, campusId, publish])

  const current = todayClassroomsCache(cache, today, campusId)
  return {
    classrooms: getCampusClassrooms(current, campusId),
    loading: status?.key === key && Boolean(status.loading),
    error: status?.key === key && Boolean(status.error) && !current,
    retry: () => void load(true),
    reset,
  }
}

export function ClassroomWeekdays({days,date,onChange,language,t}) {
  if (days.length < 2) return null
  const formatter = new Intl.DateTimeFormat(uiDateLocale(language), {weekday:'short', timeZone:'UTC'})
  return <div className="campus-options classroom-weekdays" role="group" aria-label={t('查询日期')}>
    {days.map((day,index) => <button type="button" key={day} aria-pressed={day===date}
      className={day===date ? 'active' : ''} onClick={()=>onChange(day)}>
      {index===0 ? t('今天') : formatter.format(new Date(day+'T00:00:00Z'))}
    </button>)}
  </div>
}

// The original result cards serve both sources. Only the requested periods
// are relevant after filtering; no second room schedule is rendered.
export function ClassroomResults({forecast,today,rooms,needsBuildingSelection,selected,slots,t}) {
  const source = forecast || today
  if (source?.loading && !today?.classrooms) return <div className="query-loading" role="status"><Loader2 className="spin"/>{t('正在加载…')}</div>
  if (source?.error) return <div className="query-error" role="alert">{t(forecast ? '空教室预测暂不可用' : '当天空教室获取失败')}
    <button type="button" onClick={source.retry}>{t('重试')}</button></div>
  const empty = forecast && !forecast.rooms?.length ? '暂无预测数据'
    : needsBuildingSelection ? '未选择教学楼'
    : !selected.length ? '未选择节次'
    : !rooms.length ? '暂无匹配空教室' : ''
  const times = slotsToRanges(selected,slots).map(range=>range.label).join(' / ')
  return <div className="room-list">
    {empty ? <div className="empty-state">{t(empty)}</div> : rooms.slice(0,80).map(room=>(
      <article key={room.id} className="room-card">
        <div>
          <strong>{displayBuildingName(room.name)}</strong>
          <span>{room.size ? `${room.size} ${t('座')}` : t('座位未知')}</span>
        </div>
        <p>{times}</p>
      </article>
    ))}
  </div>
}
