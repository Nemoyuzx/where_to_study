import { useEffect, useId, useRef, useState } from 'react'
import { Eye } from 'lucide-react'

export default function SampleDataIndicator({ t }) {
  const indicator = useRef(null)
  const descriptionId = useId()
  const [display, setDisplay] = useState(null)
  const described = display !== null

  useEffect(() => {
    if (!described) return

    function dismissFromOutside(event) {
      if (!indicator.current?.contains(event.target)) setDisplay(null)
    }

    function dismissWithEscape(event) {
      if (event.key === 'Escape') setDisplay(null)
    }

    window.addEventListener('pointerdown', dismissFromOutside)
    window.addEventListener('keydown', dismissWithEscape)
    return () => {
      window.removeEventListener('pointerdown', dismissFromOutside)
      window.removeEventListener('keydown', dismissWithEscape)
    }
  }, [described])

  return (
    <span
      className="sample-data-indicator"
      ref={indicator}
      onPointerLeave={() => setDisplay(current => current === 'hover' ? null : current)}
    >
      <button
        type="button"
        aria-label={t('示例数据')}
        aria-describedby={descriptionId}
        aria-controls={descriptionId}
        aria-expanded={described}
        onPointerEnter={(event) => {
          if (event.pointerType === 'mouse') setDisplay(current => current ?? 'hover')
        }}
        onClick={() => setDisplay(current => current === 'open' ? null : 'open')}
        onBlur={() => setDisplay(null)}
      >
        <Eye size={15} aria-hidden="true" />
      </button>
      <span className="sample-data-description" id={descriptionId} hidden={!described}>
        {t('内置示例模式已开启，不会连接教务服务或读写真实用户数据。')}
      </span>
    </span>
  )
}
