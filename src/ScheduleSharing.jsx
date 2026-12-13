import { useEffect, useId, useMemo, useRef, useState } from 'react'
import { ChevronLeft, ChevronRight, ClipboardPaste, Copy, FileUp, QrCode, Share2, Trash2, X } from 'lucide-react'
import { FALLBACK_SLOTS, addDays } from './planner-domain.js'
import {
  MAX_SHARE_BYTES, appendShared, decodeShare, encodeShare, exportGroups,
} from './schedule-share.js'
import { readShareImage, shareQrImage } from './schedule-qr.js'
import './ScheduleSharing.css'

const pages = ['export', 'import', 'friends']
const weekdays = {
  zh: ['周一', '周二', '周三', '周四', '周五', '周六', '周日'],
  en: ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'],
}

const copy = {
  zh: {
    title: '课表分享', close: '关闭课表分享', export: '导出课表', import: '导入课表', friends: '好友课表',
    ownTitle: '选择要分享的课程', ownHelp: '分享内容为明文。请只发送给你愿意共享课表的人。',
    noCourses: '暂无可分享的普通课程。', all: '全部课程', choose: '选择课程',
    every: '全选', clear: '清空', generate: '生成分享内容', copy: '复制文本', copied: '课表文本已复制。',
    share: '系统分享', showQr: '显示二维码', hideQr: '收起二维码', qrLoading: '正在生成二维码…',
    qrAlt: '课表分享二维码', qrFailed: '无法生成二维码。可以复制文本或减少要分享的课程。',
    clipboardFailed: '无法访问剪贴板。请手动复制或粘贴文本。', shareFailed: '无法打开系统分享。',
    paste: '从剪贴板粘贴', file: '选择文本或二维码图片', fileLoading: '正在读取文件…',
    importHelp: '粘贴分享文本，或从文件读取课表。', input: '课表分享文本', preview: '预览课表',
    previewTitle: '确认导入', name: '好友课表名称', namePlaceholder: '例如：小林的课表',
    nameHelp: '名称只保存在本机。', save: '保存好友课表', backImport: '返回导入',
    saved: '已保存好友课表。可前往「好友课表」开启教学日历叠加。', readFailed: '无法从所选文件读取课表。',
    invalid: '无法识别此课表分享文本。', size: '课表文本过大，最多支持 128 KiB。',
    duplicate: '这份课表已经导入。', limit: '好友课表已达上限，请先删除一份。',
    storage: '无法更新本机的好友课表，请重试。', libraryError: '无法读取本机已保存的好友课表。',
    defaultName: '好友课表', emptyFriends: '还没有保存好友课表。', showCalendar: '在教学日历显示',
    view: '查看课表', delete: '删除课表', confirmDelete: '删除这份好友课表？',
    deleteHelp: '这会从本机移除这份好友课表及其日历叠加。', cancel: '取消', removed: '已删除好友课表。',
    backFriends: '返回好友课表', previous: '上周', next: '下周', week: '选择周次', noWeek: '这周没有课程。',
    starts: '第一周周一', count: (count) => `${count} 条排课`, weekNumber: (week) => `第 ${week} 周`,
  },
  en: {
    title: 'Schedule sharing', close: 'Close schedule sharing', export: 'Export', import: 'Import', friends: 'Friend schedules',
    ownTitle: 'Choose courses to share', ownHelp: 'The share contains plain text. Send it only to people you want to share your schedule with.',
    noCourses: 'No regular courses to share.', all: 'All courses', choose: 'Select courses',
    every: 'Select all', clear: 'Clear', generate: 'Generate share', copy: 'Copy text', copied: 'Schedule text copied.',
    share: 'System share', showQr: 'Show QR code', hideQr: 'Hide QR code', qrLoading: 'Generating QR code…',
    qrAlt: 'Schedule sharing QR code', qrFailed: 'Unable to create a QR code. Copy the text or choose fewer courses.',
    clipboardFailed: 'Clipboard access failed. Copy or paste the text manually.', shareFailed: 'Unable to open system sharing.',
    paste: 'Paste from clipboard', file: 'Choose text or QR image', fileLoading: 'Reading file…',
    importHelp: 'Paste shared text or read a schedule from a file.', input: 'Shared schedule text', preview: 'Preview schedule',
    previewTitle: 'Confirm import', name: 'Friend schedule name', namePlaceholder: 'e.g. Lin’s schedule',
    nameHelp: 'The name stays on this device.', save: 'Save friend schedule', backImport: 'Back to import',
    saved: 'Friend schedule saved. Open Friend schedules to show it in the teaching calendar.', readFailed: 'Unable to read a schedule from this file.',
    invalid: 'This text is not a valid shared schedule.', size: 'The schedule text exceeds the 128 KiB limit.',
    duplicate: 'This schedule has already been imported.', limit: 'Friend schedules are full. Delete one first.',
    storage: 'Unable to update friend schedules on this device. Try again.', libraryError: 'Unable to read saved friend schedules on this device.',
    defaultName: 'Friend schedule', emptyFriends: 'No saved friend schedules yet.', showCalendar: 'Show in teaching calendar',
    view: 'View schedule', delete: 'Delete schedule', confirmDelete: 'Delete this friend schedule?',
    deleteHelp: 'This removes the schedule and its calendar overlay from this device.', cancel: 'Cancel', removed: 'Friend schedule deleted.',
    backFriends: 'Back to friend schedules', previous: 'Previous week', next: 'Next week', week: 'Choose week', noWeek: 'No courses this week.',
    starts: 'First Monday', count: (count) => `${count} ${count === 1 ? 'entry' : 'entries'}`,
    weekNumber: (week) => `Week ${week}`,
  },
}

