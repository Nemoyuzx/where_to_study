import { useEffect, useId, useMemo, useRef, useState } from 'react'
import {
  BookOpen, Check, ChevronDown, ChevronLeft, ChevronRight, ClipboardPaste, Copy,
  FileUp, QrCode, Share2, Trash2, UserRound, UsersRound, X,
} from 'lucide-react'
import { uiText } from './ui-text.js'
import { FALLBACK_SLOTS, addDays } from './planner-domain.js'
import {
  MAX_SHARE_BYTES, appendShared, decodeShare, editShared, encodeShare, exportGroups,
} from './schedule-share.js'
import { decodeShareInput, qrDisplayWidth, readShareImage, shareQrImage } from './schedule-qr.js'
import './ScheduleSharing.css'

const pages = ['export', 'import', 'friends']
const weekdays = {
  zh: ['周一', '周二', '周三', '周四', '周五', '周六', '周日'],
  en: ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'],
}

const copy = {
  zh: {
    title: '课表分享', close: '关闭课表分享', export: '分享', import: '导入', friends: '好友',
    ownTitle: '分享范围', ownHelp: '含教师、地点和上课时间。请只分享给信任的人。',
    picked: (n, total) => `已选 ${n} / ${total} 门`, ready: '分享预览', backPick: '重新选择',
    received: '导入课表', raw: '查看分享文本',
    noCourses: '暂无可分享的普通课程。', all: '整学期', choose: '选择课程',
    every: '全选', clear: '清空', generate: '预览分享', copy: '复制文本', copied: '课表文本已复制。',
    share: '系统分享', showQr: '显示二维码', hideQr: '收起二维码', qrLoading: '正在生成二维码…',
    qrAlt: '课表分享二维码', qrFailed: '无法生成二维码。可以复制文本或减少要分享的课程。',
    clipboardFailed: '无法访问剪贴板。请手动复制或粘贴文本。', shareFailed: '无法打开系统分享。',
    paste: '粘贴', file: '选择文件', fileLoading: '正在读取文件…',
    importHelp: '粘贴分享文本，或选择文本文件、二维码图片。', input: '课表分享文本', preview: '预览课表',
    previewTitle: '确认导入', name: '好友课表名称', namePlaceholder: '例如：小林的课表',
    nameHelp: '名称只保存在本机。', save: '保存好友课表', backImport: '返回导入',
    saved: '课表已保存。打开开关即可在教学日历中显示。', readFailed: '无法从所选文件读取课表。',
    invalid: '无法识别此课表分享文本。', size: '课表文本过大，最多支持 128 KiB。',
    duplicate: '这份课表已经导入。', limit: '好友课表已达上限，请先删除一份。',
    changed: '课表已在其他窗口更改，请核对后重试。',
    storage: '无法更新本机的好友课表，请重试。', libraryError: '无法读取本机已保存的好友课表。',
    defaultName: '好友课表', emptyFriends: '还没有保存好友课表。', showCalendar: '在日历中显示',
    view: '查看课表', delete: '删除课表', confirmDelete: '删除这份好友课表？',
    deleteHelp: '这会从本机移除这份好友课表及其日历叠加。', cancel: '取消', removed: '已删除好友课表。',
    backFriends: '返回好友课表', previous: '上周', next: '下周', week: '选择周次', noWeek: '这周没有课程。',
    weeks: '教学周', starts: '第一周周一', count: (count) => `${count} 条排课`, weekNumber: (week) => `第 ${week} 周`,
  },
  en: {
    title: 'Schedule sharing', close: 'Close schedule sharing', export: 'Share', import: 'Import', friends: 'Friends',
    ownTitle: 'Share scope', ownHelp: 'Includes teachers, rooms and class times. Only share with people you trust.',
    picked: (n, total) => `${n} of ${total} selected`, ready: 'Share preview', backPick: 'Edit selection',
    received: 'Import schedule', raw: 'View share text',
    noCourses: 'No regular courses to share.', all: 'Full semester', choose: 'Select courses',
    every: 'Select all', clear: 'Clear', generate: 'Preview share', copy: 'Copy text', copied: 'Schedule text copied.',
    share: 'System share', showQr: 'Show QR code', hideQr: 'Hide QR code', qrLoading: 'Generating QR code…',
    qrAlt: 'Schedule sharing QR code', qrFailed: 'Unable to create a QR code. Copy the text or choose fewer courses.',
    clipboardFailed: 'Clipboard access failed. Copy or paste the text manually.', shareFailed: 'Unable to open system sharing.',
    paste: 'Paste', file: 'Choose file', fileLoading: 'Reading file…',
    importHelp: 'Paste a schedule or choose a text file or QR image.', input: 'Shared schedule text', preview: 'Preview schedule',
    previewTitle: 'Confirm import', name: 'Friend schedule name', namePlaceholder: 'e.g. Lin’s schedule',
    nameHelp: 'The name stays on this device.', save: 'Save friend schedule', backImport: 'Back to import',
    saved: 'Saved. Turn on the switch to show it in your calendar.', readFailed: 'Unable to read a schedule from this file.',
    invalid: 'This text is not a valid shared schedule.', size: 'The schedule text exceeds the 128 KiB limit.',
    duplicate: 'This schedule has already been imported.', limit: 'Friend schedules are full. Delete one first.',
    changed: 'This schedule changed in another window. Review the latest version and try again.',
    storage: 'Unable to update friend schedules on this device. Try again.', libraryError: 'Unable to read saved friend schedules on this device.',
    defaultName: 'Friend schedule', emptyFriends: 'No saved friend schedules yet.', showCalendar: 'Show in calendar',
    view: 'View schedule', delete: 'Delete schedule', confirmDelete: 'Delete this friend schedule?',
    deleteHelp: 'This removes the schedule and its calendar overlay from this device.', cancel: 'Cancel', removed: 'Friend schedule deleted.',
    backFriends: 'Back to friend schedules', previous: 'Previous week', next: 'Next week', week: 'Choose week', noWeek: 'No courses this week.',
    weeks: 'Weeks', starts: 'First Monday', count: (count) => `${count} ${count === 1 ? 'entry' : 'entries'}`,
    weekNumber: (week) => `Week ${week}`,
  },
}

