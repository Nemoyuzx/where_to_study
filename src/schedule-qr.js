import {decodeShare} from './schedule-share.js'

// qrcode-generator's default string mode truncates Unicode to its low byte.
// Convert to UTF-8 bytes here rather than changing its process-wide encoder.
export async function qrForText(text) {
  decodeShare(text)
  const bytes = new TextEncoder().encode(text)
  if (bytes.length>2200) throw new Error('size')
  const {default: makeQr}=await import('qrcode-generator')
  const qr=makeQr(0,'M')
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
  return canvas.toDataURL('image/png')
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
  const text=new TextDecoder('utf-8',{fatal:true}).decode(new Uint8Array(result.binaryData))
  decodeShare(text)
  return text
}
