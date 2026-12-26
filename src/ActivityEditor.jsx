import { useState } from 'react'
import { CalendarDays, Clock3, MapPin, Trash2 } from 'lucide-react'
import { ACTIVITY_LIMITS, validateActivity } from './personal-activities.js'

export default function ActivityEditor({ date, original, t, onSubmit, onClose, Dialog }) {
  const [fields, setFields] = useState(() => ({
    title: original?.title || '', date, location: original?.location || '', notes: original?.notes || '',
    start: original?.start || '09:00', end: original?.end || '10:00',
  }))
  const [allDay, setAllDay] = useState(original?.start === '')
  const [confirming, setConfirming] = useState(false)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')
  function input(key) {
    return {
      value: fields[key],
      onChange: event => {
        setFields({ ...fields, [key]: event.target.value })
        setError('')
      },
    }
  }
  async function commit(event) {
    event.preventDefault()
    if (busy || confirming) return
    if (!allDay && (!fields.start || !fields.end)) return setError('请检查活动时间')
    const draft = allDay ? { ...fields, start: '', end: '' } : fields
    const issue = validateActivity(draft)
    if (issue) return setError(issue)
    await save(draft)
  }
  async function save(draft) {
    setBusy(true)
    try {
      await onSubmit(original, draft)
    } catch {
      setError(draft ? '活动保存失败' : '活动删除失败')
      setBusy(false)
    }
  }
  function cancel() {
    if (!confirming) return onClose()
    setConfirming(false)
    setError('')
  }
  const title = confirming ? '删除此活动？' : original ? '编辑活动' : '添加活动'
  return <Dialog title={t(title)} closeLabel={t('取消')} onClose={cancel} busy={busy} t={t}>
    {confirming ? <div className="activity-confirm">
      <strong>{original.title}</strong>
      <p>{original.date} · {original.start ? original.start + '–' + original.end : t('全天')}</p>
      {error && <p role="alert" className="course-edit-error">{t(error)}</p>}
      <div className="course-edit-actions">
        <button type="button" disabled={busy} onClick={cancel}>{t('取消')}</button>
        <button type="button" disabled={busy} className="danger" onClick={() => save(null)}>{t('确认删除')}</button>
      </div>
    </div> : <form className="activity-editor" onSubmit={commit} noValidate autoComplete="off">
      <fieldset disabled={busy}>
        <label><span>{t('活动名称')}{Array.from(fields.title).length > ACTIVITY_LIMITS.title &&
            <small>{Array.from(fields.title).length} / {ACTIVITY_LIMITS.title}</small>}</span>
          <input name="title" aria-label={t('活动名称')} required {...input('title')} placeholder={t('请输入活动名称')} />
        </label>
        <div className="activity-editor-grid">
          <label><span><CalendarDays size={15} aria-hidden="true"/>{t('日期')}</span>
            <input name="date" type="date" min="2000-01-01" max="2099-12-31" required {...input('date')} />
          </label>
          <div className="activity-all-day">
            <span id="personal-all-day">{t('全天')}</span>
            <button type="button" role="switch" aria-checked={allDay} className="settings-switch"
              aria-labelledby="personal-all-day" dir="ltr" onClick={() => { setAllDay(!allDay);setError('') }}>
              <span aria-hidden="true" />
            </button>
          </div>
        </div>
        {!allDay && <div className="activity-editor-grid">
          <label><span><Clock3 size={15} aria-hidden="true"/>{t('开始时间')}</span>
            <input name="start" type="time" required {...input('start')} />
          </label>
          <label><span><Clock3 size={15} aria-hidden="true"/>{t('结束时间')}</span>
            <input name="end" type="time" required {...input('end')} />
          </label>
        </div>}
        <label><span><MapPin size={15} aria-hidden="true" />{t('地点')}{Array.from(fields.location).length > ACTIVITY_LIMITS.location &&
          <small>{Array.from(fields.location).length} / {ACTIVITY_LIMITS.location}</small>}</span>
          <input name="location" aria-label={t('地点')} {...input('location')} />
        </label>
        <label><span>{t('备注')}<small>{Array.from(fields.notes).length} / {ACTIVITY_LIMITS.notes}</small></span>
          <textarea name="notes" aria-label={t('备注')} rows={3} {...input('notes')} />
        </label>
        <small>{[!allDay && t('北京时间'), t('仅保存在本机')].filter(Boolean).join(' · ')}</small>
        {error && <p role="alert" className="course-edit-error">{t(error)}</p>}
        <div className="course-edit-actions">
          {original && <button type="button" className="danger" onClick={() => { setConfirming(true);setError('') }}>
            <Trash2 size={15} aria-hidden="true"/>{t('删除活动')}
          </button>}
          <button type="button" onClick={cancel}>{t('取消')}</button>
          <button type="submit" className="activity-save">{t('保存')}</button>
        </div>
      </fieldset>
    </form>}
  </Dialog>
}
