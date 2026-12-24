import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { createHash } from 'node:crypto'
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import test from 'node:test'

const read = path => readFileSync(new URL('../' + path, import.meta.url), 'utf8').replace(/\r\n/g, '\n')
const workflow = read('.github/workflows/build-linux.yml')
const script = read('scripts/archlinux-package.sh')
const template = read('packaging/archlinux/PKGBUILD.in')
const desktop = read('packaging/archlinux/where-to-study.desktop')
const noShell = { skip: process.platform === 'win32' }

test('Arch package tracks the checkout and shares its binary name with the desktop launcher', () => {
  assert.match(script, /git archive --prefix=where-to-study\/ HEAD/)
  assert.match(template, /source=\('where-to-study\.tar'\)/)
  assert.match(template, /sha256sums=\('@SHA256@'\)/)
  assert.match(template, /--locked --features custom-protocol/)
  assert.match(template, /options=\('!lto' '!debug'\)/)
  const name = template.match(/^pkgname=([a-z-]+)$/m)[1]
  assert.equal(name, 'where-to-study')
  for (const field of ['Exec', 'Icon']) assert.ok(desktop.split('\n').includes(field + '=' + name))
  assert.match(template, /"\$pkgdir\/usr\/bin\/\$pkgname"/)
  assert.ok(script.indexOf('pacman -U') < script.indexOf('install -m644 "$work/$package"'))
  assert.match(script, /pacman -Qk where-to-study/)
  assert.match(script, /desktop-file-validate/)
  assert.match(script, /ldd \/usr\/bin\/where-to-study/)
})

test('Arch rejects a tag or revision mismatch before launching Docker', noShell, () => {
  const dir = mkdtempSync(join(tmpdir(), 'wts-arch-'))
  try {
    mkdirSync(join(dir, 'scripts'))
    const path = join(dir, 'scripts', 'archlinux-package.sh')
    writeFileSync(path, script)
    const git = (...args) => execFileSync('git', args, { cwd: dir, stdio: 'pipe' })
    git('init', '-q')
    writeFileSync(join(dir, 'package.json'), '{"version":"9.8.7"}')
    git('add', 'package.json')
    git('-c', 'user.name=Test', '-c', 'user.email=test@example.invalid', '-c', 'commit.gpgsign=false',
      '-c', 'core.hooksPath=/dev/null', 'commit', '-qm', 'test')
    const reject = (ref, sha, expected) => assert.throws(() =>
      execFileSync('bash', [path], { cwd: dir, stdio: 'pipe',
        env: { ...process.env, GITHUB_REF: ref, GITHUB_SHA: sha } }),
      error => expected.test(error.stderr.toString()))
    reject('refs/tags/v9.8.6', '', /Tag does not match/)
    reject('refs/tags/v9.8.7', '0'.repeat(40), /Unexpected Arch source revision/)
  } finally { rmSync(dir, {recursive:true, force:true}) }
})

test('only the official stable release may attach the verified Arch asset', noShell, () => {
  const publish = workflow.split('\n  publish-archlinux:\n')[1]
  assert.match(workflow, /release:\s+types: \[published\]/)
  assert.match(publish, /github.event_name == 'release' && github.repository == 'Nemoyuzx\/where_to_study' && !github.event.release.prerelease/)
  assert.match(publish, /needs: attest-archlinux/)
  assert.doesNotMatch(publish, /--clobber|actions\/checkout/)
  const dir = mkdtempSync(join(tmpdir(), 'wts-arch-release-'))
  try {
    const gh = join(dir, 'gh')
    writeFileSync(gh, '#!/bin/sh\nprintf "%s\\n" "$@" > uploaded\n')
    chmodSync(gh, 0o755)
    const run = tag => execFileSync('bash', ['-c', publish.split('run: |\n')[1]], {
      cwd: dir, stdio: 'pipe',
      env: { ...process.env, PATH: dir + ':' + process.env.PATH, GITHUB_REF_NAME: tag, GITHUB_REPOSITORY:'Nemoyuzx/where_to_study' }
    })
    const file = 'where-to-study-9.8.7-1-x86_64.pkg.tar.zst'
    const payload = 'test archive'
    writeFileSync(join(dir, file), payload)
    writeFileSync(join(dir, file+'.sha256'), createHash('sha256').update(payload).digest('hex') + '  ' + file + '\n')
    assert.throws(() => run('v9.8.7-beta'))
    assert.throws(() => run('v9.8.8'))
    assert.ok(!existsSync(join(dir, 'uploaded')))
    run('v9.8.7')
    assert.deepEqual(readFileSync(join(dir, 'uploaded'), 'utf8').trim().split('\n'),
      ['release','upload','v9.8.7',file,'--repo','Nemoyuzx/where_to_study'])
    rmSync(join(dir, 'uploaded'))
    writeFileSync(join(dir, file), 'changed')
    assert.throws(() => run('v9.8.7'))
    assert.ok(!existsSync(join(dir, 'uploaded')))
  } finally { rmSync(dir, {recursive:true, force:true}) }
})
