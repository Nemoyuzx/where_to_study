import { readFileSync } from 'node:fs'
import test from 'node:test'
import assert from 'node:assert/strict'
import { UI_LANGUAGE_CODES, canonicalUiLanguage, normalizeUiPreference, resolveUiLanguage, uiDirection } from '../src/ui-languages.js'
import { normalizeUiLanguage, resolvedUiLanguage } from '../src/planner-domain.js'

test('thirteen UI locales resolve script and region without changing raw API values', () => {
  assert.equal(UI_LANGUAGE_CODES.length, 13)
  for (const code of UI_LANGUAGE_CODES) {
    assert.equal(canonicalUiLanguage(code), code)
    assert.equal(normalizeUiLanguage(code), code)
  }
  for (const code of ['zh-Hant','zh-TW','zh_HK','zh-MO']) assert.equal(canonicalUiLanguage(code), 'zh-Hant')
  assert.equal(canonicalUiLanguage('zh-Hans-TW'), 'zh-Hans')
  assert.equal(canonicalUiLanguage('zh-Hant-CN'), 'zh-Hant')
  assert.equal(resolveUiLanguage('system', ['fr-CA','ja-JP']), 'ja')
  assert.equal(resolvedUiLanguage('system', 'es-MX'), 'es')
  assert.equal(canonicalUiLanguage('in-ID'), 'id')
  assert.equal(normalizeUiPreference('not-a-ui-locale'), 'system')
  assert.equal(resolveUiLanguage('system', ['unknown']), 'en')
  assert.equal(canonicalUiLanguage('ar?token=secret'), null)
  assert.equal(uiDirection('ar-SA'), 'rtl')
  assert.equal(uiDirection('zh-Hant'), 'ltr')
})

test('merged locale catalogs cannot silently overwrite duplicate UI keys', () => {
  // JSON.parse keeps the last occurrence, but the Android reader rejects the file.
  const source = path => readFileSync(new URL('../' + path, import.meta.url), 'utf8')
  for (const language of UI_LANGUAGE_CODES) {
    const dictionary = source('localization/' + (language === 'zh-Hans' ? 'ui-source' : language) + '.json')
    const members = [...dictionary.matchAll(/"(?:[^"\\]|\\.)*"\s*:?/gu)].filter(m => m[0].endsWith(':'))
    assert.equal(members.length, Object.keys(JSON.parse(dictionary)).length, language + ' UI keys')
    const apple = source('native/apple/Resources/Localizations/' + language + '.lproj/Localizable.strings')
    const keys = [...apple.matchAll(/^\s*("(?:[^"\\]|\\.)*")\s*=/gmu)].map(m => JSON.parse(m[1]))
    assert.ok(keys.length > 0, language + ' Apple catalog')
    assert.equal(new Set(keys).size, keys.length, language + ' Apple UI keys')
  }
})
