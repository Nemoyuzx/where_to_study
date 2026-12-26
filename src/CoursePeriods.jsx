import { useLayoutEffect, useRef } from 'react'
import { coursePeriodEnds, periodMarkerLayout } from './planner-domain.js'
import { uiFormat, uiText } from './ui-text.js'

export function CoursePeriodDetails({ course, slots, language }) {
  const periods = coursePeriodEnds(course, slots)
  if (!periods.length) return null
  const label = uiText(language, '每节下课时间')
  return (
    <section className="course-period-details" aria-label={label}>
      <h4>{label}</h4>
      <dl>
        {periods.map(period => (
          <div key={period.index}>
            <dt>{uiFormat(language, '第 %1$s 节', [period.label])}</dt>
            <dd><time dir="ltr">{period.end}</time></dd>
          </div>
        ))}
      </dl>
    </section>
  )
}

// Keep the exact time ticks in the course's coordinate system. Measure the
// rendered range, since its line count depends on the lane width and font.
export function CoursePeriodMarks({ periods, start, end, deadlines = [] }) {
  const layer = useRef(null)
  useLayoutEffect(() => {
    const root = layer.current
    const card = root.parentElement
    const range = card.querySelector('.course-block-time')
    const place = card.querySelector('.course-block-place')
    const title = card.querySelector('strong')
    const measure = () => {
      const blocked = []
      if (deadlines.length) {
        const origin = card.getBoundingClientRect().top
        for (const badge of card.closest('.time-day-lane').querySelectorAll('.time-deadline-badge')) {
          const rect = badge.getBoundingClientRect()
          if (rect.bottom > origin && rect.top < origin + card.clientHeight) {
            blocked.push({top: rect.top - origin, bottom: rect.bottom - origin})
          }
        }
      }
      const layout = periodMarkerLayout(periods, start, end, card.clientWidth, card.clientHeight,
        range.offsetTop + range.offsetHeight, blocked)
      const line = parseFloat(getComputedStyle(place).lineHeight) || 14
      const lines = Math.floor((layout.placeHeight + 2) / (line + 2))
      for (const [i, tick] of Array.from(root.children).entries()) {
        const mark = layout.marks[i]
        tick.style.setProperty('--period-shift', mark.offset + 'px')
        tick.dataset.mode = mark.mode
      }
      place.style.setProperty('--period-top', layout.placeTop + 'px')
      place.style.setProperty('--period-space', Math.max(0, lines * (line + 2) - 2) + 'px')
    }
    measure()
    if (typeof ResizeObserver === 'undefined') return
    const observer = new ResizeObserver(measure)
    for (const element of [card, title, range]) observer.observe(element)
    return () => observer.disconnect()
  }, [periods, start, end, deadlines])
  return (
    <span ref={layer} className="course-period-marks" aria-hidden="true">
      {periods.slice(0, -1).map(period => (
        <span key={period.index} className="course-period-mark"
          style={{top: (period.minute - start) / (end - start) * 100 + '%'}}>
          <time dir="ltr">{period.end}</time>
        </span>
      ))}
    </span>
  )
}