function errorText(error, labels, fallback = labels.invalid) {
  switch (error?.message) {
    case 'invalid': return labels.invalid
    case 'size': return labels.size
    case 'duplicate': return labels.duplicate
    case 'limit': return labels.limit
    default: return fallback
  }
}

function CourseRows({ document, labels, dayLabels, week, className = '' }) {
  const rows = document.courses.filter((row) => !week || row.w.includes(week))
  if (!rows.length) return <p className="wts-share-note">{labels.noWeek}</p>
  return (
    <ul className={`wts-share-rows ${className}`}>
      {rows.map((row, index) => (
        <li key={index} className="wts-share-course">
          <div>
            <strong>{row.n}</strong>
            {row.t || row.r ? <small>{[row.t, row.r].filter(Boolean).join(' · ')}</small> : null}
          </div>
          <span>{dayLabels[row.d - 1]} · {FALLBACK_SLOTS[row.s].start}–{FALLBACK_SLOTS[row.e].end}</span>
        </li>
      ))}
    </ul>
  )
}

function SavedSchedule({ record, labels, dayLabels, week, setWeek, onBack, onDelete, titleRef }) {
  const maximumWeek = Math.max(...record.document.courses.flatMap((row) => row.w))
  const first = addDays(record.document.start, (week - 1) * 7)
  const last = addDays(first, 6)
  return (
    <>
      <button type="button" className="wts-share-button wts-share-quiet wts-share-back" onClick={onBack}>
        <ChevronLeft size={16} aria-hidden="true" />{labels.backFriends}
      </button>
      <h3 className="wts-share-section-title" ref={titleRef} tabIndex={-1}>{record.title}</h3>
      <div className="wts-share-weekbar">
        <button type="button" className="wts-share-icon" aria-label={labels.previous}
          disabled={week <= 1} onClick={() => setWeek(week - 1)}><ChevronLeft size={18} aria-hidden="true" /></button>
        <select aria-label={labels.week} value={week} onChange={(event) => setWeek(Number(event.target.value))}>
          {Array.from({ length: maximumWeek }, (_, index) => (
            <option key={index} value={index + 1}>{labels.weekNumber(index + 1)}</option>
          ))}
        </select>
        <button type="button" className="wts-share-icon" aria-label={labels.next}
          disabled={week >= maximumWeek} onClick={() => setWeek(week + 1)}><ChevronRight size={18} aria-hidden="true" /></button>
        <span>{first} – {last}</span>
      </div>
      <CourseRows document={record.document} labels={labels} dayLabels={dayLabels} week={week} />
      <button type="button" className="wts-share-button wts-share-danger" data-delete-schedule={record.id} onClick={onDelete}>
        <Trash2 size={15} aria-hidden="true" />{labels.delete}
      </button>
    </>
  )
}

