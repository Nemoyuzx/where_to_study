import { useEffect, useId, useMemo, useRef, useState } from 'react'
import {
  AlertTriangle,
  BusFront,
  CalendarClock,
  Clock3,
  ChevronDown,
  ExternalLink,
  Loader2,
  MapPin,
  RefreshCw,
  Route,
  Search,
  Star,
} from 'lucide-react'

import { calendarDeadlineVisualKind, shanghaiDateString } from './planner-domain.js'
import { uiDateLocale } from './ui-languages.js'
import { uiText } from './ui-text.js'
import AnimatedDisclosure from './AnimatedDisclosure.jsx'
import {ServiceHours} from './CampusQueries.jsx'
import {
  buildShuttleDayView,
  buildShuttleTimetable,
  filterImportantEvents,
  importantEventFavorite,
  importantEventFilterOptions,
  importantEventVisibleCount,
  isLegalShuttleHoliday,
  IMPORTANT_EVENT_BATCH_SIZE,
  mergeImportantEventCatalog,
  nextImportantEventVisibleCount,
  resolvedShuttleSelection,
  shanghaiClockMinutes,
  shanghaiWeekdayKey,
  SHUTTLE_WEEKDAYS,
} from './query-domain.js'

const EVENT_TYPE_LABELS = Object.freeze({
  competition: '学科竞赛',
  conference: '学术会议',
  journal_special_issue: '期刊专题',
  hackathon: '黑客松',
  summer_camp: '夏令营',
  pre_admission: '预推免',
})

function formatDeadline(value, language) {
  const date = new Date(value)
  if (!Number.isFinite(date.getTime())) return value || ''
  return new Intl.DateTimeFormat(uiDateLocale(language), {
    calendar: 'gregory',
    timeZone: 'Asia/Shanghai',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
    hour12: false,
  }).format(date)
}

function periodLabel(period, language) {
  if (!period) return ''
  if (period.start_date && period.end_date) {
    return `${period.start_date} – ${period.end_date}`
  }
  if (period.start_date) return uiText(language, '自 {date} 起', 'From {date}', {date:period.start_date})
  return period.label
}

function fullTimetableDates(period, language) {
  if (period.start_date) return periodLabel(period, language)
  return period.end_date ? `${uiText(language, '截至', 'Until')} ${period.end_date}` : null
}

const TIMETABLE_PERIOD_STATES = { active: '当前时段', upcoming: '未来时段', ended: '已过时段' }

function typeLabel(type, t) {
  return t(EVENT_TYPE_LABELS[type] || type)
}

function statusLabel(state, t) {
  return {
    active: t('当前执行'),
    upcoming: t('尚未开始'),
    ended: t('历史时段'),
    unknown: t('时段待确认'),
  }[state] || t('时段待确认')
}

function QueryError({ fallback, language, message, onRetry, t }) {
  return (
    <div className="query-error" role="alert">
      <AlertTriangle size={20} />
      <div><strong>{t('数据暂时无法读取')}</strong><span>{language === 'en' ? t(fallback) : t(message)}</span></div>
      <button type="button" onClick={onRetry}><RefreshCw size={15} />{t('重新加载')}</button>
    </div>
  )
}

export function ShuttleFullTimetableCard({ title, description, sourceURL, sourceLabel, children }) {
  return (
    <section className="shuttle-full-timetable" aria-label={title}>
      <header className="shuttle-full-heading">
        <h3><BusFront size={20} aria-hidden="true" />{title}</h3>
        {sourceURL ? <a href={sourceURL} target="_blank" rel="noreferrer">{sourceLabel}<ExternalLink size={14} /></a> : null}
        <p>{description}</p>
      </header>
      <div className="shuttle-full-timetable-content">{children}</div>
    </section>
  )
}

export function ShuttleTimetableDisclosure({ title, subtitle, status, className = '', children }) {
  const [expanded, setExpanded] = useState(false)
  const id = useId()
  return <section className={className}>
    <button type="button" className="shuttle-subsection-toggle" aria-expanded={expanded} aria-controls={id}
      aria-label={title} aria-describedby={subtitle || status ? `${id}-metadata` : undefined}
      onClick={() => setExpanded(value => !value)}>
      <span>
        <strong dir="auto">{title}</strong>
        {(subtitle || status) && <span className="shuttle-section-meta" id={`${id}-metadata`}>
          {subtitle && <small>{subtitle}</small>}
          {status && <small>{status}</small>}
        </span>}
      </span>
      <ChevronDown size={18} className="shuttle-subsection-chevron" aria-hidden="true" />
    </button>
    <AnimatedDisclosure expanded={expanded} id={id}>{children}</AnimatedDisclosure>
  </section>
}

