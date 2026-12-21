import { useEffect, useRef, useState } from 'react'

export function useCalendarSelection({schedule, account, termStart, active, date, view, cloudRevision, qmRevision}) {
  const [items, setItems] = useState([])
  const [picker, setPicker] = useState(null)
  const press = useRef(null)
  const held = useRef(null)
  const enabled = items.length > 0
  const selected = new Set(items.map(item => item.key))

  function stop() {
    clearTimeout(press.current?.timer)
    press.current = null
  }
  function clear() {
    stop()
    held.current = null
    setItems(old => old.length ? [] : old)
    setPicker(null)
  }
  useEffect(clear, [schedule, account, termStart, active, cloudRevision, qmRevision])
  useEffect(() => {
    window.addEventListener('blur', stop)
    window.addEventListener('scroll', stop, true)
    return () => {
      window.removeEventListener('blur', stop)
      window.removeEventListener('scroll', stop, true)
      stop()
    }
  }, [date, view])

  function toggle(item) {
    setItems(old => old.some(entry => entry.key === item.key)
      ? old.filter(entry => entry.key !== item.key) : [...old, item])
  }

  function props(item, passive = false) {
    if (!item) return {}
    const picked = selected.has(item.key)
    function hold() {
      stop()
      held.current = item.key
      setItems(old => old.some(entry => entry.key === item.key) ? old : [...old, item])
    }
    return {
      'data-calendar-pick': picked ? 'selected' : 'available',
      'aria-pressed': enabled || passive ? picked : undefined,
      'aria-keyshortcuts': 'Shift+Space',
      ...(passive ? {role:'button', tabIndex:0} : {}),
      onPointerDown(event) {
        stop()
        held.current = null
        if (event.button !== 0 || !event.isPrimary) return
        const target = event.currentTarget
        press.current = {x:event.clientX, y:event.clientY,
          timer:setTimeout(() => { if (target.isConnected) hold() }, 480)}
      },
      onPointerMove(event) {
        const p = press.current
        if (p && Math.hypot(event.clientX - p.x, event.clientY - p.y) > 9) {
          held.current = item.key
          stop()
        }
      },
      onPointerLeave: stop, onPointerCancel: stop, onPointerUp: stop,
      onContextMenu(event) {
        event.preventDefault()
        event.stopPropagation()
        hold()
      },
      onKeyDownCapture(event) {
        if (!(event.key === ' ' || event.key === 'Enter') || !(event.shiftKey || passive || enabled)) return
        event.preventDefault()
        event.stopPropagation()
        held.current = null
        if (!event.repeat) toggle(item)
      },
      onClickCapture(event) {
        const afterHold = held.current === item.key && event.detail !== 0
        held.current = null
        if (!afterHold && !enabled && !passive && !event.shiftKey) return
        event.preventDefault()
        event.stopPropagation()
        if (!afterHold) toggle(item)
      },
    }
  }
  return {items, selected, picker, setPicker, enabled, toggle, clear, props}
}