function errorText(error, labels, fallback = labels.invalid) {
  switch (error?.message) {
    case 'invalid': return labels.invalid
    case 'size': return labels.size
    case 'duplicate': return labels.duplicate
    case 'changed': return labels.changed
    case 'limit': return labels.limit
    default: return fallback
  }
}

function weekRanges(weeks) {
  const ranges = []
  for (let i = 0; i < weeks.length; i++) {
    const start = weeks[i]
    while (weeks[i + 1] === weeks[i] + 1) i++
    ranges.push(start === weeks[i] ? String(start) : `${start}–${weeks[i]}`)
  }
  return ranges.join(', ')
}

function CourseRows({ document, labels, dayLabels, week, className = '' }) {
  const rows = useMemo(() => document.courses
    .filter((row) => !week || row.w.includes(week))
    .sort((a, b) => a.d - b.d || a.s - b.s || a.e - b.e), [document, week])
  if (!rows.length) return <p className="wts-share-note">{labels.noWeek}</p>
  return (
    <ul className={`wts-share-rows ${className}`}>
      {rows.map((row, index) => (
        <li key={index} className="wts-share-course">
          <div>
            <strong>{row.n}</strong>
            {row.t || row.r ? <small>{[row.t, row.r].filter(Boolean).join(' · ')}</small> : null}
          </div>
          <span>{dayLabels[row.d - 1]} · {FALLBACK_SLOTS[row.s].start}–{FALLBACK_SLOTS[row.e].end}
            {!week && <small>{labels.weeks} · {weekRanges(row.w)}</small>}
          </span>
        </li>
      ))}
    </ul>
  )
}

