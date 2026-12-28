import { useLayoutEffect, useRef, useState } from 'react'
import { coursePeriodEnds, timelineAxisLayout } from './planner-domain.js'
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
            <dd>
              <time dir="ltr">{period.end}</time>
              {period.breakMinutes != null && (
                <span className="course-period-break">
                  {uiText(language, '课间')} {uiFormat(language, '%d 分钟', [period.breakMinutes])}
                </span>
              )}
            </dd>
          </div>
        ))}
      </dl>
    </section>
  )
}

function clockText(minute) {
  return `${String(Math.floor(minute / 60)).padStart(2, '0')}:${String(minute % 60).padStart(2, '0')}`
}

export function CalendarTimeAxis({ start, end, breakMinutes, currentMinute, language, style }) {
  const axis = useRef(null)
  const label = useRef(null)
  const clock = useRef(null)
  const [size, setSize] = useState(null)
  useLayoutEffect(() => {
    const measure = () => {
      const height = axis.current.clientHeight
      const labelHeight = label.current.offsetHeight
      const clockHeight = clock.current.offsetHeight
      setSize(previous => previous?.height === height && previous.labelHeight === labelHeight
        && previous.clockHeight === clockHeight ? previous : { height, labelHeight, clockHeight })
    }
    measure()
    if (typeof ResizeObserver === 'undefined') return
    const observer = new ResizeObserver(measure)
    for (const element of [axis.current, label.current, clock.current]) observer.observe(element)
    return () => observer.disconnect()
  }, [])
  const layout = size?.height ? timelineAxisLayout({ start, end, breakMinutes, currentMinute, ...size }) : null
  const breakLabel = uiText(language, '课间')
  const currentLabel = uiText(language, '当前时间')
  return (
    <div ref={axis} className="time-labels" style={style}>
      <span ref={label} className="time-axis-label time-axis-measure" aria-hidden="true">00:00</span>
      <span ref={clock} className="time-axis-clock time-axis-measure" aria-hidden="true">00:00</span>
      {layout?.hours.map(({ minute, tick, center }) => (
        <div key={minute}>
          <i className="time-axis-hour-line" style={{ top: tick }} aria-hidden="true" />
          {center != null && <time className="time-axis-label" style={{ top: center }} dir="ltr">{clockText(minute)}</time>}
        </div>
      ))}
      {layout?.breaks.map(({ minute, tick, center }) => (
        <div key={minute}>
          <i className="time-axis-break-tick" style={{ top: tick }} aria-hidden="true" />
          {center != null && center !== tick && (
            <i className="time-axis-break-leader" style={{ top: Math.min(tick, center), height: Math.abs(center - tick) }} aria-hidden="true" />
          )}
          {center != null && (
            <time className="time-axis-label time-axis-break" style={{ top: center }} dir="ltr"
              aria-label={`${breakLabel} ${clockText(minute)}`}>{clockText(minute)}</time>
          )}
        </div>
      ))}
      {layout?.clockCenter != null && (
        <time className="time-axis-clock" style={{ top: layout.clockCenter }} dir="ltr"
          aria-label={[currentLabel, clockText(currentMinute), breakMinutes.includes(currentMinute) && breakLabel].filter(Boolean).join(' · ')}>
          {clockText(currentMinute)}
        </time>
      )}
    </div>
  )
}

// Keep dashes at the actual bell. Where one crosses wrapped course text,
// shorten it to the space after the text or leave a short tick at the edge.
export function CoursePeriodMarks({ minutes, timelineStart, timelineMinutes, deadlines }) {
  const layer = useRef(null)
  useLayoutEffect(() => {
    const root = layer.current
    const card = root.parentElement
    const lane = card.closest('.time-day-lane')
    const title = card.querySelector('strong')
    const range = card.querySelector('.course-block-time')
    const place = card.querySelector('.course-block-place')
    const measure = () => {
      const origin = root.getBoundingClientRect()
      const laneTop = lane.getBoundingClientRect().top
      place.style.removeProperty('--period-place-shift')
      place.style.removeProperty('--period-place-height')
      if (deadlines) {
        const naturalTop = place.offsetTop
        const badges = Array.from(lane.querySelectorAll('.time-deadline-badge'), badge => badge.getBoundingClientRect())
          .filter(rect => rect.bottom > origin.top && rect.top < origin.bottom
            && rect.left < origin.right && rect.right > origin.left)
        const placeHeight = place.scrollHeight
        let top = naturalTop
        let best = { top, height: 0 }
        for (const rect of [...badges, { top: origin.bottom, bottom: origin.bottom }]) {
          const height = rect.top - origin.top - top - 2
          if (height > best.height) best = { top, height }
          if (height >= placeHeight) break
          top = Math.max(top, rect.bottom - origin.top + 2)
        }
        if (badges.length) {
          place.style.setProperty('--period-place-shift', `${best.top - naturalTop}px`)
          place.style.setProperty('--period-place-height', `${best.height}px`)
        }
      }
      const textRange = document.createRange()
      const text = [title, range, place].flatMap(element => {
        const walker = document.createTreeWalker(element, NodeFilter.SHOW_TEXT)
        const rects = []
        for (let node = walker.nextNode(); node; node = walker.nextNode()) {
          textRange.selectNodeContents(node)
          rects.push(...Array.from(textRange.getClientRects()))
        }
        return rects
      })
      for (const [index, tick] of Array.from(root.children).entries()) {
        const y = laneTop + (minutes[index] - timelineStart) / timelineMinutes * lane.clientHeight
        const edge = text.reduce((right, box) => (
          box.top - 2 <= y && box.bottom + 2 >= y ? Math.max(right, box.right - origin.left + 2) : right
        ), 0)
        tick.style.top = `${y - origin.top}px`
        tick.style.setProperty('--period-line-start', `${edge}px`)
      }
    }
    measure()
    if (typeof ResizeObserver === 'undefined') return
    const observer = new ResizeObserver(measure)
    for (const element of [lane, card, title, range]) observer.observe(element)
    return () => observer.disconnect()
  }, [minutes, timelineStart, timelineMinutes, deadlines])
  return (
    <span ref={layer} className="course-period-marks" aria-hidden="true">
      {minutes.map(minute => <span key={minute} className="course-period-mark" />)}
    </span>
  )
}