export function ShuttleTimetableWeek({ rows, language }) {
  return (
    <dl className="shuttle-full-week">
      {SHUTTLE_WEEKDAYS.map(({ key, label, english }) => {
        const departures = rows.filter(row => row.services?.[key])
        return (
          <div className="shuttle-full-day" key={key}>
            <dt>{uiText(language, label, english)}</dt>
            <dd>
              {departures.length ? (
                <ol className="shuttle-full-departures">
                  {departures.map(({ departure_time: time, services }, index) => (
                    <li key={`${time}-${index}`}>
                      <time dateTime={time} dir="ltr">{time}</time>
                      <span><bdi>{services[key].vehicle}</bdi> × {services[key].count}</span>
                    </li>
                  ))}
                </ol>
              ) : uiText(language, '无班次', 'No departures')}
            </dd>
          </div>
        )
      })}
    </dl>
  )
}

// Narrow labels are visual only. Keep each destination's full accessible name.
const compactQueryLabels = {
  en: ['Shuttle', 'Events', 'Hours'], es: ['Bus', 'Eventos', 'Horarios'],
  pt: ['Ônibus', 'Eventos', 'Horários'], ja: ['バス', 'イベント', '営業時間'],
  ru: ['Автобус', 'События', 'Часы'], tr: ['Servis', 'Etkinlik', 'Saatler'],
  ar: ['الحافلة', 'الفعاليات', 'الساعات'], th: ['รถรับส่ง', 'กิจกรรม', 'เวลา'],
  ms: ['Bas', 'Acara', 'Waktu'], id: ['Bus', 'Acara', 'Jam'], vi: ['Xe buýt', 'Sự kiện', 'Giờ mở'],
}

function QueryTabLabel({full,compact}) {
  return <><span className="query-tab-full">{full}</span><span className="query-tab-short">{compact || full}</span></>
}

