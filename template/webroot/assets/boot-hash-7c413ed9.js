(function () {
  'use strict'

  var SECTION_ID = 'boot-hash-section'
  var HELPER = '/data/adb/modules/oh_my_keymint/boot-hash.sh'
  var state = { current: '', device: '', busy: false, loaded: false, draft: null }

  function isChinese() {
    return (document.documentElement.lang || navigator.language || 'en')
      .toLowerCase().indexOf('zh') === 0
  }

  function labels() {
    if (isChinese()) {
      return {
        title: '自定义 Boot Hash',
        desc: '修改 config.toml 的 trust.vb_hash。支持 auto、random 或 64 位十六进制；保存后会请求重启 keymint。从 random 切回 auto 需要完整重启设备才能恢复原始 Boot Hash。',
        current: '当前配置',
        device: '设备 Boot Hash',
        unavailable: '不可用',
        unset: '未读取',
        placeholder: 'auto / random / 64 位十六进制',
        save: '保存',
        reset: '恢复 auto',
        fill: '填入设备值',
        loading: '正在读取当前 Boot Hash…',
        saving: '正在保存并请求重启 keymint…',
        invalid: '格式错误：请输入 auto、random 或 64 位十六进制字符',
        loaded: '已读取当前配置。修改后点击保存。',
        saved: '已保存，已请求重启 keymint（约 2–5 秒后生效）。',
        unchanged: '配置未变化，已请求重启 keymint。',
        random: '已保存 random；每次 keymint 重启都会生成新的 Boot Hash。',
        reboot: '已保存 auto。之前是 random，按模块文档需要完整重启设备才能恢复原始 Boot Hash。',
        fillDone: '已填入设备当前 Boot Hash，点击保存后生效。',
        loadFailed: '读取 Boot Hash 失败：%s',
        saveFailed: '保存 Boot Hash 失败：%s',
        helperMissing: '找不到 boot-hash.sh',
        configMissing: 'config.toml 不存在',
        noTrust: 'config.toml 中没有 [trust] 段',
        writeFailed: '写入 config.toml 失败',
        restartFailed: '配置已写入，但请求重启 keymint 失败；请重启设备',
        badMode: '助手参数错误',
        unknown: '未知错误',
      }
    }
    return {
      title: 'Custom Boot Hash',
      desc: 'Changes trust.vb_hash in config.toml. Accepts auto, random, or exactly 64 hex characters. Saving requests a keymint restart. Switching from random back to auto requires a full device reboot to recover the original Boot Hash.',
      current: 'Current setting',
      device: 'Device Boot Hash',
      unavailable: 'Unavailable',
      unset: 'Not loaded',
      placeholder: 'auto / random / 64 hex characters',
      save: 'Save',
      reset: 'Reset to auto',
      fill: 'Fill device value',
      loading: 'Reading the current Boot Hash…',
      saving: 'Saving and requesting a keymint restart…',
      invalid: 'Invalid format: enter auto, random, or exactly 64 hexadecimal characters',
      loaded: 'Current setting loaded. Edit the value and save.',
      saved: 'Saved; a keymint restart was requested (takes effect in about 2–5 seconds).',
      unchanged: 'Unchanged; a keymint restart was requested.',
      random: 'Saved random; every keymint restart generates a new Boot Hash.',
      reboot: 'Saved auto. The previous value was random, so a full device reboot is required to recover the original Boot Hash.',
      fillDone: 'Filled with the device Boot Hash. Click Save to apply.',
      loadFailed: 'Failed to read the Boot Hash: %s',
      saveFailed: 'Failed to save the Boot Hash: %s',
      helperMissing: 'boot-hash.sh was not found',
      configMissing: 'config.toml is missing',
      noTrust: 'config.toml has no [trust] section',
      writeFailed: 'Could not write config.toml',
      restartFailed: 'The setting was written, but requesting a keymint restart failed; reboot the device',
      badMode: 'Invalid helper arguments',
      unknown: 'Unknown error',
    }
  }

  function format(template, values) {
    var index = 0
    return template.replace(/%s/g, function () {
      return index < values.length ? String(values[index++]) : ''
    })
  }

  function normalize(value) {
    var result = String(value || '').replace(/\s+/g, '').toLowerCase()
    if (result.indexOf('0x') === 0) result = result.slice(2)
    return result
  }

  function isValid(value) {
    return value === 'auto' || value === 'random' || /^[0-9a-f]{64}$/.test(value)
  }

  function shellQuote(value) {
    return "'" + String(value).replace(/'/g, "'\\''") + "'"
  }

  function ksuExec(command, timeoutMs) {
    return new Promise(function (resolve) {
      if (!window.ksu || typeof window.ksu.exec !== 'function') {
        resolve(null)
        return
      }
      var callback = '__boot_hash_' + Date.now() + '_' +
        Math.random().toString(36).slice(2)
      var settled = false
      var timer = window.setTimeout(function () { finish(null) }, timeoutMs)

      function finish(result) {
        if (settled) return
        settled = true
        window.clearTimeout(timer)
        try { delete window[callback] } catch (_) { window[callback] = undefined }
        resolve(result)
      }

      window[callback] = function (errno, stdout, stderr) {
        finish({ errno: errno, stdout: stdout || '', stderr: stderr || '' })
      }
      try {
        window.ksu.exec(command, '{}', callback)
      } catch (_) {
        finish(null)
      }
    })
  }

  function section() {
    return document.getElementById(SECTION_ID)
  }

  function setStatus(message, tone) {
    var host = section()
    if (!host) return
    var status = host.querySelector('[data-boot-status]')
    if (!status) return
    status.textContent = message || ''
    status.classList.remove('is-error', 'is-success', 'is-warn')
    if (tone === 'error') status.classList.add('is-error')
    if (tone === 'success') status.classList.add('is-success')
    if (tone === 'warn') status.classList.add('is-warn')
  }

  function setBusy(next) {
    state.busy = next
    var host = section()
    if (!host) return
    var buttons = host.querySelectorAll('[data-boot-action]')
    for (var i = 0; i < buttons.length; i++) {
      buttons[i].disabled = next
    }
    if (!next) {
      var fill = host.querySelector('[data-boot-fill]')
      if (fill) fill.disabled = !state.device
    }
    var input = host.querySelector('[data-boot-input]')
    if (input) input.disabled = next
  }

  function clean(result, text) {
    if (!result) return text.unknown
    var raw = String(result.stderr || result.stdout || '')
    if (raw.indexOf('boot_hash_invalid') !== -1) return text.invalid
    if (raw.indexOf('boot_hash_config_missing') !== -1) return text.configMissing
    if (raw.indexOf('boot_hash_no_trust_section') !== -1) return text.noTrust
    if (raw.indexOf('boot_hash_write_failed') !== -1) return text.writeFailed
    if (raw.indexOf('boot_hash_restart_failed') !== -1) return text.restartFailed
    if (raw.indexOf('boot_hash_bad_mode') !== -1) return text.badMode
    if (raw.indexOf('boot-hash.sh') !== -1 || raw.indexOf('boot_hash.sh') !== -1) return text.helperMissing
    raw = raw.replace(/[\u0000-\u001f\u007f]/g, ' ').trim()
    return raw.slice(0, 400) || text.unknown
  }

  function updateView() {
    var host = section()
    if (!host) return
    var text = labels()
    var current = host.querySelector('[data-boot-current]')
    var device = host.querySelector('[data-boot-device]')
    var fill = host.querySelector('[data-boot-fill]')
    var input = host.querySelector('[data-boot-input]')
    if (current) current.textContent = state.current || text.unset
    if (device) device.textContent = state.device || text.unavailable
    if (fill) fill.disabled = state.busy || !state.device
    if (input && state.loaded) {
      input.value = state.draft !== null ? state.draft : state.current
    }
  }

  async function loadCurrent() {
    var text = labels()
    setBusy(true)
    setStatus(text.loading, 'normal')
    try {
      var command = '/system/bin/sh ' + shellQuote(HELPER) + ' get'
      var result = await ksuExec(command, 30000)
      if (!result || result.errno !== 0) {
        throw new Error(clean(result, text))
      }
      var report
      try {
        report = JSON.parse(String(result.stdout || '').trim())
      } catch (_) {
        throw new Error(text.unknown)
      }
      if (!report || typeof report.value !== 'string' ||
        typeof report.device !== 'string') {
        throw new Error(text.unknown)
      }
      state.current = report.value
      state.device = report.device
      state.loaded = true
      state.draft = null
      updateView()
      setStatus(text.loaded, 'normal')
    } catch (error) {
      var detail = error instanceof Error ? error.message : String(error)
      setStatus(format(text.loadFailed, [detail]), 'error')
    } finally {
      setBusy(false)
    }
  }

  async function save(explicitValue) {
    if (state.busy) return
    var text = labels()
    var host = section()
    if (!host) return
    var input = host.querySelector('[data-boot-input]')
    var value = normalize(explicitValue !== undefined ? explicitValue : (input ? input.value : ''))
    if (!isValid(value)) {
      setStatus(text.invalid, 'error')
      return
    }
    setBusy(true)
    setStatus(text.saving, 'normal')
    try {
      var command = '/system/bin/sh ' + shellQuote(HELPER) + ' set ' + shellQuote(value)
      var result = await ksuExec(command, 30000)
      if (!result || result.errno !== 0) {
        throw new Error(clean(result, text))
      }
      var report
      try {
        report = JSON.parse(String(result.stdout || '').trim())
      } catch (_) {
        throw new Error(text.unknown)
      }
      if (!report || report.ok !== true || typeof report.value !== 'string') {
        throw new Error(text.unknown)
      }
      state.current = report.value
      state.loaded = true
      state.draft = null
      if (input) input.value = report.value
      updateView()
      if (report.reboot_required) {
        setStatus(text.reboot, 'warn')
      } else if (report.previous === report.value) {
        setStatus(text.unchanged, 'success')
      } else if (report.value === 'random') {
        setStatus(text.random, 'warn')
      } else {
        setStatus(text.saved, 'success')
      }
    } catch (error) {
      var detail = error instanceof Error ? error.message : String(error)
      setStatus(format(text.saveFailed, [detail]), 'error')
    } finally {
      setBusy(false)
    }
  }

  function buildSection() {
    var text = labels()
    var wrapper = document.createElement('section')
    wrapper.id = SECTION_ID
    wrapper.className = 'boot-hash-section'
    wrapper.innerHTML =
      '<div class="boot-hash-title"></div>' +
      '<div class="m-card boot-hash-card">' +
        '<div class="boot-hash-body">' +
          '<div class="boot-hash-desc"></div>' +
          '<div class="boot-hash-row">' +
            '<span class="boot-hash-label"></span>' +
            '<code class="boot-hash-value" data-boot-current></code>' +
          '</div>' +
          '<div class="boot-hash-row">' +
            '<span class="boot-hash-label"></span>' +
            '<code class="boot-hash-value" data-boot-device></code>' +
          '</div>' +
          '<input class="boot-hash-input" type="text" spellcheck="false" ' +
            'autocapitalize="off" autocomplete="off" data-boot-input>' +
          '<div class="boot-hash-actions">' +
            '<button type="button" class="boot-hash-button boot-hash-button--primary" ' +
              'data-boot-action data-boot-save></button>' +
            '<button type="button" class="boot-hash-button" ' +
              'data-boot-action data-boot-reset></button>' +
            '<button type="button" class="boot-hash-button" ' +
              'data-boot-action data-boot-fill></button>' +
          '</div>' +
          '<div class="boot-hash-status" role="status" aria-live="polite" ' +
            'data-boot-status></div>' +
        '</div>' +
      '</div>'
    wrapper.querySelector('.boot-hash-title').textContent = text.title
    wrapper.querySelector('.boot-hash-desc').textContent = text.desc
    wrapper.querySelector('[data-boot-input]').placeholder = text.placeholder
    wrapper.querySelectorAll('.boot-hash-label')[0].textContent = text.current
    wrapper.querySelectorAll('.boot-hash-label')[1].textContent = text.device
    wrapper.querySelector('[data-boot-save]').textContent = text.save
    wrapper.querySelector('[data-boot-reset]').textContent = text.reset
    wrapper.querySelector('[data-boot-fill]').textContent = text.fill
    wrapper.querySelector('[data-boot-save]').addEventListener('click', function () { save() })
    wrapper.querySelector('[data-boot-reset]').addEventListener('click', function () {
      save('auto')
    })
    var input = wrapper.querySelector('[data-boot-input]')
    input.addEventListener('input', function () {
      state.draft = input.value
    })
    wrapper.querySelector('[data-boot-fill]').addEventListener('click', function () {
      if (!state.device) return
      input.value = state.device
      state.draft = state.device
      try {
        input.dispatchEvent(new Event('input', { bubbles: true }))
      } catch (_) {}
      setStatus(text.fillDone, 'normal')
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
      loadCurrent()
    } else {
      updateView()
    }
  }

  var observer = new MutationObserver(function () { ensureSection() })
  observer.observe(document.body, { childList: true, subtree: true })
  ensureSection()
  window.setInterval(ensureSection, 2000)
})()