export default function ScheduleSharing({ schedule, library, onSave, onClose, language }) {
  const locale = String(language).toLowerCase().startsWith('zh') ? 'zh' : 'en'
  const labels = copy[locale]
  const dayLabels = weekdays[locale]
  const groups = useMemo(() => exportGroups(schedule), [schedule])
  const records = library?.records ?? []
  const [page, setPage] = useState(() => groups.length ? 'export' : 'import')
  const [selectAll, setSelectAll] = useState(true)
  const [selection, setSelection] = useState(() => new Set())
  const [share, setShare] = useState(null)
  const [showQr, setShowQr] = useState(false)
  const [qr, setQr] = useState(null)
  const [input, setInput] = useState('')
  const [preview, setPreview] = useState(null)
  const [title, setTitle] = useState('')
  const [viewId, setViewId] = useState(null)
  const [week, setWeek] = useState(1)
  const [deleteId, setDeleteId] = useState(null)
  const [status, setStatus] = useState(null)
  const [reading, setReading] = useState(false)
  const baseId = useId()
  const dialog = useRef(null)
  const tabs = useRef({})
  const textarea = useRef(null)
  const output = useRef(null)
  const previewTitle = useRef(null)
  const cancelDelete = useRef(null)
  const friendTitle = useRef(null)
  const readVersion = useRef(0)
  const backdropPress = useRef(false)

  const sharedText = share?.schedule === schedule ? share.text : ''
  const currentFriend = records.find((record) => record.id === viewId)
  const deleteFriend = records.find((record) => record.id === deleteId)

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
      (image) => { if (active) setQr({ image }) },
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
    setPage(next)
    setDeleteId(null)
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
    setShowQr(false)
    setQr(null)
  }

  function generate() {
    resetShare()
    try {
      setShare({ schedule, text: encodeShare(schedule, selectAll ? undefined : selection) })
    } catch (error) {
      notify(errorText(error, labels), true)
    }
  }

  async function copyShare() {
    try {
      await navigator.clipboard.writeText(sharedText)
      notify(labels.copied)
    } catch {
      output.current?.focus()
      output.current?.select()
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

  function previewShare(text) {
    setStatus(null)
    try {
      setPreview(decodeShare(text))
      setTitle('')
    } catch (error) {
      setPreview(null)
      notify(errorText(error, labels), true)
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
      previewShare(text)
    } catch (error) {
      if (version !== readVersion.current) return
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
    const image = file.type.startsWith('image/') || /\.(png|jpe?g|webp|bmp|gif|heic|heif|avif)$/i.test(file.name)
    void readInput(() => {
      if (image) return readShareImage(file)
      if (file.size > MAX_SHARE_BYTES) throw new Error('size')
      return file.text()
    }, labels.readFailed)
  }

  function persist(next) {
    try {
      onSave(next)
      setStatus(null)
      return true
    } catch {
      notify(labels.storage, true)
      return false
    }
  }

  function savePreview() {
    if (library?.error) {
      notify(labels.libraryError, true)
      return
    }
    try {
      const next = appendShared(records, preview, title.trim() || labels.defaultName, crypto.randomUUID())
      if (!persist(next)) return
      setPreview(null)
      setInput('')
      setTitle('')
      changePage('friends')
      tabs.current.friends?.focus()
      notify(labels.saved)
    } catch (error) {
      notify(errorText(error, labels), true)
    }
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
    setDeleteId(id)
  }

  function closeDelete() {
    refocusRecord('data-delete-schedule', deleteId)
    setDeleteId(null)
  }

  function confirmDelete() {
    if (!persist(records.filter((record) => record.id !== deleteId))) return
    if (viewId === deleteId) setViewId(null)
    setDeleteId(null)
    tabs.current.friends?.focus()
    notify(labels.removed)
  }

  const allowSystemShare = sharedText.length > 0 && typeof navigator.share === 'function' &&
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
        <div className="wts-share-tabs" role="tablist" aria-label={labels.title} onKeyDown={navigateTabs}>
          {pages.map((name) => (
            <button key={name} type="button" role="tab" id={`${baseId}-tab-${name}`} data-page={name}
              ref={(element) => { tabs.current[name] = element }}
              aria-controls={`${baseId}-panel`} aria-selected={page === name} tabIndex={page === name ? 0 : -1}
              onClick={() => changePage(name)}>{labels[name]}</button>
          ))}
        </div>
        <div className="wts-share-body" role="tabpanel" id={`${baseId}-panel`} aria-labelledby={`${baseId}-tab-${page}`}>
          {status ? <p className="wts-share-status" role={status.failed ? 'alert' : 'status'}>{status.message}</p> : null}
          {page === 'export' && (
            <>
              <h3 className="wts-share-section-title">{labels.ownTitle}</h3>
              <p className="wts-share-note">{groups.length ? labels.ownHelp : labels.noCourses}</p>
              {groups.length ? (
                <>
                  <div className="wts-share-options">
                    <label><input type="radio" name={`${baseId}-mode`} checked={selectAll} onChange={() => { setSelectAll(true); resetShare() }} />{labels.all}</label>
                    <label><input type="radio" name={`${baseId}-mode`} checked={!selectAll} onChange={() => { setSelectAll(false); resetShare() }} />{labels.choose}</label>
                  </div>
                  {!selectAll ? (
                    <>
                      <div className="wts-share-actions">
                        <button type="button" className="wts-share-button wts-share-quiet"
                          onClick={() => { setSelection(new Set(groups.map((group) => group.key))); resetShare() }}>{labels.every}</button>
                        <button type="button" className="wts-share-button wts-share-quiet"
                          onClick={() => { setSelection(new Set()); resetShare() }}>{labels.clear}</button>
                      </div>
                      <div className="wts-share-picker">
                        {groups.map((group) => (
                          <label className="wts-share-pick" key={group.key}>
                            <input type="checkbox" checked={selection.has(group.key)} onChange={(event) => {
                              const selected = event.target.checked
                              setSelection((previous) => {
                                const next = new Set(previous)
                                if (selected) next.add(group.key)
                                else next.delete(group.key)
                                return next
                              })
                              resetShare()
                            }} />
                            <span><strong>{group.name}</strong>{group.teacher ? <small>{group.teacher}</small> : null}</span>
                          </label>
                        ))}
                      </div>
                    </>
                  ) : null}
                  {!sharedText ? <button type="button" className="wts-share-button wts-share-primary"
                    disabled={!selectAll && !groups.some(({ key }) => selection.has(key))} onClick={generate}>{labels.generate}</button> : null}
                </>
              ) : (
                <button type="button" className="wts-share-button wts-share-primary" onClick={() => {
                  changePage('import')
                  tabs.current.import?.focus()
                }}>{labels.import}</button>
              )}
              {sharedText ? (
                <>
                  <textarea className="wts-share-text" ref={output} aria-label={labels.input} readOnly value={sharedText} dir="ltr" />
                  <div className="wts-share-actions">
                    <button type="button" className="wts-share-button wts-share-primary" onClick={copyShare}><Copy size={16} aria-hidden="true" />{labels.copy}</button>
                    {allowSystemShare ? <button type="button" className="wts-share-button" onClick={systemShare}><Share2 size={16} aria-hidden="true" />{labels.share}</button> : null}
                    <button type="button" className="wts-share-button" aria-expanded={showQr} onClick={() => {
                      setQr(null)
                      setShowQr(!showQr)
                    }}><QrCode size={16} aria-hidden="true" />{showQr ? labels.hideQr : labels.showQr}</button>
                  </div>
                  {showQr ? qr?.image ? (
                    <div className="wts-share-qr"><img src={qr.image} width={216} height={216} alt={labels.qrAlt} /></div>
                  ) : <p className="wts-share-note" role="status">{qr?.failed ? labels.qrFailed : labels.qrLoading}</p> : null}
                </>
              ) : null}
            </>
          )}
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
            <form className="wts-share-form" onSubmit={(event) => { event.preventDefault(); previewShare(input) }}>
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
              <textarea className="wts-share-text" ref={textarea} aria-label={labels.input} placeholder="WTS1:…"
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
                  titleRef={friendTitle}
                  onBack={() => {
                    refocusRecord('data-view-schedule', viewId)
                    setViewId(null)
                  }}
                  onDelete={() => requestDelete(currentFriend.id)} />
              ) : records.length ? (
                <ul className="wts-share-rows">
                  {records.map((record) => (
                    <li className="wts-share-friend" key={record.id}>
                      <div>
                        <strong>{record.title}</strong>
                        <small>{record.document.start} · {labels.count(record.document.courses.length)}</small>
                      </div>
                      <div className="wts-share-friend-actions">
                        <label><input type="checkbox" checked={record.enabled}
                          onChange={(event) => {
                            const enabled = event.target.checked
                            persist(records.map((item) => item.id === record.id ? { ...item, enabled } : item))
                          }} />{labels.showCalendar}</label>
                        <button type="button" className="wts-share-button wts-share-quiet" data-view-schedule={record.id} onClick={() => {
                          setWeek(1)
                          setViewId(record.id)
                        }}>{labels.view}<ChevronRight size={15} aria-hidden="true" /></button>
                        <button type="button" className="wts-share-icon wts-share-danger" aria-label={`${labels.delete} · ${record.title}`}
                          data-delete-schedule={record.id} onClick={() => requestDelete(record.id)}><Trash2 size={16} aria-hidden="true" /></button>
                      </div>
                    </li>
                  ))}
                </ul>
              ) : !library?.error ? (
                <>
                  <p className="wts-share-note">{labels.emptyFriends}</p>
                  <button type="button" className="wts-share-button wts-share-primary" onClick={() => {
                    changePage('import')
                    tabs.current.import?.focus()
                  }}>{labels.import}</button>
                </>
              ) : null}
            </>
          )}
        </div>
      </div>
    </dialog>
  )
}