export default function QueryHub({
  command,
  favoriteItems,
  isFavorite,
  language,
  onToggleFavorite,
  hasAcademicAccount = false,
  onOpenAccount,
  examSnapshot,
  holidayDataByYear = {},
  t,
}) {
  const text = (zh, english) => uiText(language, zh, english)
  const weekdays = useMemo(() => Object.fromEntries(SHUTTLE_WEEKDAYS.map((day,index) =>
    [day.key, new Intl.DateTimeFormat(uiDateLocale(language), {weekday:'short',timeZone:'UTC'})
      .format(new Date(Date.UTC(2026,0,5+index)))])), [language])
  const [tab, setTab] = useState('shuttle')
  const compact = compactQueryLabels[language] || []
  const [shuttle, setShuttle] = useState(null)
  const [shuttleLoading, setShuttleLoading] = useState(true)
  const [shuttleError, setShuttleError] = useState('')
  const [importantEvents, setImportantEvents] = useState(null)
  const [eventsLoading, setEventsLoading] = useState(true)
  const [eventsError, setEventsError] = useState('')
  const [weekdaySelection, setWeekdaySelection] = useState(null)
  const [periodSelection, setPeriodSelection] = useState(null)
  const [now, setNow] = useState(() => new Date())
  const [query, setQuery] = useState('')
  const [eventType, setEventType] = useState('all')
  const [category, setCategory] = useState('all')
  const [eventSource, setEventSource] = useState('all')
  const [includeExpired, setIncludeExpired] = useState(false)
  const eventLoadSentinelRef = useRef(null)

  const loadShuttle = async () => {
    setShuttleLoading(true)
    setShuttleError('')
    try {
      setShuttle(await command('fetch_shuttle_bus'))
    } catch (error) {
      setShuttleError(error?.message || String(error))
    } finally {
      setShuttleLoading(false)
    }
  }

  const loadImportantEvents = async () => {
    setEventsLoading(true)
    setEventsError('')
    try {
      setImportantEvents(await command('fetch_important_events'))
    } catch (error) {
      setEventsError(error?.message || String(error))
    } finally {
      setEventsLoading(false)
    }
  }

  useEffect(() => {
    void loadShuttle()
    void loadImportantEvents()
  }, []) // Both sources warm once, independently from segment animations.

  useEffect(() => {
    const timer = window.setInterval(() => setNow(new Date()), 30_000)
    return () => window.clearInterval(timer)
  }, [])

  const today = shanghaiDateString(now)
  const holidayItems = holidayDataByYear[today.slice(0, 4)]?.items
  const hasHolidayData = Boolean(holidayItems?.length)
  const isPublicHoliday = hasHolidayData && isLegalShuttleHoliday(holidayItems, today)
  const currentWeekday = shanghaiWeekdayKey(now)
  const shuttleTimetable = useMemo(
    () => buildShuttleTimetable(shuttle || {}, today),
    [shuttle, today],
  )
  const noticeIdentity = `${shuttleTimetable.latest?.id || ''}\u001f${shuttleTimetable.notice?.id || ''}`
  const { weekday: selectedWeekday, period: selectedPeriod } = resolvedShuttleSelection({
    weekdaySelection,
    periodSelection,
    today,
    currentWeekday,
    noticeIdentity,
  })
  const shuttleView = useMemo(() => buildShuttleDayView(shuttle || {}, {
    today,
    weekday: selectedWeekday,
    currentWeekday,
    nowMinutes: !hasHolidayData || isPublicHoliday ? null : shanghaiClockMinutes(now),
    selectedPeriod,
  }), [currentWeekday, hasHolidayData, isPublicHoliday, now, selectedPeriod, selectedWeekday, shuttle, today])
  const eventCatalog = useMemo(
    () => mergeImportantEventCatalog(importantEvents?.items || [], favoriteItems),
    [favoriteItems, importantEvents],
  )
  const eventCatalogIdentity = useMemo(() => eventCatalog.map((item) => (
    `${item.source_type}\u001f${item.id}\u001f${item.primary_deadline}`
  )).join('\u001e'), [eventCatalog])
  const eventRenderKey = [
    query,
    eventType,
    category,
    eventSource,
    includeExpired ? 'ended' : 'active',
    eventCatalogIdentity,
  ].join('\u001d')
  const [eventRenderWindow, setEventRenderWindow] = useState(() => ({
    key: '',
    count: IMPORTANT_EVENT_BATCH_SIZE,
  }))
  const eventOptions = useMemo(
    () => importantEventFilterOptions(eventCatalog, {
      type: eventType,
      source: eventSource,
      includeExpired,
      now,
    }),
    [eventCatalog, eventSource, eventType, includeExpired, now],
  )
  const filteredEvents = useMemo(() => filterImportantEvents(eventCatalog, {
    query,
    type: eventType,
    category,
    source: eventSource,
    includeExpired,
    now,
  }), [category, eventCatalog, eventSource, eventType, includeExpired, now, query])
  const favoriteOnlyMissing = useMemo(() => favoriteItems.filter((favorite) => (
    ['contest_ddl', 'school_notice'].includes(favorite.source_type)
      && !filteredEvents.some((item) => (
        item.source_type === favorite.source_type
          && item.id === favorite.id
          && item.primary_deadline === favorite.primary_deadline
      ))
  )), [favoriteItems, filteredEvents])
  const visibleCount = importantEventVisibleCount(
    eventRenderWindow,
    eventRenderKey,
    filteredEvents.length,
  )
  const visibleEvents = filteredEvents.slice(0, visibleCount)

  useEffect(() => {
    setEventRenderWindow({ key: eventRenderKey, count: IMPORTANT_EVENT_BATCH_SIZE })
  }, [eventRenderKey])

  useEffect(() => {
    const sentinel = eventLoadSentinelRef.current
    if (!sentinel || visibleCount >= filteredEvents.length) return undefined
    const observer = new IntersectionObserver((entries) => {
      if (!entries.some((entry) => entry.isIntersecting)) return
      setEventRenderWindow((current) => {
        if (current.key !== eventRenderKey) return current
        const count = nextImportantEventVisibleCount(current.count, filteredEvents.length)
        return count === current.count ? current : { key: current.key, count }
      })
    }, { rootMargin: '320px 0px' })
    observer.observe(sentinel)
    return () => observer.disconnect()
  }, [eventRenderKey, filteredEvents.length, visibleCount])

  useEffect(() => {
    if (eventType !== 'all' && !eventOptions.types.includes(eventType)) {
      setEventType('all')
    }
  }, [eventOptions.types, eventType])

  useEffect(() => {
    if (category !== 'all' && !eventOptions.categories.includes(category)) {
      setCategory('all')
    }
  }, [category, eventOptions.categories])

  return (
    <section className="query-hub" aria-label={t('综合查询')}>
      <div className="query-hub-segments public-query-tabs" role="tablist" aria-label={t('查询类型')}>
        <button type="button" role="tab" aria-label={t('班车查询')} aria-selected={tab === 'shuttle'} className={tab === 'shuttle' ? 'active' : ''} onClick={() => setTab('shuttle')}>
          <BusFront size={17} aria-hidden="true"/><QueryTabLabel full={t('班车查询')} compact={compact[0]}/>
        </button>
        <button type="button" role="tab" aria-label={t('重要事件')} aria-selected={tab === 'events'} className={tab === 'events' ? 'active' : ''} onClick={() => setTab('events')}>
          <CalendarClock size={17} aria-hidden="true"/><QueryTabLabel full={t('重要事件')} compact={compact[1]}/>
        </button>
        <button type="button" role="tab" aria-label={t('服务时间')} aria-selected={tab === 'services'} aria-controls="campus-service-hours" className={tab === 'services' ? 'active' : ''} onClick={() => setTab('services')}>
          <Clock3 size={17} aria-hidden="true"/><QueryTabLabel full={t('服务时间')} compact={compact[2]}/>
        </button>
      </div>

      {tab === 'services' ? <ServiceHours {...{command, now, today, language, t}}/> : tab === 'shuttle' ? (
        <div className="query-shuttle" role="tabpanel">
          <header className="query-section-header">
            <div><span>{t('今日校区班车')}</span><h2>{t('西土城 ↔ 沙河')}</h2></div>
            <button type="button" onClick={loadShuttle} disabled={shuttleLoading} aria-label={t('刷新班车信息')}>
              <RefreshCw className={shuttleLoading ? 'spin' : ''} size={17} />
            </button>
          </header>
          {shuttleLoading && !shuttle ? <div className="query-loading"><Loader2 className="spin" />{t('正在读取最新班车信息…')}</div> : null}
          {shuttleError ? <QueryError fallback="班车信息暂时无法读取。" language={language} message={shuttleError} onRetry={loadShuttle} t={t} /> : null}
          {shuttle ? (
            <>
              <section className={`shuttle-status-card ${shuttle.status === 'stale' ? 'stale' : ''}`}>
                <div>
                  <span>{shuttleView.usingFallback ? t('上一份完整时刻表，仅供对照') : statusLabel(shuttleView.periodState, t)}</span>
                  <strong>{shuttleView.latest?.title || t('等待班车通知')}</strong>
                  <small>{periodLabel(shuttleView.period, language)} · {t('更新于')} {formatDeadline(shuttle.generated_at, language)}</small>
                </div>
                <a href={shuttleView.latest?.source_url || shuttle.source?.page_url} target="_blank" rel="noreferrer">{t('后勤部原文')}<ExternalLink size={14} /></a>
              </section>

              {!hasHolidayData || isPublicHoliday ? <aside className="shuttle-holiday-notice" role="note">
                <BusFront size={18} aria-hidden="true" />
                <div>
                  <strong>{text('节假日班车提示', 'Public holiday shuttle notice')}</strong>
                  <p>{!hasHolidayData ? t('节假日安排未确认，请查看班车通知') : text('今日为法定节假日，不一定有班车。请以学校放假安排为准，放假期间无班车。',
                    'Today is a public holiday; shuttle service may be unavailable. Follow the university holiday arrangements. Shuttle buses do not run during the holiday closure.')}</p>
                  {shuttleTimetable.holidayNotice?.source?.source_url ? (
                    <a href={shuttleTimetable.holidayNotice.source.source_url} target="_blank" rel="noreferrer">
                      {t('后勤部原文')}<ExternalLink size={13} />
                    </a>
                  ) : null}
                </div>
              </aside> : null}

              {shuttleView.periods.length > 1 ? (
                <div className="shuttle-period-options" aria-label={t('运行时段')}>
                  {shuttleView.periods.map(({ key, period }, index) => (
                    <button type="button" className={shuttleView.visiblePeriod === key ? 'active' : ''} onClick={() => setPeriodSelection({ key, date: today, noticeIdentity })} key={key}>
                      <span>{t('时段')} {index + 1}</span><strong>{periodLabel(period, language)}</strong>
                    </button>
                  ))}
                </div>
              ) : null}

              <div className="shuttle-weekday-options" aria-label={t('选择星期')}>
                {SHUTTLE_WEEKDAYS.map((weekday) => (
                  <button type="button" className={selectedWeekday === weekday.key ? 'active' : ''} onClick={() => setWeekdaySelection({ key: weekday.key, date: today })} key={weekday.key}>
                    {weekdays[weekday.key]}
                    {currentWeekday === weekday.key ? <small>{t('今')}</small> : null}
                  </button>
                ))}
              </div>

              <div className="shuttle-route-list">
                {shuttleView.routes.length ? shuttleView.routes.map((route) => (
                  <article key={`${route.from}-${route.to}`}>
                    <header><div><strong>{route.from} <b>→</b> {route.to}</strong><span>{route.stop ? <><MapPin size={13} />{route.stop}</> : periodLabel(shuttleView.period, language)}</span></div><small>{selectedWeekday === currentWeekday ? t('今天') : t('所选星期')}</small></header>
                    {route.departures.length ? <ol>{route.departures.map((departure) => (
                      <li className={`${departure.departed ? 'departed' : ''}${departure.next ? ' next' : ''}`} key={departure.departureTime}>
                        <time>{departure.departureTime}</time>
                        <div><strong>{departure.departed ? t('已过发车时间') : departure.next ? t('下一班') : t('计划班次')}</strong><span>{departure.service.vehicle} × {departure.service.count}</span></div>
                        {departure.next ? <BusFront size={18} aria-hidden="true" /> : <Route size={18} aria-hidden="true" />}
                      </li>
                    ))}</ol> : <p className="query-empty">{t('当天暂无班车')}</p>}
                  </article>
                )) : <p className="query-empty">{t(
                  shuttleView.periods.length
                    ? '今日没有生效的班车时刻表'
                    : '暂无可安全展示的结构化班次',
                )}</p>}
              </div>

              {shuttleTimetable.periods.length > 0 && <ShuttleFullTimetableCard
                title={text('完整班车时刻表', 'Full shuttle timetable')}
                description={t('按运行时段、方向和星期展示学校公布的计划班次；实际运行以官方通知为准。')}
                sourceURL={shuttleTimetable.notice?.source_url} sourceLabel={t('后勤部原文')}>
                {shuttleTimetable.usingFallback ? (
                  <p className="shuttle-full-fallback">{text('最新通知暂无已核实的结构化时刻表，以下为上一份已解析通知的班次，仅供对照。',
                    'The newest notice has no verified timetable; the tables below come from the previous parsed notice for reference.')}</p>
                ) : null}
                {shuttleTimetable.periods.map(({ key, period, state, routes }) => (
                  <ShuttleTimetableDisclosure className="shuttle-full-period" key={key}
                    title={period.label} subtitle={fullTimetableDates(period, language)}
                    status={t(TIMETABLE_PERIOD_STATES[state] || '时段待确认')}>
                    <div className="shuttle-full-routes">
                      {routes.map((route, routeIndex) => (
                        <ShuttleTimetableDisclosure className="shuttle-full-route" key={`${route.from}-${route.to}-${routeIndex}`}
                          title={`${route.from} → ${route.to}`} subtitle={route.stop}>
                          <ShuttleTimetableWeek rows={route.rows} language={language} />
                        </ShuttleTimetableDisclosure>
                      ))}
                    </div>
                  </ShuttleTimetableDisclosure>
                ))}
              </ShuttleFullTimetableCard>}

              <p className="query-source-note">
                {t('第三方来源：北京邮电大学后勤部，经 Where To Study 服务端结构化整理；法定节假日及临时调整请以原文为准。')}
                {' '}<a href="https://where-to-study.cn/api/shuttle-bus" target="_blank" rel="noreferrer">API</a>
              </p>
            </>
          ) : null}
        </div>
      ) : tab === 'events' ? (
        <div className="query-events" role="tabpanel">
          <header className="query-section-header">
            <div><span>{t('公开活动与校内通知')}</span><h2>{t('按截止时间查找重要事件')}</h2></div>
            <button type="button" onClick={loadImportantEvents} disabled={eventsLoading} aria-label={t('刷新重要事件')}><RefreshCw className={eventsLoading ? 'spin' : ''} size={17} /></button>
          </header>
          <div className="event-query-controls">
            <label className="event-query-search"><Search size={17} /><input type="search" value={query} onChange={(event) => setQuery(event.target.value)} placeholder={t('搜索赛事、会议、学校、方向…')} /></label>
            <label><span>{t('类型')}</span><select value={eventType} onChange={(event) => { setEventType(event.target.value); setCategory('all') }}><option value="all">{t('全部类型')}</option>{eventOptions.types.map((type) => <option value={type} key={type}>{typeLabel(type, t)}</option>)}</select></label>
            <label><span>{t('分类')}</span><select value={category} onChange={(event) => setCategory(event.target.value)}><option value="all">{t('全部分类')}</option>{eventOptions.categories.map((value) => <option value={value} key={value}>{value}</option>)}</select></label>
            <label><span>{t('来源')}</span><select value={eventSource} onChange={(event) => { setEventSource(event.target.value); setCategory('all') }}><option value="all">{t('全部来源')}</option><option value="public">{t('公开活动')}</option><option value="school">{t('校内通知')}</option></select></label>
            <div className="event-expired-toggle"><span>{t('显示已结束')}</span><button type="button" role="switch" className="settings-switch" aria-checked={includeExpired} onClick={() => setIncludeExpired((value) => !value)}><span aria-hidden="true" /></button></div>
          </div>
          {eventsLoading && !importantEvents ? <div className="query-loading"><Loader2 className="spin" />{t('正在更新重要事件…')}</div> : null}
          {eventsError ? <QueryError fallback="重要事件暂时无法读取。" language={language} message={eventsError} onRetry={loadImportantEvents} t={t} /> : null}
          <div className="event-query-summary"><strong>{t('按 DDL 由近到远')}</strong><span>{t('{count} 条结果', { count: filteredEvents.length })}</span></div>
          <div className="important-event-list">
            {visibleEvents.map((item) => {
              const favorite = importantEventFavorite(item)
              const selected = isFavorite(favorite)
              const details = [item.organizer, item.level, item.location].filter(Boolean)
              return (
                <article className={calendarDeadlineVisualKind(item)} key={`${item.source_type}-${item.id}-${item.primary_deadline}`}>
                  <div className="important-event-main">
                    <div className="important-event-kicker"><span>{item.source_type === 'school_notice' ? t('校内通知') : typeLabel(item.event_type, t)}</span><small>{item.deadline_label || t('最近节点')}</small></div>
                    <h3>{item.official_url ? <a href={item.official_url} target="_blank" rel="noreferrer">{item.name}<ExternalLink size={14} /></a> : item.name}</h3>
                    {details.length ? <p>{details.join(' · ')}</p> : null}
                    <div className="important-event-tags">{(item.categories || []).slice(0, 4).map((value) => <span key={value}>{value}</span>)}{(item.tags || []).slice(0, 2).map((value) => <span className="rank" key={value}>{value}</span>)}</div>
                  </div>
                  <div className="important-event-deadline"><strong>{formatDeadline(item.primary_deadline, language)}</strong><span>{item.source_name || (item.source_type === 'school_notice' ? t('北京邮电大学教学云平台') : 'Contest DDL')}</span></div>
                  <button type="button" className={`deadline-favorite-button ${selected ? 'active' : ''}`} aria-label={selected ? t('取消收藏') : t('收藏')} aria-pressed={selected} onClick={() => onToggleFavorite(favorite)}><Star size={18} fill={selected ? 'currentColor' : 'none'} /></button>
                </article>
              )
            })}
            {!eventsLoading && !eventsError && visibleEvents.length === 0 ? <p className="query-empty">{t('没有符合条件的重要事件')}</p> : null}
          </div>
          {visibleCount < filteredEvents.length ? (
            <div
              ref={eventLoadSentinelRef}
              className="event-load-sentinel"
              role="status"
              aria-label={t('继续加载重要事件')}
            ><Loader2 className="spin" size={17} /><span>{t('继续加载重要事件')}</span></div>
          ) : null}
          {favoriteOnlyMissing.length ? <p className="query-source-note">{t('另有 {count} 条已收藏事件因当前筛选或来源变化未列出，可在收藏管理中查看。', { count: favoriteOnlyMissing.length })}</p> : null}
          <p className="query-source-note">{t('第三方来源：Contest DDL 与校内竞赛通知脚本；不包含课程作业 DDL，所有时间请以官方原文为准。')} <a href="https://nemoyuzx.github.io/contest-ddl/" target="_blank" rel="noreferrer">Contest DDL</a> · <a href="https://where-to-study.cn/contest-ddl/" target="_blank" rel="noreferrer">Contest DDL mirror</a> · <a href="https://where-to-study.cn/api/contest-events" target="_blank" rel="noreferrer">contest-events API</a> · <a href="https://where-to-study.cn/api/contest-notices" target="_blank" rel="noreferrer">contest-notices API</a></p>
        </div>
      ) : null}
    </section>
  )
}
