(function () {
  'use strict'

  var SECTION_ID = 'boot-guard-section'
  var HELPER = '/data/adb/modules/oh_my_keymint/boot-guard.sh'

  var state = {
    loaded: false,
    busy: false,
    enabled: true,
    disableOnTrip: true,
    restoreOnTrip: true,
    maxFails: 2,
    bootTimeout: 150,
    status: '',
    failCount: 0,
    lastAction: '',
    lastGoodBoot: '',
    lkgTimestamp: '',
    tripped: false,
    trippedReason: '',
    moduleDisabled: false,
    safeNext: false,
  }

  function isChinese() {
    return (document.documentElement.lang || navigator.language || 'en')
      .toLowerCase().indexOf('zh') === 0
  }

  function labels() {
    if (isChinese()) {
      return {
        title: '防不开机 / 救砖熔断保护',
        desc: '分级保护：第 1 次未正常开机自动关闭 GKI 隐身/LKM 降级启动；连续 2 次不开机、开机超时 150 秒或 keystore2 崩溃循环时自动停用模块并还原上次正常配置，防止无限重启。',
        optEnabled: '开启防不开机保护（推荐始终开启）',
        optDisable: '熔断时自动停用本模块 (生成 disable)',
        optRestore: '熔断时自动恢复上次正常配置 (LKG 快照)',
        lastGoodLabel: '上次正常开机',
        lkgLabel: 'LKG 正常快照',
        actionLabel: '最近动作',
        btnSnapshot: '保存当前配置为安全快照',
        btnRestore: '恢复上次正常配置',
        btnSafeNext: '下次安全启动',
        btnClear: '解除熔断并重新启用',
        badgeHealthy: '开机健康',
        badgeDegraded: '已降级保护',
        badgeTripped: '已触发防变砖熔断',
        badgeDisabled: '模块已自动停用',
        badgeSafeNext: '下次将安全启动',
        badgeFails: '连续失败 %s/%s',
        alertTripped: '上次检测到异常开机已触发熔断保护（%s）。排查后点击下方“解除熔断并重新启用”再重启设备。',
        savedSnapshot: '已将当前 config.toml 与 keybox.xml 保存为安全快照。',
        restoredSnapshot: '已恢复上次正常配置，并请求重启 keymint。',
        armedSafe: '已预约下次安全启动：下次开机将自动跳过 GKI LKM/SUSFS。',
        cleared: '已解除熔断、移除 disable 标记并清零失败计数。',
        failed: '操作失败：%s',
        none: '无',
      }
    }
    return {
      title: 'Anti-Bootloop Protection',
      desc: 'Staged circuit breaker: disables GKI LKM/SUSFS after 1 failed boot; disables the module and restores the last-known-good config after 2 failed boots, a 150s boot hang, or a keystore2 crash-loop.',
      optEnabled: 'Enable anti-bootloop guard (recommended)',
      optDisable: 'Auto-disable module on trip (create disable)',
      optRestore: 'Auto-restore last-known-good config on trip',
      lastGoodLabel: 'Last healthy boot',
      lkgLabel: 'LKG snapshot',
      actionLabel: 'Last action',
      btnSnapshot: 'Save LKG Snapshot',
      btnRestore: 'Restore LKG Config',
      btnSafeNext: 'Safe Next Boot',
      btnClear: 'Clear Trip & Re-enable',
      badgeHealthy: 'Boot Healthy',
      badgeDegraded: 'Degraded Guard',
      badgeTripped: 'Circuit Tripped',
      badgeDisabled: 'Module Disabled',
      badgeSafeNext: 'Safe Boot Armed',
      badgeFails: 'Fails %s/%s',
      alertTripped: 'Anti-bootloop protection tripped (%s). Tap "Clear Trip & Re-enable" after checking your settings.',
      savedSnapshot: 'Saved current config.toml and keybox.xml as LKG snapshot.',
      restoredSnapshot: 'Restored LKG snapshot and requested keymint restart.',
      armedSafe: 'Armed one-shot safe mode for next boot (GKI LKM/SUSFS skipped).',
      cleared: 'Cleared tripped state, removed disable marker, and reset counter.',
      failed: 'Action failed: %s',
      none: 'None',
    }
  }

  function shellQuote(v) { return "'" + String(v).replace(/'/g, "'\\''") + "'" }

  function ksuExec(command, timeoutMs) {
    return new Promise(function (resolve) {
      if (!window.ksu || typeof window.ksu.exec !== 'function') {
        resolve(null)
        return
      }
      var cb = '__boot_guard_' + Date.now() + '_' + Math.random().toString(36).slice(2)
      var done = false
      var timer = window.setTimeout(function () { finish(null) }, timeoutMs || 20000)
      function finish(res) {
        if (done) return
        done = true
        window.clearTimeout(timer)
        try { delete window[cb] } catch (_) { window[cb] = undefined }
        resolve(res)
      }
      window[cb] = function (errno, stdout, stderr) {
        finish({ errno: errno, stdout: stdout || '', stderr: stderr || '' })
      }
      try {
        window.ksu.exec(command, '{}', cb)
      } catch (_) {
        finish(null)
      }
    })
  }

  function parseKv(text) {
    var out = {}
    String(text || '').split(/\r?\n/).forEach(function (line) {
      var idx = line.indexOf('=')
      if (idx > 0) out[line.slice(0, idx).trim()] = line.slice(idx + 1).trim()
    })
    return out
  }

  function applyKv(kv) {
    if (kv.enabled === '0' || kv.enabled === '1') state.enabled = kv.enabled === '1'
    if (kv.disable_on_trip === '0' || kv.disable_on_trip === '1') state.disableOnTrip = kv.disable_on_trip === '1'
    if (kv.restore_on_trip === '0' || kv.restore_on_trip === '1') state.restoreOnTrip = kv.restore_on_trip === '1'
    if (kv.max_fails) state.maxFails = parseInt(kv.max_fails, 10) || 2
    if (kv.boot_timeout) state.bootTimeout = parseInt(kv.boot_timeout, 10) || 150
    state.status = kv.status || ''
    state.failCount = parseInt(kv.fail_count, 10) || 0
    state.lastAction = kv.last_action || ''
    state.lastGoodBoot = kv.last_good_boot || ''
    state.lkgTimestamp = kv.lkg_timestamp || ''
    state.tripped = kv.tripped === '1'
    state.trippedReason = kv.tripped_reason || ''
    state.moduleDisabled = kv.module_disabled === '1'
    state.safeNext = kv.safe_next === '1'
    state.loaded = true
  }

  function section() { return document.getElementById(SECTION_ID) }

  function setStatus(msg, tone) {
    var host = section()
    if (!host) return
    var el = host.querySelector('[data-bg-status]')
    if (!el) return
    el.textContent = msg || ''
    el.classList.remove('is-error', 'is-success')
    if (tone === 'error') el.classList.add('is-error')
    if (tone === 'success') el.classList.add('is-success')
  }

  function setBusy(next) {
    state.busy = next
    var host = section()
    if (!host) return
    var items = host.querySelectorAll('[data-bg-action], [data-bg-opt]')
    for (var i = 0; i < items.length; i++) items[i].disabled = next
  }

  function updateView() {
    var host = section()
    if (!host) return
    var text = labels()

    var alertEl = host.querySelector('[data-bg-alert]')
    if (alertEl) {
      alertEl.textContent = state.tripped
        ? text.alertTripped.replace('%s', state.trippedReason || state.lastAction || 'unknown')
        : ''
    }

    var badges = host.querySelector('[data-bg-badges]')
    if (badges) {
      badges.innerHTML = ''
      var list = []
      if (state.tripped) list.push({ t: text.badgeTripped, c: 'is-error' })
      else if (state.status === 'degraded') list.push({ t: text.badgeDegraded, c: 'is-warn' })
      else if (state.enabled && !state.moduleDisabled && state.status === 'healthy') list.push({ t: text.badgeHealthy, c: 'is-good' })
      else if (state.loaded) list.push({ t: isChinese() ? '尚未确认' : 'Unverified', c: 'is-warn' })
      if (!state.enabled) list.push({ t: isChinese() ? '保护已关闭' : 'Guard off', c: 'is-warn' })
      if (state.moduleDisabled) list.push({ t: text.badgeDisabled, c: 'is-error' })
      if (state.safeNext) list.push({ t: text.badgeSafeNext, c: 'is-warn' })
      list.push({
        t: text.badgeFails.replace('%s', String(state.failCount)).replace('%s', String(state.maxFails)),
        c: state.failCount > 0 ? 'is-warn' : '',
      })
      list.forEach(function (b) {
        var span = document.createElement('span')
        span.className = 'boot-guard-badge' + (b.c ? (' ' + b.c) : '')
        span.textContent = b.t
        badges.appendChild(span)
      })
    }

    var goodEl = host.querySelector('[data-bg-good]')
    var lkgEl = host.querySelector('[data-bg-lkg]')
    var actEl = host.querySelector('[data-bg-act]')
    if (goodEl) goodEl.textContent = state.lastGoodBoot || text.none
    if (lkgEl) lkgEl.textContent = state.lkgTimestamp || text.none
    if (actEl) actEl.textContent = state.lastAction || text.none

    var optMap = {
      enabled: state.enabled,
      disable_on_trip: state.disableOnTrip,
      restore_on_trip: state.restoreOnTrip,
    }
    Object.keys(optMap).forEach(function (k) {
      var cb = host.querySelector('[data-bg-opt="' + k + '"]')
      if (cb) cb.checked = !!optMap[k]
    })

    var clearBtn = host.querySelector('[data-bg-clear]')
    if (clearBtn) {
      clearBtn.style.display = (state.tripped || state.moduleDisabled || state.failCount > 0 || state.safeNext) ? '' : 'none'
    }
  }

  async function runAction(args, okMsg) {
    if (state.busy) return
    var text = labels()
    setBusy(true)
    try {
      var res = await ksuExec('/system/bin/sh ' + shellQuote(HELPER) + ' ' + args, 20000)
      if (!res || res.errno !== 0) {
        throw new Error((res && (res.stderr || res.stdout)) || 'unknown')
      }
      applyKv(parseKv(res.stdout))
      updateView()
      if (okMsg) setStatus(okMsg, 'success')
    } catch (err) {
      updateView()
      setStatus(text.failed.replace('%s', err instanceof Error ? err.message : String(err)), 'error')
    } finally {
      setBusy(false)
    }
  }

  function buildSection() {
    var text = labels()
    var wrapper = document.createElement('section')
    wrapper.id = SECTION_ID
    wrapper.className = 'boot-guard-section'
    wrapper.innerHTML =
      '<div class="boot-guard-title"></div>' +
      '<div class="m-card boot-guard-card">' +
        '<div class="boot-guard-body">' +
          '<div class="boot-guard-alert" data-bg-alert></div>' +
          '<div class="boot-guard-desc"></div>' +
          '<div class="boot-guard-badges" data-bg-badges></div>' +
          '<div class="boot-guard-row"><span class="boot-guard-label"></span><code class="boot-guard-value" data-bg-good></code></div>' +
          '<div class="boot-guard-row"><span class="boot-guard-label"></span><code class="boot-guard-value" data-bg-lkg></code></div>' +
          '<div class="boot-guard-row"><span class="boot-guard-label"></span><code class="boot-guard-value" data-bg-act></code></div>' +
          '<div class="boot-guard-switches">' +
            '<label class="boot-guard-toggle"><span data-bg-lbl="enabled"></span><input type="checkbox" data-bg-opt="enabled"></label>' +
            '<label class="boot-guard-toggle"><span data-bg-lbl="disable_on_trip"></span><input type="checkbox" data-bg-opt="disable_on_trip"></label>' +
            '<label class="boot-guard-toggle"><span data-bg-lbl="restore_on_trip"></span><input type="checkbox" data-bg-opt="restore_on_trip"></label>' +
          '</div>' +
          '<div class="boot-guard-actions">' +
            '<button type="button" class="boot-guard-button boot-guard-button--danger" data-bg-action data-bg-clear style="display:none"></button>' +
            '<button type="button" class="boot-guard-button boot-guard-button--primary" data-bg-action data-bg-snap></button>' +
            '<button type="button" class="boot-guard-button" data-bg-action data-bg-restore></button>' +
            '<button type="button" class="boot-guard-button" data-bg-action data-bg-safe></button>' +
          '</div>' +
          '<div class="boot-guard-status" role="status" aria-live="polite" data-bg-status></div>' +
        '</div>' +
      '</div>'

    wrapper.querySelector('.boot-guard-title').textContent = text.title
    wrapper.querySelector('.boot-guard-desc').textContent = text.desc
    var lbls = wrapper.querySelectorAll('.boot-guard-label')
    lbls[0].textContent = text.lastGoodLabel
    lbls[1].textContent = text.lkgLabel
    lbls[2].textContent = text.actionLabel
    wrapper.querySelector('[data-bg-lbl="enabled"]').textContent = text.optEnabled
    wrapper.querySelector('[data-bg-lbl="disable_on_trip"]').textContent = text.optDisable
    wrapper.querySelector('[data-bg-lbl="restore_on_trip"]').textContent = text.optRestore
    wrapper.querySelector('[data-bg-clear]').textContent = text.btnClear
    wrapper.querySelector('[data-bg-snap]').textContent = text.btnSnapshot
    wrapper.querySelector('[data-bg-restore]').textContent = text.btnRestore
    wrapper.querySelector('[data-bg-safe]').textContent = text.btnSafeNext

    var cbs = wrapper.querySelectorAll('[data-bg-opt]')
    for (var i = 0; i < cbs.length; i++) {
      (function (cb) {
        cb.addEventListener('change', function () {
          void runAction('set-opt ' + shellQuote(cb.getAttribute('data-bg-opt')) + ' ' + (cb.checked ? '1' : '0'), '')
        })
      })(cbs[i])
    }
    wrapper.querySelector('[data-bg-snap]').addEventListener('click', function () {
      void runAction('snapshot', text.savedSnapshot)
    })
    wrapper.querySelector('[data-bg-restore]').addEventListener('click', function () {
      void runAction('restore', text.restoredSnapshot)
    })
    wrapper.querySelector('[data-bg-safe]').addEventListener('click', function () {
      void runAction('safe-next', text.armedSafe)
    })
    wrapper.querySelector('[data-bg-clear]').addEventListener('click', function () {
      void runAction('clear', text.cleared)
    })
    return wrapper
  }

  function toolsContainer() {
    return document.getElementById('tools-enhance') || document.querySelector('.tools-page')
  }

  function ensureSection() {
    var existing = section()
    var container = toolsContainer()
    if (existing) {
      if (container && existing.parentNode !== container) container.appendChild(existing)
      return
    }
    if (!container) return
    var wrapper = buildSection()
    container.appendChild(wrapper)
    if (!state.loaded) {
      void runAction('status', '')
    } else {
      updateView()
    }
  }

  var observer = new MutationObserver(function () { ensureSection() })
  observer.observe(document.body, { childList: true, subtree: true })
  ensureSection()
  window.setInterval(ensureSection, 2000)
})()
