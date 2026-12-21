import assert from 'node:assert/strict'
import test from 'node:test'
import { calendarItem, calendarOptions, calendarShare } from '../src/calendar-selection.js'
import { FALLBACK_SLOTS } from '../src/planner-domain.js'
import { decodeShare } from '../src/schedule-share.js'
import { decodeShareInput, qrPayload } from '../src/schedule-qr.js'

const monday = '2026-09-07'
const t = value => value
const course = {name:'数学', id:'local', weekday:1, week_numbers:[1, 2, 3], start_slot:0,
  end_slot:1, teacher:'张老师', room:'教1', account:'private', assignment:'internal'}
const exam = {name:'数学期末', id:'examId', event_date:monday, event_kind:'exam',
  room:'考场', section_text:'座号01', start_time:'9:50', end_time:'11:25'}
const work = {id:'abc', course_id:'c1', course_name:'课程名称', title:'习题',
  deadline:'2026-09-06T18:00:00Z', status:'未交', url:'https://example.org/private'}
const custom = {source_type:'custom', name:'活动', id:'job', primary_deadline:monday+'T20:00:00+08:00'}
const project = (entry, date=monday) => calendarItem(entry, date, monday, FALLBACK_SLOTS)

test('individual classes retain only the selected occurrences through text and QR round trips', async () => {
  const first = project({course})
  const last = project({course}, '2026-09-21')
  assert.notEqual(first.key, last.key)
  const {text, document} = calendarShare([last, first], monday, t)
  assert.deepEqual(decodeShare(text).courses.map(r => r.w), [[1],[3]])
  assert.deepEqual(await decodeShareInput(await qrPayload(text)), document)
  assert.doesNotMatch(text, /local|private|internal|assignment|account/)
  assert.throws(() => calendarShare([], monday, t))
})

test('unrelated sources, invalid dates and missing teaching weeks cannot enter selection', () => {
  for (const change of [{sharedId:'x'}, {sharedOwner:'friend'}, {event_kind:'friend'},
    {weekday:2}, {week_numbers:[3]}, {start_slot:-1}, {end_slot:14}, {event_date:monday}]) {
    assert.equal(project({course:{...course,...change}}), null)
  }
  assert.equal(project({course},'2026-02-30'), null)
  assert.equal(project({course:exam},'2026-09-08'), null)
  assert.equal(project({deadlineItem:{...custom,source_type:'school_notice'}}), null)
  assert.equal(project({assignmentItem:work},'2026-09-06'), null)
  assert.equal(project({assignmentItem:{...work, source:'qmplus',deadline:monday+' 11:00:00'}}), null)
  assert.equal(project({type:'holiday'}), null)
})

test('mixed selections are sorted, deduplicated by occurrence, and share only date, time, type and title', () => {
  const entries = [{course:exam}, {course}, {assignmentItem:work}, {assignmentItem:{...work,source:'ucloud'}},
    {deadlineItem:custom}, {deadlineItem:{...custom,primary_deadline:monday+'T10:00:00+08:00'}},
    {assignmentItem:{...work,kind:'quiz',source:'qmplus',title:'测验',deadline:monday+'T18:00:00+08:00'}}]
  const selected = calendarOptions(entries, monday, monday, FALLBACK_SLOTS)
  assert.equal(selected.length,6)
  const result = calendarShare(selected.reverse(), monday, t)
  assert.deepEqual(result, {text:[
    '2026-09-07 · 02:00 · 课程作业 · 习题',
    '2026-09-07 · 08:00-09:35 · 课程 · 数学',
    '2026-09-07 · 9:50-11:25 · 考试 · 数学期末',
    '2026-09-07 · 10:00 · 自定义日程 · 活动',
    '2026-09-07 · 18:00 · 课程作业 · 测验',
    '2026-09-07 · 20:00 · 自定义日程 · 活动',
  ].join('\n')})
})

test('untimed exam and text-only events do not leak ancillary fields or create extra lines', () => {
  const noTime = project({course:{...exam,start_time:'',end_time:'',time_range:'备注'}})
  const item = project({deadlineItem:{...custom,name:'研讨会\u202e\nhttps://example.org/a mailto:a@example.com tel:123'}})
  assert.equal(calendarShare([item,noTime],monday,t).text,
    '2026-09-07 · 无时间 · 考试 · 数学期末\n2026-09-07 · 20:00 · 自定义日程 · 研讨会')
})

test('custom items follow their source day in the grid but export the whole Beijing instant', () => {
  const utc={...custom,primary_deadline:'2026-09-06T17:30:00Z'}
  const event=project({deadlineItem:utc},'2026-09-06')
  assert.equal(calendarShare([event],monday,t).text,'2026-09-07 · 01:30 · 自定义日程 · 活动')
  const another=project({deadlineItem:{...utc,source_name:'another feed'}},'2026-09-06')
  assert.notEqual(event.key,another.key)
})
