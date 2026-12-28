import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'
import { inflateSync } from 'node:zlib'

const pngSignature = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])

function paeth(left, up, upLeft) {
  const estimate = left + up - upLeft
  const leftDistance = Math.abs(estimate - left)
  const upDistance = Math.abs(estimate - up)
  const upLeftDistance = Math.abs(estimate - upLeft)
  if (leftDistance <= upDistance && leftDistance <= upLeftDistance) return left
  if (upDistance <= upLeftDistance) return up
  return upLeft
}

function decodeRgbaPng(path) {
  const data = readFileSync(path)
  assert.ok(data.subarray(0, pngSignature.length).equals(pngSignature), `${path} is not a PNG`)
  let offset = pngSignature.length
  let width
  let height
  let colorType
  let bitDepth
  let interlace
  const imageData = []
  while (offset < data.length) {
    const length = data.readUInt32BE(offset)
    const type = data.toString('ascii', offset + 4, offset + 8)
    const chunk = data.subarray(offset + 8, offset + 8 + length)
    offset += 12 + length
    if (type === 'IHDR') {
      width = chunk.readUInt32BE(0)
      height = chunk.readUInt32BE(4)
      bitDepth = chunk[8]
      colorType = chunk[9]
      interlace = chunk[12]
    } else if (type === 'IDAT') {
      imageData.push(chunk)
    } else if (type === 'IEND') {
      break
    }
  }
  assert.ok(width > 0 && height > 0, `${path} has no image dimensions`)
  assert.equal(bitDepth, 8, `${path} must use 8-bit channels`)
  assert.equal(colorType, 6, `${path} must be RGBA`)
  assert.equal(interlace, 0, `${path} must not be interlaced`)

  const bytesPerPixel = 4
  const stride = width * bytesPerPixel
  const raw = inflateSync(Buffer.concat(imageData))
  assert.equal(raw.length, (stride + 1) * height, `${path} has an unexpected scanline size`)
  const pixels = Buffer.alloc(stride * height)
  let previous = Buffer.alloc(stride)
  for (let y = 0; y < height; y += 1) {
    const rowOffset = y * (stride + 1)
    const filter = raw[rowOffset]
    const filtered = raw.subarray(rowOffset + 1, rowOffset + 1 + stride)
    const row = pixels.subarray(y * stride, (y + 1) * stride)
    for (let index = 0; index < stride; index += 1) {
      const left = index >= bytesPerPixel ? row[index - bytesPerPixel] : 0
      const up = previous[index]
      const upLeft = index >= bytesPerPixel ? previous[index - bytesPerPixel] : 0
      let value = filtered[index]
      if (filter === 1) value += left
      else if (filter === 2) value += up
      else if (filter === 3) value += (left + up) >> 1
      else if (filter === 4) value += paeth(left, up, upLeft)
      else assert.equal(filter, 0, `${path} uses an unsupported PNG filter`)
      row[index] = value & 0xff
    }
    previous = row
  }
  return { width, height, pixels }
}

function alphaAt(image, x, y) {
  return image.pixels[(y * image.width + x) * 4 + 3]
}

const desktopIcons = new Map([
  ['icon.png', 512],
  ['32x32.png', 32],
  ['128x128.png', 128],
  ['128x128@2x.png', 256],
])

test('desktop icon PNGs keep an opaque tile and transparent corners', () => {
  for (const [name, expectedSize] of desktopIcons) {
    const image = decodeRgbaPng(new URL(`../src-tauri/icons/${name}`, import.meta.url))
    assert.equal(image.width, expectedSize, `${name} width`)
    assert.equal(image.height, expectedSize, `${name} height`)
    for (const [x, y] of [
      [0, 0],
      [image.width - 1, 0],
      [0, image.height - 1],
      [image.width - 1, image.height - 1],
    ]) {
      assert.equal(alphaAt(image, x, y), 0, `${name} corner (${x}, ${y}) must be transparent`)
    }
    assert.equal(
      alphaAt(image, Math.floor(image.width / 2), Math.floor(image.height / 2)),
      255,
      `${name} tile center must stay opaque`,
    )
  }
})

test('the mobile build keeps its own opaque source independent of the desktop icon', () => {
  const mobile = decodeRgbaPng(new URL('../scripts/icon-resources/mobile.png', import.meta.url))
  assert.equal(mobile.width, mobile.height)
  for (let offset = 3; offset < mobile.pixels.length; offset += 4) {
    assert.equal(mobile.pixels[offset], 255)
  }
})