function WeekChooser({ week, lastWeek, onChange, labels }) {
  const [expanded, setExpanded] = useState(false)
  const trigger = useRef(null)
  const current = useRef(null)
  const gridId = useId()

  useEffect(() => {
    if (expanded) current.current?.focus()
  }, [expanded])

  function choose(value) {
    onChange(value)
    setExpanded(false)
    trigger.current?.focus()
  }

  return (
    <div className="wts-share-weeks" onKeyDown={(event) => {
      if (expanded && event.key === 'Escape') {
        event.preventDefault()
        event.stopPropagation()
        choose(week)
      }
    }}>
      <div className="wts-share-weekbar">
        <button type="button" className="wts-share-icon" aria-label={labels.previous}
          disabled={week <= 1} onClick={() => onChange(week - 1)}><ChevronLeft size={18} aria-hidden="true" /></button>
        <button type="button" className="wts-share-week" ref={trigger} aria-expanded={expanded}
          aria-controls={gridId} aria-label={`${labels.week} · ${labels.weekNumber(week)}`}
          onClick={() => setExpanded(!expanded)}>
          {labels.weekNumber(week)}<ChevronDown size={15} aria-hidden="true" />
        </button>
        <button type="button" className="wts-share-icon" aria-label={labels.next}
          disabled={week >= lastWeek} onClick={() => onChange(week + 1)}><ChevronRight size={18} aria-hidden="true" /></button>
      </div>
      <div className="wts-share-week-grid" role="group" aria-label={labels.week} id={gridId} hidden={!expanded}>
        {expanded && Array.from({ length: lastWeek }, (_, index) => (
          <button key={index} type="button" aria-pressed={week === index + 1} ref={week === index + 1 ? current : null}
            aria-label={labels.weekNumber(index + 1)} onClick={() => choose(index + 1)}>{index + 1}</button>
        ))}
      </div>
    </div>
  )
}

function CalendarSwitch({ record, labels, onToggle }) {
  return (
    <label className="wts-share-toggle">
      {labels.showCalendar}
      <input className="wts-share-hidden" type="checkbox" role="switch" aria-label={`${labels.showCalendar} · ${record.title}`}
        checked={record.enabled} onChange={event => onToggle(record.id, event.target.checked)} />
      <span aria-hidden="true" />
    </label>
  )
}

function SavedSchedule({ record, labels, dayLabels, week, setWeek, onBack, onDelete, onToggle, titleRef }) {
  const maximumWeek = Math.max(...record.document.courses.map((row) => row.w.at(-1)))
  const first = addDays(record.document.start, (week - 1) * 7)
  const last = addDays(first, 6)
  return (
    <>
      <button type="button" className="wts-share-button wts-share-quiet wts-share-back" onClick={onBack}>
        <ChevronLeft size={16} aria-hidden="true" />{labels.backFriends}
      </button>
      <div className="wts-share-between">
        <h3 className="wts-share-section-title" ref={titleRef} tabIndex={-1}>{record.title}</h3>
        <CalendarSwitch record={record} labels={labels} onToggle={onToggle} />
      </div>
      <div className="wts-share-dates">
        <WeekChooser week={week} lastWeek={maximumWeek} onChange={setWeek} labels={labels} />
        <span dir="ltr">{first} – {last}</span>
      </div>
      <CourseRows document={record.document} labels={labels} dayLabels={dayLabels} week={week} />
      <button type="button" className="wts-share-button wts-share-danger" data-delete-schedule={record.id} onClick={onDelete}>
        <Trash2 size={15} aria-hidden="true" />{labels.delete}
      </button>
    </>
  )
}

