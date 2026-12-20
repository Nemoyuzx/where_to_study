import {decodeShare, MAX_SHARE_BYTES, SHARE_PREFIX} from './schedule-share.js'

const COMPRESSED_PREFIX = 'WTSZ1:'
const MAX_QR_BYTES = 2950
const SMALL_SHARE_BYTES = 512
const encoder = new TextEncoder()

function base64url(data) {
  return btoa(String.fromCharCode(...data)).replaceAll('+','-').replaceAll('/','_').replace(/=+$/,'')
}

// Cap output while reading: a short compressed QR can expand beyond the text limit.
async function transform(input, stream, limit) {
  const chunks = []
  let total = 0
  const reader = new Blob([input]).stream().pipeThrough(stream).getReader()
  try {
    while (true) {
      const {done, value} = await reader.read()
      if (done) break
      total += value.byteLength
      if (total > limit) {
        await reader.cancel().catch(() => {})
        throw new Error('size')
      }
      chunks.push(value)
    }
  } finally {
    reader.releaseLock()
  }
  const result = new Uint8Array(total)
  let offset = 0
  for (const chunk of chunks) {
    result.set(chunk,offset)
    offset += chunk.length
  }
  return result
}

// Only the transfer envelope changes. Local storage and normal text sharing use WTS1.
export async function decodeShareInput(value) {
  if (typeof value !== 'string' || value.length > MAX_SHARE_BYTES || encoder.encode(value).length > MAX_SHARE_BYTES) {
    throw new Error('size')
  }
  const input = value.trim()
  if (!input.startsWith(COMPRESSED_PREFIX)) return decodeShare(value)
  if (input.length > MAX_QR_BYTES) throw new Error('size')
  const body = input.slice(COMPRESSED_PREFIX.length)
  if (!/^[A-Za-z0-9_-]+$/.test(body)) throw new Error('invalid')
  let text
  try {
    const data = Uint8Array.from(atob(body.replaceAll('-','+').replaceAll('_','/')), c => c.charCodeAt(0))
    if (base64url(data) !== body) throw new Error('invalid')
    const expanded = await transform(data, new DecompressionStream('deflate'), MAX_SHARE_BYTES)
    text = new TextDecoder('utf-8',{fatal:true,ignoreBOM:true}).decode(expanded)
  } catch (error) {
    throw new Error(error?.message === 'size' ? 'size' : 'invalid')
  }
  if (!text.startsWith(SHARE_PREFIX) || text !== text.trim()) throw new Error('invalid')
  return decodeShare(text)
}

export async function qrPayload(text) {
  decodeShare(text)
  const original = encoder.encode(text.trim())
  if (original.length > SMALL_SHARE_BYTES && typeof CompressionStream !== 'undefined' && typeof DecompressionStream !== 'undefined') {
    try {
      const limit = Math.floor((MAX_QR_BYTES - COMPRESSED_PREFIX.length) * 3 / 4)
      const compressed = await transform(original, new CompressionStream('deflate'), limit)
      const result = COMPRESSED_PREFIX + base64url(compressed)
      if (result.length < original.length) return result
    } catch (error) {
      // A plain QR may still fit if the host lacks a working compression stream.
      if (original.length > MAX_QR_BYTES) throw new Error('size')
    }
  }
  if (original.length > MAX_QR_BYTES) throw new Error('size')
  return text.trim()
}

// Align modules with device pixels. Fractional scaling of a dense code can
// make the screenshot unreadable even when the full resolution PNG is valid.
export function qrDisplayWidth(modules, available, pixelRatio) {
  const scale = Math.floor(available * pixelRatio / modules)
  return scale > 0 ? scale * modules / pixelRatio : available
}

// qrcode-generator's default string mode truncates Unicode to its low byte.
export async function qrForText(text) {
  const bytes = encoder.encode(await qrPayload(text))
  const {default: makeQr} = await import('qrcode-generator')
  const qr = makeQr(0, bytes.length <= 2331 ? 'M' : 'L')
  qr.addData(String.fromCharCode(...bytes),'Byte')
  qr.make()
  return qr
}

export async function shareQrImage(text) {
  const qr=await qrForText(text)
  const canvas=document.createElement('canvas')
  const count=qr.getModuleCount()
  const scale=Math.max(4,Math.floor(920/(count+8)))
  canvas.width=canvas.height=(count+8)*scale
  const ctx=canvas.getContext('2d')
  ctx.fillStyle='white'
  ctx.fillRect(0,0,canvas.width,canvas.height)
  ctx.fillStyle='black'
  for (let row=0;row<count;row++) for(let col=0;col<count;col++) {
    if (qr.isDark(row,col)) ctx.fillRect((col+4)*scale,(row+4)*scale,scale,scale)
  }
  return { image: canvas.toDataURL('image/png'), modules: count + 8 }
}
export async function readShareImage(file) {
  if (!/^(image\/(?:png|jpeg|webp))$/i.test(file.type) || file.size>12*1024*1024) throw new Error('image')
  const image = new Image()
  const data = await new Promise((resolve,reject)=>{
    const reader=new FileReader()
    reader.onerror=()=>reject(new Error('image'))
    reader.onload=()=>resolve(reader.result)
    reader.readAsDataURL(file)
  })
  image.src=data
  await image.decode()
  const {naturalWidth:w,naturalHeight:h}=image
  if (!w || !h || w*h>32e6) throw new Error('image')
  const canvas=document.createElement('canvas')
  const scale=Math.min(1,1800/Math.max(w,h))
  canvas.width=Math.max(1,Math.round(w*scale))
  canvas.height=Math.max(1,Math.round(h*scale))
  const ctx=canvas.getContext('2d')
  ctx.drawImage(image,0,0,canvas.width,canvas.height)
  const {default:jsQR}=await import('jsqr')
  const pixels=ctx.getImageData(0,0,canvas.width,canvas.height)
  const result=jsQR(pixels.data,pixels.width,pixels.height)
  if(!result) throw new Error('image')
  return new TextDecoder('utf-8',{fatal:true}).decode(new Uint8Array(result.binaryData))
}
