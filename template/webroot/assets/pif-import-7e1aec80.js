(function () {
  'use strict'

  var core = window.PifImportCore
  if (!core) return

  var SECTION_ID = 'pif-import-section'
  var OVERLAY_ID = 'pif-import-overlay'
  var PIF_IMPORT_SCRIPT = '/data/adb/modules/oh_my_keymint/pif-import.sh'
  var MAX_FILE_BYTES = 2 * 1024 * 1024
  var fileBusy = false
  var applyBusy = false
  var lastStatus = { text: '', error: false }
  var cleanupChooser = null

  function isChinese() {
    return (document.documentElement.lang || navigator.language || 'en')
      .toLowerCase().indexOf('zh') === 0
  }

  function labels() {
    if (isChinese()) {
      return {
        title: '本地指纹导入',
        desc: '支持 Props.zip、pif.prop、pif.json；选择设备后应用到 PIF，会重启 GMS 与 Play 商店。',
        pick: '选择文件',
        reading: '正在读取文件…',
        tooLarge: '文件超过 2 MB，无法导入。',
        noDevices: '文件中没有可解析的 PIF 指纹。',
        chooserTitle: '选择要应用的指纹',
        chooserCaption: '来自 %s，找到 %s 个指纹。',
        chooserSkipped: '已跳过 %s 个无法解析的文件。',
        applying: '正在应用并刷新服务…',
        cancel: '取消',
        applyFailed: '应用失败。',
        importOk: '已应用 %s（安全补丁 %s，初始 SDK %s）。已重启 GMS 与 Play 商店；关闭并重新打开 PIF 窗口可查看当前配置。',
        importOkNoSdk: '已应用 %s（安全补丁 %s）。已重启 GMS 与 Play 商店；关闭并重新打开 PIF 窗口可查看当前配置。',
        entryMeta: '产品 %s · 安全补丁 %s · 初始 SDK %s',
        entryMetaNoSdk: '产品 %s · 安全补丁 %s',
        errorPrefix: '导入失败：',
        validationFailed: '配置未通过 OMK 校验，已恢复原配置。',
        noDataDir: '无法访问 OMK 数据目录。',
        noBase64: '当前系统缺少 base64 命令。',
        shellPrefix: '导入脚本返回错误。',
      }
    }
    return {
      title: 'Import local fingerprint',
      desc: 'Supports Props.zip, pif.prop, and pif.json. Applying a profile restarts GMS and Play Store.',
      pick: 'Choose file',
      reading: 'Reading file…',
      tooLarge: 'The file is larger than 2 MB and cannot be imported.',
      noDevices: 'No readable PIF fingerprint was found in this file.',
      chooserTitle: 'Choose a fingerprint to apply',
      chooserCaption: 'From %s — %s fingerprint(s) found.',
      chooserSkipped: 'Skipped %s unreadable file(s).',
      applying: 'Applying and refreshing services…',
      cancel: 'Cancel',
      applyFailed: 'Unable to apply the fingerprint.',
      importOk: 'Applied %s (security patch %s, initial SDK %s). GMS and Play Store were restarted. Close and reopen the PIF window to see the current configuration.',
      importOkNoSdk: 'Applied %s (security patch %s). GMS and Play Store were restarted. Close and reopen the PIF window to see the current configuration.',
      entryMeta: 'Product %s · security patch %s · initial SDK %s',
      entryMetaNoSdk: 'Product %s · security patch %s',
      errorPrefix: 'Import failed: ',
      validationFailed: 'OMK rejected the profile; the previous configuration was restored.',
      noDataDir: 'Unable to access the OMK data directory.',
      noBase64: 'The system has no base64 command.',
      shellPrefix: 'The import script returned an error.',
    }
  }

  function format(template, values) {
    var index = 0
    return template.replace(/%s/g, function () {
      return index < values.length ? String(values[index++]) : ''
    })
  }

  function shellQuote(value) {
    return "'" + String(value).replace(/'/g, "'\\''") + "'"
  }

  function base64Utf8(value) {
    var bytes = new TextEncoder().encode(value)
    var binary = ''
    for (var i = 0; i < bytes.length; i++) binary += String.fromCharCode(bytes[i])
    return window.btoa(binary)
  }

  function ksuExec(command) {
    return new Promise(function (resolve) {
      if (!window.ksu || typeof window.ksu.exec !== 'function') {
        resolve(null)
        return
      }
      var callback = '__pif_import_' + Date.now() + '_' +
        Math.random().toString(36).slice(2)
      var settled = false
      var timer = window.setTimeout(function () {
        finish(null)
      }, 30000)

      function finish(result) {
        if (settled) return
        settled = true
        window.clearTimeout(timer)
        try { delete window[callback] } catch (_) { window[callback] = undefined }
        resolve(result)
      }

      window[callback] = function (errno, stdout, stderr) {
        finish({
          errno: errno,
          stdout: stdout || '',
          stderr: stderr || '',
        })
      }
      try {
        window.ksu.exec(command, '{}', callback)
      } catch (_) {
        finish(null)
      }
    })
  }

  function currentSection() {
    return document.getElementById(SECTION_ID)
  }

  function setStatus(text, error) {
    lastStatus = { text: text || '', error: !!error }
    var host = currentSection()
    if (!host) return
    var status = host.querySelector('[data-pif-import-status]')
    if (!status) return
    status.textContent = lastStatus.text
    status.classList.toggle('is-error', lastStatus.error)
  }

  function setPickDisabled(disabled) {
    var host = currentSection()
    if (!host) return
    var button = host.querySelector('[data-pif-import-pick]')
    if (button) button.disabled = disabled
  }

  function buildSection() {
    var text = labels()
    var section = document.createElement('div')
    section.id = SECTION_ID
    section.className = 'pif-import-card m-card'
    section.innerHTML =
      '<div class="pif-import-body">' +
        '<div class="pif-import-title"></div>' +
        '<div class="pif-import-desc"></div>' +
        '<div class="pif-import-actions">' +
          '<button type="button" class="pif-import-button" data-pif-import-pick></button>' +
        '</div>' +
        '<div class="pif-import-status" role="status" data-pif-import-status></div>' +
      '</div>'
    section.querySelector('.pif-import-title').textContent = text.title
    section.querySelector('.pif-import-desc').textContent = text.desc
    section.querySelector('[data-pif-import-pick]').textContent = text.pick
    section.querySelector('[data-pif-import-pick]')
      .addEventListener('click', pickFile)
    return section
  }

  function ensureSection() {
    var sheet = document.querySelector('.pif-sheet')
    if (!sheet) return
    if (document.getElementById(SECTION_ID)) return
    var section = buildSection()
    var host = sheet.parentElement || sheet.parentNode
    if (host) host.insertBefore(section, sheet)
    else sheet.insertBefore(section, sheet.firstChild)
    if (lastStatus.text) setStatus(lastStatus.text, lastStatus.error)
  }

  function pickFile() {
    if (fileBusy) return
    setStatus('', false)
    var input = document.createElement('input')
    input.type = 'file'
    input.accept = '*/*'
    input.setAttribute('aria-hidden', 'true')
    Object.assign(input.style, {
      position: 'fixed',
      width: '1px',
      height: '1px',
      opacity: '0',
      pointerEvents: 'none',
    })
    var pickerWasBackgrounded = false
    var cleanupTimer = null
    var settled = false

    function cleanup() {
      if (cleanupTimer !== null) window.clearTimeout(cleanupTimer)
      cleanupTimer = null
      window.removeEventListener('blur', onBlur)
      window.removeEventListener('focus', onFocus)
      window.removeEventListener('pageshow', onFocus)
      window.removeEventListener('pagehide', onBlur)
      document.removeEventListener('visibilitychange', onVisibility)
      input.remove()
    }

    function finish(file) {
      if (settled) return
      settled = true
      cleanup()
      if (file) void handleFile(file)
    }

    function scheduleCancel() {
      if (settled || !pickerWasBackgrounded) return
      if (cleanupTimer !== null) window.clearTimeout(cleanupTimer)
      cleanupTimer = window.setTimeout(function () {
        if (input.files && input.files[0]) finish(input.files[0])
        else finish(null)
      }, 2000)
    }

    function onBlur() { pickerWasBackgrounded = true }
    function onFocus() { scheduleCancel() }
    function onVisibility() {
      if (document.visibilityState === 'hidden') pickerWasBackgrounded = true
      else scheduleCancel()
    }

    input.addEventListener('change', function () {
      finish(input.files && input.files[0])
    }, { once: true })
    input.addEventListener('cancel', function () {
      finish(null)
    }, { once: true })
    document.body.appendChild(input)
    window.addEventListener('blur', onBlur)
    window.addEventListener('focus', onFocus)
    window.addEventListener('pageshow', onFocus)
    window.addEventListener('pagehide', onBlur)
    document.addEventListener('visibilitychange', onVisibility)
    try {
      input.click()
    } catch (_) {
      finish(null)
    }
  }

  async function handleFile(file) {
    var text = labels()
    if (file.size > MAX_FILE_BYTES) {
      setStatus(text.errorPrefix + text.tooLarge, true)
      return
    }
    fileBusy = true
    setPickDisabled(true)
    setStatus(text.reading, false)
    try {
      var bytes = new Uint8Array(await file.arrayBuffer())
      var result = await core.extractDevices(bytes, file.name)
      if (!result.devices.length) throw new Error(text.noDevices)
      setStatus('', false)
      openChooser(result.devices, file.name, result.skipped)
    } catch (error) {
      setStatus(text.errorPrefix + errorText(error), true)
    } finally {
      fileBusy = false
      setPickDisabled(false)
    }
  }

  function errorText(error) {
    var detail = error instanceof Error ? error.message : String(error)
    return detail.replace(/[\u0000-\u001f\u007f]/g, ' ').trim().slice(0, 400)
  }

  function errorForResult(result, text) {
    var raw = ''
    if (result) raw = String(result.stderr || result.stdout || '')
    if (raw.indexOf('pif_import_validation_failed') !== -1) return text.validationFailed
    if (raw.indexOf('pif_import_no_data_dir') !== -1) return text.noDataDir
    if (raw.indexOf('pif_import_no_base64') !== -1) return text.noBase64
    raw = raw.replace(/[\u0000-\u001f\u007f]/g, ' ').trim()
    return raw.slice(0, 400) || text.applyFailed
  }

  function entryMeta(device, text) {
    var values = [device.product, device.securityPatch]
    if (device.initialSdk !== undefined && device.initialSdk !== null) {
      return format(text.entryMeta, values.concat([device.initialSdk]))
    }
    return format(text.entryMetaNoSdk, values)
  }

  function openChooser(devices, sourceName, skipped) {
    closeChooser()
    var text = labels()
    var overlay = document.createElement('div')
    overlay.id = OVERLAY_ID
    overlay.className = 'pif-import-overlay'
    overlay.innerHTML =
      '<div class="pif-import-dialog" role="dialog" aria-modal="true" ' +
        'aria-labelledby="pif-import-dialog-title">' +
        '<div class="pif-import-dialog-header">' +
          '<div class="pif-import-dialog-title" id="pif-import-dialog-title"></div>' +
          '<div class="pif-import-dialog-caption"></div>' +
        '</div>' +
        '<div class="pif-import-list"></div>' +
        '<div class="pif-import-apply-status" role="status" aria-live="polite"></div>' +
        '<div class="pif-import-dialog-actions">' +
          '<button type="button" class="pif-import-cancel"></button>' +
        '</div>' +
      '</div>'
    overlay.querySelector('.pif-import-dialog-title').textContent = text.chooserTitle
    var caption = format(text.chooserCaption, [sourceName, devices.length])
    if (skipped > 0) caption += ' ' + format(text.chooserSkipped, [skipped])
    overlay.querySelector('.pif-import-dialog-caption').textContent = caption
    overlay.querySelector('.pif-import-cancel').textContent = text.cancel
    overlay.querySelector('.pif-import-cancel')
      .addEventListener('click', closeChooser)
    overlay.addEventListener('click', function (event) {
      if (event.target === overlay && !applyBusy) closeChooser()
    })

    var list = overlay.querySelector('.pif-import-list')
    devices.forEach(function (device) {
      var button = document.createElement('button')
      button.type = 'button'
      button.className = 'pif-import-entry'
      var title = document.createElement('span')
      title.className = 'pif-import-entry-title'
      title.textContent = device.model
      var meta = document.createElement('span')
      meta.className = 'pif-import-entry-meta'
      meta.textContent = entryMeta(device, text)
      var source = document.createElement('span')
      source.className = 'pif-import-entry-source'
      source.textContent = device.sourceName
      button.appendChild(title)
      button.appendChild(meta)
      button.appendChild(source)
      button.addEventListener('click', function () {
        void applyDevice(device, overlay)
      })
      list.appendChild(button)
    })

    function onKeydown(event) {
      if (event.key === 'Escape' && !applyBusy) closeChooser()
    }
    document.addEventListener('keydown', onKeydown)
    cleanupChooser = function () {
      document.removeEventListener('keydown', onKeydown)
    }
    document.body.appendChild(overlay)
  }

  function closeChooser() {
    var overlay = document.getElementById(OVERLAY_ID)
    if (overlay) overlay.remove()
    if (cleanupChooser) {
      cleanupChooser()
      cleanupChooser = null
    }
    applyBusy = false
  }

  async function applyDevice(device, overlay) {
    if (applyBusy) return
    applyBusy = true
    var text = labels()
    var status = overlay.querySelector('.pif-import-apply-status')
    var buttons = overlay.querySelectorAll('.pif-import-entry, .pif-import-cancel')
    buttons.forEach(function (button) { button.disabled = true })
    status.textContent = text.applying
    status.classList.remove('is-error')
    try {
      var encoded = base64Utf8(device.profileJson)
      var command = '/system/bin/sh ' + shellQuote(PIF_IMPORT_SCRIPT) + ' ' +
        shellQuote(encoded)
      var result = await ksuExec(command)
      if (!result || result.errno !== 0 ||
        result.stdout.indexOf('pif_import_ok') === -1) {
        throw new Error(errorForResult(result, text))
      }
      closeChooser()
      var values = [device.model, device.securityPatch]
      if (device.initialSdk !== undefined && device.initialSdk !== null) {
        setStatus(format(text.importOk, values.concat([device.initialSdk])), false)
      } else {
        setStatus(format(text.importOkNoSdk, values), false)
      }
    } catch (error) {
      applyBusy = false
      overlay.querySelectorAll('.pif-import-entry, .pif-import-cancel')
        .forEach(function (button) { button.disabled = false })
      status.textContent = errorText(error)
      status.classList.add('is-error')
    }
  }

  var observer = new MutationObserver(function () {
    ensureSection()
  })
  observer.observe(document.body, { childList: true, subtree: true })
  ensureSection()
  window.setInterval(ensureSection, 2000)
})()
