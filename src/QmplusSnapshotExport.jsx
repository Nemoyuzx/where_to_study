import {useState} from 'react'
import {Download} from 'lucide-react'
import {resolveUiLanguage} from './ui-languages.js'
import {encodeQmplusSnapshot} from './qmplus-snapshot-export.js'

const copy = {
  'zh-Hans': ['导出 QMplus 快照', '明文 JSON 包含课程和作业信息。查看后可全选复制。', '查看 JSON', '下载 JSON', '无法导出当前 QMplus 快照。'],
  'zh-Hant': ['匯出 QMplus 快照', '純文字 JSON 包含課程和作業資訊。查看後可全選複製。', '查看 JSON', '下載 JSON', '無法匯出目前的 QMplus 快照。'],
  en: ['Export QMplus snapshot', 'The plaintext JSON contains course and assignment information. Open it to select and copy the text.', 'View JSON', 'Download JSON', 'The current QMplus snapshot could not be exported.'],
  ja: ['QMplus スナップショットを書き出す', '平文の JSON には授業と課題の情報が含まれます。表示してから全選択してコピーできます。', 'JSON を表示', 'JSON をダウンロード', '現在の QMplus スナップショットを書き出せませんでした。'],
  es: ['Exportar instantánea de QMplus', 'El JSON en texto plano contiene información de cursos y tareas. Ábrelo para seleccionar y copiar el texto.', 'Ver JSON', 'Descargar JSON', 'No se pudo exportar la instantánea actual de QMplus.'],
  pt: ['Exportar instantâneo do QMplus', 'O JSON em texto simples contém informações de disciplinas e tarefas. Abra-o para selecionar e copiar o texto.', 'Ver JSON', 'Baixar JSON', 'Não foi possível exportar o instantâneo atual do QMplus.'],
  ar: ['تصدير لقطة QMplus', 'يتضمن ملف JSON النصي معلومات المقررات والواجبات. افتحه لتحديد النص ونسخه.', 'عرض JSON', 'تنزيل JSON', 'تعذر تصدير لقطة QMplus الحالية.'],
  ru: ['Экспорт снимка QMplus', 'Файл JSON в открытом виде содержит сведения о курсах и заданиях. Откройте его, чтобы выделить и скопировать текст.', 'Показать JSON', 'Скачать JSON', 'Не удалось экспортировать текущий снимок QMplus.'],
  tr: ['QMplus anlık görüntüsünü dışa aktar', 'Düz metin JSON, ders ve ödev bilgilerini içerir. Metni seçip kopyalamak için dosyayı açın.', 'JSON’u göster', 'JSON’u indir', 'Geçerli QMplus anlık görüntüsü dışa aktarılamadı.'],
  th: ['ส่งออกข้อมูล QMplus', 'JSON แบบข้อความธรรมดามีข้อมูลรายวิชาและงาน เปิดเพื่อเลือกและคัดลอกข้อความ', 'ดู JSON', 'ดาวน์โหลด JSON', 'ไม่สามารถส่งออกข้อมูล QMplus ปัจจุบันได้'],
  ms: ['Eksport petikan QMplus', 'JSON teks biasa mengandungi maklumat kursus dan tugasan. Bukanya untuk memilih dan menyalin teks.', 'Lihat JSON', 'Muat turun JSON', 'Petikan QMplus semasa tidak dapat dieksport.'],
  vi: ['Xuất bản chụp QMplus', 'JSON văn bản thuần chứa thông tin môn học và bài tập. Mở để chọn và sao chép văn bản.', 'Xem JSON', 'Tải JSON', 'Không thể xuất bản chụp QMplus hiện tại.'],
  id: ['Ekspor cuplikan QMplus', 'JSON teks biasa memuat informasi mata kuliah dan tugas. Buka untuk memilih dan menyalin teks.', 'Lihat JSON', 'Unduh JSON', 'Cuplikan QMplus saat ini tidak dapat diekspor.'],
}

export const qmplusExportTitle = language => copy[resolveUiLanguage(language)][0]

function supportsDownload() {
  // The macOS and Linux app WebViews do not register native download handlers.
  return typeof window !== 'undefined' &&
    (!window.__TAURI_INTERNALS__ || /\bWindows NT\b/i.test(window.navigator.userAgent))
}

export default function QmplusSnapshotExport({id, snapshot, currentSnapshot, language}) {
  const [title, warning, viewLabel, downloadLabel, unavailable] = copy[resolveUiLanguage(language)]
  const [revealed, setRevealed] = useState(null)
  const [errorFor, setErrorFor] = useState(null)
  const json = revealed?.snapshot === snapshot ? revealed.json : null
  const canDownload = supportsDownload()

  function readSnapshot() {
    if (currentSnapshot() !== snapshot) throw new Error('Snapshot changed')
    return encodeQmplusSnapshot(snapshot)
  }

  function reveal() {
    setErrorFor(null)
    try { setRevealed({snapshot, json: readSnapshot()}) }
    catch { setRevealed(null); setErrorFor(snapshot) }
  }

  function download() {
    setErrorFor(null)
    try {
      const url = URL.createObjectURL(new Blob([readSnapshot()], {type: 'application/json'}))
      const link = document.createElement('a')
      link.href = url
      link.download = 'qmplus-snapshot.json'
      document.body.append(link)
      try { link.click() }
      finally {
        link.remove()
        setTimeout(() => URL.revokeObjectURL(url), 1000)
      }
    } catch { setErrorFor(snapshot) }
  }

  return <section id={id} className="course-snapshot-export" aria-label={title}>
    <p>{warning}</p>
    {(json === null || canDownload) && <div className="course-actions">
      {json === null && <button type="button" className="query-action-button" onClick={reveal}>{viewLabel}</button>}
      {canDownload && <button type="button" className="query-action-button" onClick={download}>
        <Download size={16} aria-hidden="true"/>{downloadLabel}
      </button>}
    </div>}
    {json !== null && <textarea aria-label="QMplus JSON" rows={8} readOnly autoFocus spellCheck={false} value={json}/>}
    {errorFor === snapshot && <p role="alert">{unavailable}</p>}
  </section>
}
