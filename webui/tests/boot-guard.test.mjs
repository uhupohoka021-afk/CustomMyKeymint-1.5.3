import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { test } from 'node:test'
import vm from 'node:vm'

const root = new URL('../../template/webroot/', import.meta.url)
const html = readFileSync(new URL('index.html', root), 'utf8')
const entry = html.match(/src="(\.\/assets\/boot-guard-[a-f0-9]+\.js)"/)[1]
const script = readFileSync(new URL(entry, root), 'utf8')

// Execute the packaged renderer with no device bridge or background observers.
function badges(settings) {
  const texts = []
  const host = {
    querySelector: selector => selector === '[data-bg-badges]'
      ? { appendChild: el => texts.push(el.textContent) }
      : null,
  }
  const document = {
    documentElement: { lang: 'zh-CN' },
    getElementById: () => host,
    createElement: () => ({}),
  }
  const start = script.indexOf('  var observer = new MutationObserver')
  assert.ok(start > 0)
  vm.runInNewContext(script.slice(0, start) + '  applyKv(settings); updateView(); })()',
                     { document, settings })
  return texts
}

test('guard badge requires a verified boot', () => {
  assert.ok(badges({ status: 'healthy' }).includes('开机健康'))
  for (const status of ['ready', 'checking', 'restored', 'degraded', 'safe_armed', '']) {
    assert.ok(!badges({ status }).includes('开机健康'))
  }
})

test('disabled and tripped markers override previously verified status', () => {
  for (const flags of [{ enabled: '0' }, { module_disabled: '1' }, { tripped: '1' }]) {
    assert.ok(!badges({ status: 'healthy', ...flags }).includes('开机健康'))
  }
})
