import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import test from 'node:test'

test('Tauri browser API and Rust runtime use the same major and minor release', () => {
  const npm = JSON.parse(readFileSync(new URL('../package-lock.json', import.meta.url), 'utf8'))
  const cargo = readFileSync(new URL('../src-tauri/Cargo.lock', import.meta.url), 'utf8')
  const runtimes = [...cargo.matchAll(/^name = "tauri"\r?\nversion = "(\d+\.\d+)\./gm)]
  assert.equal(runtimes.length, 1)
  assert.equal(npm.packages['node_modules/@tauri-apps/api'].version.split('.').slice(0, 2).join('.'), runtimes[0][1])
})
