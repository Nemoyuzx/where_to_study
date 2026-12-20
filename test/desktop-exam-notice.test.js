import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import { fileURLToPath } from 'node:url'
import test from 'node:test'
import { runInNewContext } from 'node:vm'
import { buildSync } from 'esbuild'
import { examRow, filterExamRows } from '../src/query-domain.js'
import { createElement } from 'react'
import { renderToStaticMarkup } from 'react-dom/server'

const read = path => readFileSync(new URL(path, import.meta.url), 'utf8')
const schedule = JSON.parse(read('../contracts/v1/fixtures/schedule-exams.synthetic.json'))
const module = { exports: {} }
const compiled = buildSync({
  entryPoints: [fileURLToPath(new URL('../src/PrivateQueriesPanel.jsx', import.meta.url))],
  bundle: true, write: false, platform: 'node', format: 'cjs', jsx: 'automatic', packages: 'external',
}).outputFiles[0].text
runInNewContext(compiled, { module, exports: module.exports, require: createRequire(import.meta.url) })
const PrivateQueriesPanel = module.exports.default
const render = props => renderToStaticMarkup(createElement(PrivateQueriesPanel, {
  kind: 'exams', enabled: true, language: 'zh-Hans', hasAccount: true,
  examSnapshot: schedule.exam_schedule, scheduleTermId: schedule.term_id, ...props,
}))

test('desktop examinations show missing times per record without a summary notice', () => {
  const html = render()
  assert.match(html, /2026-09-14 · 无时间/)
  assert.match(html, /<p>无时间<\/p>/)
  assert.doesNotMatch(html, /日期待定 · 无时间/)
  assert.doesNotMatch(html, /考试日期或时间待定，请以学校实际安排为准。|exam-sync-notice/)
  assert.match(html, /具体时间待公布（合成示例）/)
  assert.match(html, /日期与时间待公布（合成示例）/)
  assert.equal(html.match(/2026-09-14/g)?.length, 1)
  assert.match(html, /08:30–10:07/)
  assert.doesNotMatch(render({ enabled: false }), /exam-sync-notice/)
  assert.doesNotMatch(render({ kind: 'assignments' }), /exam-sync-notice/)
  assert.doesNotMatch(render({ hasAccount: false }), /exam-sync-notice/)
  assert.doesNotMatch(render({ examSnapshot: { ...schedule.exam_schedule, items: [schedule.exam_schedule.items[0]] } }), /exam-sync-notice/)
  assert.doesNotMatch(read('../src/App.jsx'), /className="exam-sync-notice"/)
})

test('empty time placeholders are omitted while actual dates and school notes remain', () => {
  for (const time_text of ['~', '时间待定', '2026-09-14 ~', '2026-09-14 时间待定']) {
    const exam = { id: 'placeholder', name: '考试甲', date: '2026-09-14', start_time: '', end_time: '', time_text }
    const examSnapshot = { ...schedule.exam_schedule, items: [exam] }
    const html = render({ examSnapshot })
    assert.match(html, /2026-09-14 · 无时间/)
    assert.doesNotMatch(html, /时间待定|~/)
    const en = render({ examSnapshot, language: 'en' })
    assert.match(en, /2026-09-14 · No time/)
  }
})

test('only a valid time with a missing date needs the pending date label', () => {
  const exam = { id: 'time-only', name: '考试乙', date: '', start_time: '09:30', end_time: '11:00' }
  assert.match(render({ examSnapshot: { ...schedule.exam_schedule, items: [exam] } }), /日期待定 · 09:30–11:00/)
})

test('stale, failed, and mismatched exam snapshots retain their warnings in the examination panel', () => {
  assert.match(render({ examSnapshot: { ...schedule.exam_schedule, status: 'stale' } }), /正在显示此前缓存的考试安排/)
  const failed = { ...schedule.exam_schedule, status: 'failed', items: [] }
  assert.match(render({ examSnapshot: failed }), /考试同步失败/)
  assert.match(render({ examSnapshot: failed, scheduleTermId: '2025-2026-1' }), /考试学期与手动课表学期不一致/)
})

test('exam notes retain instructions but do not repeat the displayed date, range or missing-time label', () => {
  const card = (time_text, date = '2026-12-21', start_time = '', end_time = '') => {
    const item = { id: 'legacy', name: '考试甲', date, start_time, end_time, time_text }
    return render({ examSnapshot: { ...schedule.exam_schedule, items: [item] } })
  }
  const cached = card('2026-12-21 时间待定 · 另行通知，请于2026-12-23查看')
  assert.match(cached, /2026-12-21 · 无时间<\/p><p>另行通知，请于2026-12-23查看<\/p>/)
  assert.equal(cached.match(/2026-12-21/g)?.length, 1)
  assert.doesNotMatch(cached, /时间待定/)
  const timed = card('2026-12-21 08:30-10:00 · 提前十分钟入场', '2026-12-21', '08:30', '10:00')
  assert.match(timed, /08:30–10:00<\/p><p>提前十分钟入场<\/p>/)
  assert.equal(timed.match(/08:30/g)?.length, 1)
  for (const raw of ['2026/12/21 8:30～10:00', '2026年12月21日 08:30-10:00', '2026-12-21T08:30-10:00']) {
    const repeated = card(raw + ' · 时间待定 · 另行通知', '2026-12-21', '08:30', '10:00')
    assert.match(repeated, /2026-12-21 · 08:30–10:00<\/p><p>另行通知<\/p>/)
    assert.doesNotMatch(repeated, /时间待定/)
  }
  assert.match(card('2026-12-23 08:30-10:00', '2026-12-21', '08:30', '10:00'), /2026-12-23 08:30-10:00/)
  assert.equal(card('08:30-10:00', '', '08:30', '10:00').match(/08:30/g)?.length, 1)
  assert.match(card('2026-12-23 另行通知'), /2026-12-23 另行通知/)
  assert.match(card('08:30-10:00'), /无时间<\/p><p>08:30-10:00/)
  assert.match(card('时间待定为下午，请留意'), /时间待定为下午，请留意/)
})

test('exam search uses the same localized date, time, seat and notes as the cards', () => {
  const exams = [
    { name: 'A', date: '2026-12-21', start_time: '', end_time: '', time_text: '~', seat: '12' },
    { name: 'B', date: '2026-12-21', start_time: '09:30', end_time: '11:00', time_text: '提前入场' },
  ]
  const zh = exams.map(item => examRow(item, 'zh-Hans'))
  const en = exams.map(item => examRow(item, 'en'))
  assert.deepEqual(filterExamRows(zh, '无时间'), [zh[0]])
  assert.deepEqual(filterExamRows(en, '  NO TIME '), [en[0]])
  assert.deepEqual(filterExamRows(en, 'Seat 12'), [en[0]])
  assert.deepEqual(filterExamRows(zh, '09:30'), [zh[1]])
  assert.deepEqual(filterExamRows(en, '提前入场'), [en[1]])
  assert.deepEqual(filterExamRows(en, '2026-12-21'), en)
  assert.equal(exams[0].time_text, '~')
})