export default function ScheduleSharing({ picked, schedule, library, onSave, onClose, language }) {
  const locale = String(language).toLowerCase().startsWith('zh') ? 'zh' : 'en'
  const labels = {...copy[locale], title:uiText(language,'课表分享','Schedule sharing'),
    friends:uiText(language,'好友','Friends'), defaultName:uiText(language,'好友课表','Friend schedule')}
  const dayLabels = weekdays[locale]
  const groups = useMemo(() => exportGroups(schedule), [schedule])
  const records = library?.records ?? []
  const [page, setPage] = useState(() => picked || groups.length ? 'export' : records.length ? 'friends' : 'import')
  const [showRaw, setShowRaw] = useState(false)
  const [selectAll, setSelectAll] = useState(true)
  const [selection, setSelection] = useState(() => new Set())
  const [share, setShare] = useState(() => picked?.preview ? {schedule, ...picked.preview} : null)
  const [showQr, setShowQr] = useState(false)
  const [qr, setQr] = useState(null)
  const [input, setInput] = useState('')
  const [preview, setPreview] = useState(null)
  const [title, setTitle] = useState('')
  const [viewId, setViewId] = useState(null)
  const [week, setWeek] = useState(1)
  const [pendingDelete, setPendingDelete] = useState(null)
  const deleteId = pendingDelete?.id
  const writing = useRef(false)
  const [status, setStatus] = useState(null)
  const [reading, setReading] = useState(false)
  const baseId = useId()
  const dialog = useRef(null)
  const tabs = useRef({})
  const textarea = useRef(null)
  const output = useRef(null)
  const qrPanel = useRef(null)
  const previewTitle = useRef(null)
  const cancelDelete = useRef(null)
  const friendTitle = useRef(null)
  const readVersion = useRef(0)
  const backdropPress = useRef(false)

  const selectedGroups = selectAll ? groups : groups.filter(group => selection.has(group.key))
  const selectedCount = selectedGroups.length
  const sharedText = share && share.schedule === schedule ? share.text : ''
  const shareHeading = useRef(null)
  const panel = useRef(null)
  const scopeButton = useRef(null)
  const currentFriend = records.find((record) => record.id === viewId)
  const deleteFriend = pendingDelete

  useEffect(() => {
    const element = dialog.current
    const trigger = document.activeElement
    element.showModal()
    element.querySelector('[role=tab][aria-selected=true]')?.focus()
    return () => {
      readVersion.current++
      element.close()
      if (trigger instanceof HTMLElement && trigger.isConnected) trigger.focus()
    }
  }, [])

  useEffect(() => {
    if (panel.current) panel.current.scrollTop = 0
    if (sharedText && page === 'export') shareHeading.current?.focus({ preventScroll: true })
  }, [page, sharedText, preview, viewId, deleteId])

  useEffect(() => {
    if (status && panel.current) panel.current.scrollTop = 0
  }, [status])

  useEffect(() => {
    if (showRaw) output.current?.scrollIntoView({ block: 'nearest' })
    const panel = qrPanel.current
    if (!showQr || !qr || !panel) return
    panel.scrollIntoView({ block: 'nearest' })
    if (!qr.image) return
    const fit = () => {
      const size = qrDisplayWidth(qr.modules, panel.clientWidth, window.devicePixelRatio || 1)
      panel.style.setProperty('--qr-width', size + 'px')
    }
    fit()
    const observer = new ResizeObserver(fit)
    observer.observe(panel)
    window.addEventListener('resize', fit)
    return () => {
      observer.disconnect()
      window.removeEventListener('resize', fit)
    }
  }, [showRaw, showQr, qr])

  useEffect(() => {
    if (preview && page === 'import') previewTitle.current?.focus()
  }, [preview, page])

  useEffect(() => {
    if (deleteId) cancelDelete.current?.focus()
  }, [deleteId])

  useEffect(() => {
    if (viewId && page === 'friends' && !deleteId) friendTitle.current?.focus()
  }, [viewId, page, deleteId])

  useEffect(() => {
    if (!showQr || !sharedText || page !== 'export') return
    let active = true
    shareQrImage(sharedText).then(
      (result) => { if (active) setQr(result) },
      () => { if (active) setQr({ failed: true }) },
    )
    return () => { active = false }
  }, [showQr, sharedText, page])

  function notify(message, failed = false) {
    setStatus({ message, failed })
  }

  function changePage(next) {
    if (page === next) return
    readVersion.current++
    setReading(false)
    setShowRaw(false)
    setPage(next)
    setPendingDelete(null)
    setStatus(null)
    setShowQr(false)
    setQr(null)
  }

  function navigateTabs(event) {
    const index = pages.indexOf(page)
    let next
    if (event.key === 'ArrowLeft') next = pages[(index + pages.length - 1) % pages.length]
    else if (event.key === 'ArrowRight') next = pages[(index + 1) % pages.length]
    else if (event.key === 'Home') next = pages[0]
    else if (event.key === 'End') next = pages.at(-1)
    else return
    event.preventDefault()
    changePage(next)
    tabs.current[next]?.focus()
  }

  function resetShare() {
    setStatus(null)
    setShare(null)
    setShowRaw(false)
    setShowQr(false)
    setQr(null)
  }

  function generate() {
    resetShare()
    try {
      const text = encodeShare(schedule, selectAll ? undefined : selection)
      setShare({ schedule, text, document: decodeShare(text) })
    } catch (error) {
      notify(errorText(error, labels), true)
    }
  }

  async function copyShare() {
    try {
      await navigator.clipboard.writeText(sharedText)
      notify(labels.copied)
    } catch {
      if (!output.current) return
      output.current.hidden = false
      setShowRaw(true)
      setShowQr(false)
      output.current.focus()
      output.current.select()
      let copied = false
      try { copied = document.execCommand('copy') } catch { /* The selected text remains available for manual copying. */ }
      notify(copied ? labels.copied : labels.clipboardFailed, !copied)
    }
  }

  async function systemShare() {
    try {
      await navigator.share({ text: sharedText })
    } catch (error) {
      if (error?.name !== 'AbortError') notify(labels.shareFailed, true)
    }
  }

  async function readInput(read, failureLabel) {
    const version = ++readVersion.current
    setReading(true)
    setStatus(null)
    try {
      const text = await read()
      if (version !== readVersion.current) return
      setInput(text.slice(0, MAX_SHARE_BYTES + 1))
      const document = await decodeShareInput(text)
      if (version !== readVersion.current) return
      setPreview(document)
      setTitle('')
    } catch (error) {
      if (version !== readVersion.current) return
      setPreview(null)
      textarea.current?.focus()
      notify(errorText(error, labels, failureLabel), true)
    } finally {
      if (version === readVersion.current) setReading(false)
    }
  }

  function chooseFile(event) {
    const file = event.target.files?.[0]
    event.target.value = ''
    if (!file) return
    const image = file.type.startsWith('image/') || /\.(png|jpe?g|webp)$/i.test(file.name)
    void readInput(() => {
      if (image) return readShareImage(file)
      if (file.size > MAX_SHARE_BYTES) throw new Error('size')
      return file.text()
    }, labels.readFailed)
  }

  async function persist(change) {
    if (writing.current) return false
    writing.current = true
    try {
      await onSave(change)
      setStatus(null)
      return true
    } catch (error) {
      if (error?.message === 'changed') setPendingDelete(null)
      notify(errorText(error, labels, labels.storage), true)
      return false
    } finally {
      writing.current = false
    }
  }

  function toggleRecord(id, enabled) {
    const target = records.find(record => record.id === id)
    if (target) void persist(current => editShared(current, target, enabled))
  }

  async function savePreview() {
    if (library?.error) {
      notify(labels.libraryError, true)
      return
    }
    const name = title.trim() || labels.defaultName
    if (!await persist(current => appendShared(current, preview, name, crypto.randomUUID()))) return
    setPreview(null)
    setViewId(null)
    setInput('')
    setTitle('')
    changePage('friends')
    tabs.current.friends?.focus()
    notify(labels.saved)
  }

  function refocusRecord(attribute, id) {
    requestAnimationFrame(() => {
      const matches = dialog.current?.querySelectorAll(`[${attribute}]`)
      const target = Array.from(matches ?? []).find((element) => element.getAttribute(attribute) === id)
      const restore = target ?? tabs.current.friends
      restore?.focus()
    })
  }

  function requestDelete(id) {
    setStatus(null)
    setPendingDelete(records.find(record => record.id === id))
  }

  function closeDelete() {
    refocusRecord('data-delete-schedule', deleteId)
    setPendingDelete(null)
  }

  async function confirmDelete() {
    if (!pendingDelete || !await persist(current => editShared(current, pendingDelete))) return
    if (viewId === deleteId) setViewId(null)
    setPendingDelete(null)
    tabs.current.friends?.focus()
    notify(labels.removed)
  }

  const allowSystemShare = sharedText.length > 0 && typeof globalThis.navigator?.share === 'function' &&
    (typeof navigator.canShare !== 'function' || navigator.canShare({ text: sharedText }))

  return (
    <dialog ref={dialog} className="wts-share-dialog" aria-labelledby={`${baseId}-title`}
      onCancel={(event) => {
        event.preventDefault()
        event.stopPropagation()
        if (deleteFriend) closeDelete()
        else onClose()
      }}
      onKeyDown={(event) => {
        // Main-window calendar keyboard shortcuts do not apply to this modal.
        if (event.key === 'Escape' || event.key.startsWith('Arrow')) event.stopPropagation()
      }}
      onPointerDown={(event) => { backdropPress.current = event.target === event.currentTarget }}
      onClick={(event) => {
        if (backdropPress.current && event.target === event.currentTarget) onClose()
        backdropPress.current = false
      }}>
      <div className="wts-share-frame">
        <header className="wts-share-header">
          <h2 id={`${baseId}-title`}>{labels.title}</h2>
          <button type="button" className="wts-share-icon" aria-label={labels.close} onClick={onClose}>
            <X size={20} aria-hidden="true" />
          </button>
        </header>
        {!picked && <div className="wts-share-tabs" role="tablist" aria-label={labels.title} onKeyDown={navigateTabs}>
          {pages.map((name) => (
            <button key={name} type="button" role="tab" id={`${baseId}-tab-${name}`} data-page={name}
              ref={(element) => { tabs.current[name] = element }}
              aria-controls={`${baseId}-panel`} aria-selected={page === name} tabIndex={page === name ? 0 : -1}
              onClick={() => changePage(name)}>{labels[name]}</button>
          ))}
        </div>}
        <div className="wts-share-body" ref={panel} role={picked ? 'region' : 'tabpanel'} id={`${baseId}-panel`}
          aria-labelledby={picked ? `${baseId}-title` : `${baseId}-tab-${page}`}>
          {picked?.error && <p className="wts-share-status" role="alert">{errorText(picked.error, labels)}</p>}
          {status ? <p className="wts-share-status" role={status.failed ? 'alert' : 'status'}>{status.message}</p> : null}
          {page === 'export' && !picked?.error && (sharedText ? (
            <>
              <button type="button" className="wts-share-button wts-share-quiet wts-share-back" onClick={() => {
                if (picked) return onClose()
                resetShare()
                requestAnimationFrame(() => scopeButton.current?.focus())
              }}><ChevronLeft size={16} aria-hidden="true" />{labels.backPick}</button>
              <div className="wts-share-between">
                <h3 className="wts-share-section-title" tabIndex={-1} ref={shareHeading}>{share.document ? labels.ready : uiText(language,'已选日程','Selected events') + uiText(language,'（北京时间）',' (Beijing time)')}</h3>
                {share.document && <span className="wts-share-count">{labels.count(share.document.courses.length)}</span>}
              </div>
              {share.document ? <>
                <CourseRows document={share.document} labels={labels} dayLabels={dayLabels} className="wts-share-preview" />
                <p className="wts-share-note">{labels.ownHelp}</p>
              </> : <p className="wts-share-agenda" dir="auto">{sharedText}</p>}
              <div className="wts-share-actions">
                <button type="button" className="wts-share-button wts-share-primary" onClick={copyShare}>
                  <Copy size={16} aria-hidden="true" />{labels.copy}
                </button>
                {allowSystemShare ? <button type="button" className="wts-share-button" onClick={systemShare}>
                  <Share2 size={16} aria-hidden="true" />{labels.share}</button> : null}
                {share.document && <button type="button" className="wts-share-button" aria-expanded={showQr} onClick={() => {
                  setQr(null)
                  setShowQr(!showQr)
                  setShowRaw(false)
                }}><QrCode size={16} aria-hidden="true" />{showQr ? labels.hideQr : labels.showQr}</button>}
              </div>
              {showQr ? qr?.image ? (
                <div ref={qrPanel} className="wts-share-qr"><img src={qr.image} width={qr.modules} height={qr.modules} alt={labels.qrAlt} /></div>
              ) : <p ref={qrPanel} className="wts-share-note" role="status">{qr?.failed ? labels.qrFailed : labels.qrLoading}</p> : null}
              {share.document && <button type="button" className="wts-share-button wts-share-quiet" aria-expanded={showRaw}
                aria-controls={`${baseId}-text`} onClick={() => { setShowRaw(!showRaw); setShowQr(false) }}>
                {labels.raw}<ChevronDown size={15} aria-hidden="true" />
              </button>}
              <textarea className="wts-share-text" ref={output} id={`${baseId}-text`} aria-label={labels.input}
                hidden={!showRaw} readOnly value={sharedText} dir="ltr" />
            </>
          ) : groups.length ? (
            <>
              <div className="wts-share-between">
                <h3 className="wts-share-section-title">{labels.ownTitle}</h3>
                <span className="wts-share-count" aria-live="polite">{labels.picked(selectedCount, groups.length)}</span>
              </div>
              <div className="wts-share-options" role="group" aria-label={labels.ownTitle}>
                {[true, false].map(all => (
                  <button type="button" key={String(all)} aria-pressed={selectAll === all} ref={selectAll === all ? scopeButton : null}
                    onClick={() => { setSelectAll(all); resetShare() }}>
                    {all ? labels.all : labels.choose}
                  </button>
                ))}
              </div>
              {!selectAll && (
                <div className="wts-share-between wts-share-subhead">
                  <span>{labels.count(selectedGroups.reduce((n, group) => n + group.rows.length, 0))}</span>
                  <button type="button" className="wts-share-button wts-share-quiet" onClick={() => {
                    setSelection(new Set(selectedCount === groups.length ? [] : groups.map(group => group.key)))
                    resetShare()
                  }}>{selectedCount === groups.length ? labels.clear : labels.every}</button>
                </div>
              )}
              <div className="wts-share-picker">
                {groups.map((group) => {
                  const selected = selectAll || selection.has(group.key)
                  return (
                    <label className="wts-share-pick" key={group.key}>
                      <input type="checkbox" className="wts-share-hidden" checked={selected} onChange={(event) => {
                        const next = selectAll ? new Set(groups.map(item => item.key)) : new Set(selection)
                        if (event.target.checked) next.add(group.key)
                        else next.delete(group.key)
                        setSelectAll(false)
                        setSelection(next)
                        resetShare()
                      }} />
                      <span className="wts-share-check" aria-hidden="true">{selected && <Check size={14} strokeWidth={3} />}</span>
                      <span className="wts-share-pick-title">
                        <strong>{group.name}</strong>
                        {group.teacher && <small>{group.teacher}</small>}
                      </span>
                      <span className="wts-share-time">{group.rows.length === 1
                        ? dayLabels[group.rows[0].weekday - 1] + ' · ' + FALLBACK_SLOTS[group.rows[0].start_slot]?.start
                        : labels.count(group.rows.length)}</span>
                    </label>
                  )
                })}
              </div>
              <p className="wts-share-note">{labels.ownHelp}</p>
              <button type="button" className="wts-share-button wts-share-primary"
                disabled={!selectedCount} onClick={generate}>{labels.generate}<ChevronRight size={16} aria-hidden="true" /></button>
            </>
          ) : (
            <div className="wts-share-empty">
              <BookOpen size={28} aria-hidden="true" />
              <p>{labels.noCourses}</p>
              <button type="button" className="wts-share-button" onClick={() => {
                changePage('import')
                tabs.current.import?.focus()
              }}>{labels.received}</button>
            </div>
          ))}
          {page === 'import' && (preview ? (
            <>
              <button type="button" className="wts-share-button wts-share-quiet wts-share-back" onClick={() => {
                setPreview(null)
                setStatus(null)
              }}>
                <ChevronLeft size={16} aria-hidden="true" />{labels.backImport}
              </button>
              <h3 className="wts-share-section-title" ref={previewTitle} tabIndex={-1}>{labels.previewTitle}</h3>
              <p className="wts-share-note">{labels.starts} · {preview.start} · {labels.count(preview.courses.length)}</p>
              <CourseRows document={preview} labels={labels} dayLabels={dayLabels} className="wts-share-preview" />
              <form className="wts-share-form" onSubmit={(event) => { event.preventDefault(); savePreview() }}>
                <label>{labels.name}
                  <input maxLength={128} value={title} onChange={(event) => setTitle(event.target.value)}
                    placeholder={labels.namePlaceholder} aria-describedby={`${baseId}-name-note`} />
                </label>
                <p className="wts-share-note" id={`${baseId}-name-note`}>{labels.nameHelp}</p>
                <button type="submit" className="wts-share-button wts-share-primary">{labels.save}</button>
              </form>
            </>
          ) : (
            <form className="wts-share-form" onSubmit={(event) => { event.preventDefault(); void readInput(() => input, labels.invalid) }}>
              <h3 className="wts-share-section-title">{labels.received}</h3>
              <p className="wts-share-note">{labels.importHelp}</p>
              <div className="wts-share-actions">
                <button type="button" className="wts-share-button" disabled={reading}
                  onClick={() => readInput(() => navigator.clipboard.readText(), labels.clipboardFailed)}>
                  <ClipboardPaste size={16} aria-hidden="true" />{labels.paste}
                </button>
                <label className="wts-share-button wts-share-file">
                  <FileUp size={16} aria-hidden="true" />{labels.file}
                  <input type="file" accept=".txt,.wts,text/plain,image/png,image/jpeg,image/webp" disabled={reading} onChange={chooseFile} />
                </label>
              </div>
              {reading ? <p className="wts-share-note" role="status">{labels.fileLoading}</p> : null}
              <textarea className="wts-share-text" ref={textarea} aria-label={labels.input} placeholder="WTS1:… / WTSZ1:… / WTSZ2:…"
                maxLength={MAX_SHARE_BYTES + 1} value={input} onChange={(event) => {
                  readVersion.current++
                  setReading(false)
                  setStatus(null)
                  setInput(event.target.value)
                }} dir="ltr" />
              <button type="submit" className="wts-share-button wts-share-primary" disabled={!input.trim() || reading}>{labels.preview}</button>
            </form>
          ))}
          {page === 'friends' && (
            <>
              {library?.error ? <p className="wts-share-status" role="alert">{labels.libraryError}</p> : null}
              {deleteFriend ? (
                <div className="wts-share-confirm">
                  <h3 className="wts-share-section-title">{labels.confirmDelete}</h3>
                  <strong>{deleteFriend.title}</strong>
                  <p className="wts-share-note">{labels.deleteHelp}</p>
                  <div className="wts-share-actions">
                    <button type="button" className="wts-share-button" ref={cancelDelete} onClick={closeDelete}>{labels.cancel}</button>
                    <button type="button" className="wts-share-button wts-share-danger" onClick={confirmDelete}>{labels.delete}</button>
                  </div>
                </div>
              ) : currentFriend ? (
                <SavedSchedule record={currentFriend} labels={labels} dayLabels={dayLabels} week={week} setWeek={setWeek}
                  titleRef={friendTitle} onToggle={toggleRecord}
                  onBack={() => {
                    refocusRecord('data-view-schedule', viewId)
                    setViewId(null)
                  }}
                  onDelete={() => requestDelete(currentFriend.id)} />
              ) : records.length ? (
                <ul className="wts-share-rows">
                  {records.map((record) => (
                    <li className="wts-share-friend" key={record.id}>
                      <button type="button" className="wts-share-view" data-view-schedule={record.id}
                        aria-label={`${labels.view} · ${record.title}`} onClick={() => {
                          setStatus(null)
                          setWeek(1)
                          setViewId(record.id)
                        }}>
                        <span className="wts-share-avatar"><UserRound size={18} aria-hidden="true" /></span>
                        <span><strong>{record.title}</strong>
                          <small>{record.document.start} · {labels.count(record.document.courses.length)}</small>
                        </span>
                        <ChevronRight size={16} aria-hidden="true" />
                      </button>
                      <div className="wts-share-friend-actions">
                        <CalendarSwitch record={record} labels={labels} onToggle={toggleRecord} />
                        <button type="button" className="wts-share-icon wts-share-danger" aria-label={`${labels.delete} · ${record.title}`}
                          data-delete-schedule={record.id} onClick={() => requestDelete(record.id)}><Trash2 size={16} aria-hidden="true" /></button>
                      </div>
                    </li>
                  ))}
                </ul>
              ) : !library?.error ? (
                <div className="wts-share-empty">
                  <UsersRound size={28} aria-hidden="true" />
                  <p>{labels.emptyFriends}</p>
                  <button type="button" className="wts-share-button" onClick={() => {
                    changePage('import')
                    tabs.current.import?.focus()
                  }}>{labels.received}</button>
                </div>
              ) : null}
            </>
          )}
        </div>
      </div>
    </dialog>
  )
}
