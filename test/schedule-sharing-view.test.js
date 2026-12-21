import assert from 'node:assert/strict'
import { createRequire } from 'node:module'
import { fileURLToPath } from 'node:url'
import test from 'node:test'
import { runInNewContext } from 'node:vm'
import { buildSync } from 'esbuild'
import { createElement } from 'react'
import { renderToStaticMarkup } from 'react-dom/server'

const compiled = buildSync({
  entryPoints: [fileURLToPath(new URL('../src/ScheduleSharing.jsx', import.meta.url))],
  bundle: true, write: false, platform: 'node', format: 'cjs', jsx: 'automatic',
  loader: { '.css': 'empty' }, packages: 'external',
}).outputFiles[0].text
const module = { exports: {} }
runInNewContext(compiled, { module, exports: module.exports, require: createRequire(import.meta.url), TextEncoder })
const view = (schedule, records = [], language = 'zh-Hans') => renderToStaticMarkup(
  createElement(module.exports.default, { schedule, library: { records }, language }),
)

test('share panel groups ordinary classes, preserves the selected scope and hides all transport text until preview', () => {
  const math = { name: '数学', teacher: '张老师', weekday: 1, start_slot: 0, end_slot: 1, week_numbers: [1] }
  const markup = view({ courses: [math, { ...math, weekday: 3 }, { ...math, event_kind: 'exam', name: '考试' }] })
  assert.equal(markup.match(/role="tab"/g)?.length, 3)
  assert.match(markup, /aria-selected="true"[^>]*>分享</)
  assert.match(markup, /已选 1 \/ 1 门/)
  assert.match(markup, /2 条排课/)
  assert.equal(markup.match(/type="checkbox"/g)?.length, 1)
  assert.doesNotMatch(markup, /考试|WTS1:|<select|type="radio"/)
})

test('without personal classes the panel presents import or the saved library, with a labeled calendar switch', () => {
  const empty = view(null, [], 'en')
  assert.match(empty, /aria-selected="true"[^>]*>Import</)
  assert.match(empty, /image\/png,image\/jpeg,image\/webp/)
  assert.match(empty, /disabled="">Preview schedule/)
  const friends = view(null, [
    { id: 'a', title: 'A & B', enabled: false, document: { start: '2026-12-14', courses: [] } },
  ])
  assert.match(friends, /aria-selected="true"[^>]*>好友</)
  assert.match(friends, /role="switch" aria-label="在日历中显示 · A &amp; B"/)
  assert.doesNotMatch(friends, /checked=""|<select/)
})

test('mixed events render their text for confirmation without import, schedule code or QR actions', () => {
  const text = '2026-09-07 · 20:00 · Exam · Calculus'
  const markup = renderToStaticMarkup(createElement(module.exports.default, {
    schedule:null, picked:{preview:{text}}, library:{records:[]}, language:'en',
  }))
  assert.match(markup,/Selected events/)
  assert.ok(markup.includes(text))
  assert.match(markup,/Copy text/)
  assert.doesNotMatch(markup,/Show QR|WTS1:|role="tab"|Import schedule/)
})
