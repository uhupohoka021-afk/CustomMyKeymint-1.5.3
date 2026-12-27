(function () {
  'use strict'

  var SECTION_ID = 'takr-auto-section'
  var OVERLAY_ID = 'takr-repo-overlay'
  var HELPER = '/data/adb/modules/oh_my_keymint/keybox-takr-check.sh'
  var TAKR_ORIGIN = 'https://keybox.kowx712.cc'
  var CHUNK_SIZE = 45000
  var UNIFIED_KEY = 'omk_tools_unified_v1'
  var PANEL_IDS = {
    boothash: 'boot-hash-section',
    gki: 'gki-guard-section',
    bootguard: 'boot-guard-section',
  }

  function readUnifiedPref() {
    try {
      var v = window.localStorage.getItem(UNIFIED_KEY)
      return v === null ? true : v !== '0'
    } catch (_) {
      return true
    }
  }

  function saveUnifiedPref(val) {
    try { window.localStorage.setItem(UNIFIED_KEY, val ? '1' : '0') } catch (_) {}
  }

  var state = {
    enabled: true,
    loaded: false,
    busy: false,
    unified: readUnifiedPref(),
    openPanel: '',
    deviceBrand: '',
    deviceModel: '',
    deviceAndroid: '',
    deviceSdk: '',
    hwTee: '',
    hwStrongbox: '',
    hwRkpTee: '',
    hwRkpStrongbox: '',
    svcKeymint: '',
    svcInjector: '',
    localStatus: '',
    localSource: '',
    localLevel: '',
    localRemaining: 0,
    localRevocation: '',
    bestId: '',
    bestExpiry: '',
    bestSbId: '',
    bestSbExpiry: '',
    matchedId: '',
    matchedExpiry: '',
    matchedFormat: '',
    matchedRkp: '',
    matchedType: '',
    recommendedAction: '',
    lastCheck: '',
    hasNewer: false,
  }

  function isChinese() {
    return (document.documentElement.lang || navigator.language || 'en')
      .toLowerCase().indexOf('zh') === 0
  }

  function labels() {
    if (isChinese()) {
      return {
        title: '工具整合总控 · 机型与 TS 仓库',
        desc: '整合全部密钥管理、Play Integrity、Boot Hash、GKI/LKM 隐身与防不开机功能，自动匹配最适合本机的 TS 仓库密钥。',
        modeShowAll: '显示原版列表',
        modeUnified: '极简整合',
        toggle: '开启后台自动检测与到期/吊销提醒',
        deviceLabel: '当前机型',
        localLabel: '本地 Keybox',
        repoLabel: '本机匹配密钥',
        lastLabel: '上次检测',
        jumpTitle: '全部整合功能（点击直接调用或展开）：',
        grpKeybox: '密钥库与认证',
        grpIntegrity: 'Play Integrity 与兼容',
        grpAdvanced: '高级内核与保护面板（点击展开 / 收起）',
        checkNow: '重新检测',
        openRepo: '打开 TS 仓库',
        openRepoWithId: '一键换新 (TAKR %s)',
        openRepoSb: '升级 StrongBox 密钥 (TAKR %s)',
        jumpManager: '状态 / 备份 / 日志',
        jumpReplaceKb: '更换 Keybox',
        jumpOneTapKb: '一键更换密钥',
        jumpRkp: '远程密钥 (RKP)',
        jumpSoter: 'SOTER 本地身份',
        jumpPreset: '三绿预设',
        jumpPif: '伪装 PIF 指纹',
        jumpDuck: '鸭子 / 春秋 TEE 兼容',
        jumpGmsCache: '清除 GMS 缓存',
        jumpPatch: '设置安全补丁',
        jumpBootHash: '自定义 Boot Hash',
        jumpGki: 'GKI / LKM 内核隐身',
        jumpBootGuard: '防不开机保护',
        jumpTeeBest: '最长有效 (TAKR %s)',
        checking: '正在检测机型硬件、本地密钥与 TS 仓库…',
        installing: '正在从 TS 仓库下载并安装 Keybox…',
        installed: '已从 TS 仓库安装新 Keybox（已自动备份旧密钥，吊销状态：%s）。',
        installFailed: '安装失败：%s',
        checkFailed: '检测失败：%s',
        toggleSavedOn: '已开启后台自动检测与提醒。',
        toggleSavedOff: '已关闭后台自动检测与提醒。',
        statusOk: '正常（剩余约 %s 天）',
        statusExpiring: '即将过期（剩余不足 1 天）',
        statusExpired: '已过期',
        statusRevoked: '已被 Google 吊销',
        statusSuspended: '已被 Google 暂停',
        statusInvalid: '缺失或无效',
        srcHw: 'Google 硬件',
        srcRkp: 'Google RKP',
        srcUnknown: '未知来源',
        lvlSb: 'StrongBox',
        lvlTee: 'TEE',
        alertUrgent: '检测到当前 Keybox 异常（%s），建议立即点击下方主按钮前往 TS 仓库换新！',
        alertSbUpgrade: '本机支持 StrongBox，但当前密钥仅 TEE 级；已匹配 TS 仓库 StrongBox 密钥 TAKR %s，可一键升级。',
        alertRkpHint: '本机支持 RKP 远程配置，除 TS 仓库外也可点击“本机 RKP 签发”生成本机 RKP 密钥。',
        noBest: '暂无可用推荐（点重新检测）',
        unset: '未检测',
        repoDownloadErr: 'TS 仓库返回了无效下载地址。',
        jumpNotFound: '未找到对应的工具项，请切回工具页后重试。',
        jumpDisabled: '该项当前不可用（若为一键更换密钥，请先在「设置」中开启在线密钥库）。',
        badgeTeeOk: 'TEE 可用',
        badgeSbOk: 'StrongBox 可用',
        badgeSbNo: '无 StrongBox',
        badgeRkpOk: '支持本机 RKP',
        badgeRkpNo: '无本机 RKP',
        badgeSvcWarn: '服务未就绪',
      }
    }
    return {
      title: 'Unified Tools Hub · Device & TS Repo',
      desc: 'Combines all Keybox, Play Integrity, Boot Hash, GKI/LKM Guard, and Anti-Bootloop controls into one clean hub.',
      modeShowAll: 'Show Classic List',
      modeUnified: 'Unified Mode',
      toggle: 'Enable background check & expiry/revocation alerts',
      deviceLabel: 'Device',
      localLabel: 'Local Keybox',
      repoLabel: 'Matched Keybox',
      lastLabel: 'Last check',
      jumpTitle: 'All integrated tools (tap to launch or expand):',
      grpKeybox: 'Keybox & Attestation',
      grpIntegrity: 'Play Integrity & Compat',
      grpAdvanced: 'Advanced Kernel & Safety Panels (tap to expand / collapse)',
      checkNow: 'Re-detect',
      openRepo: 'Open TS Repo',
      openRepoWithId: 'Replace (TAKR %s)',
      openRepoSb: 'Upgrade StrongBox (TAKR %s)',
      jumpManager: 'Status / Backup / Logs',
      jumpReplaceKb: 'Change Keybox',
      jumpOneTapKb: 'One-Tap Keybox',
      jumpRkp: 'Remote Key (RKP)',
      jumpSoter: 'Local SOTER',
      jumpPreset: 'Integrity Preset',
      jumpPif: 'Spoof PIF',
      jumpDuck: 'Duck / Spring TEE',
      jumpGmsCache: 'Clear GMS Cache',
      jumpPatch: 'Security Patch',
      jumpBootHash: 'Custom Boot Hash',
      jumpGki: 'GKI / LKM Guard',
      jumpBootGuard: 'Anti-Bootloop',
      jumpTeeBest: 'Longest Valid (TAKR %s)',
      checking: 'Detecting device hardware, local Keybox, and TS Repo…',
      installing: 'Downloading and installing Keybox from TS Repo…',
      installed: 'Installed Keybox from TS Repo (previous backed up, revocation: %s).',
      installFailed: 'Install failed: %s',
      checkFailed: 'Detection failed: %s',
      toggleSavedOn: 'Background check & alerts enabled.',
      toggleSavedOff: 'Background check & alerts disabled.',
      statusOk: 'Valid (~%s day(s) left)',
      statusExpiring: 'Expiring soon (< 1 day)',
      statusExpired: 'Expired',
      statusRevoked: 'Revoked by Google',
      statusSuspended: 'Suspended by Google',
      statusInvalid: 'Missing or invalid',
      srcHw: 'Google HW',
      srcRkp: 'Google RKP',
      srcUnknown: 'Unknown',
      lvlSb: 'StrongBox',
      lvlTee: 'TEE',
      alertUrgent: 'Current Keybox needs attention (%s). Tap the primary button below to replace from TS Repo!',
      alertSbUpgrade: 'This device supports StrongBox, but the current Keybox is TEE-only. Matched TAKR %s is ready.',
      alertRkpHint: 'This device supports local RKP. You can also jump to Local RKP issuance below.',
      noBest: 'No match yet (tap Re-detect)',
      unset: 'Not checked',
      repoDownloadErr: 'TS Repo returned an invalid download URL.',
      jumpNotFound: 'Target tool item not found on Tools page.',
      jumpDisabled: 'This action is currently disabled (enable Online keybox repository in Settings if needed).',
      badgeTeeOk: 'TEE OK',
      badgeSbOk: 'StrongBox OK',
      badgeSbNo: 'No StrongBox',
      badgeRkpOk: 'Local RKP OK',
      badgeRkpNo: 'No Local RKP',
      badgeSvcWarn: 'Service Stopped',
    }
  }

  function fmt(tpl, val) {
    return tpl.replace('%s', String(val))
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
      var cb = '__takr_auto_' + Date.now() + '_' + Math.random().toString(36).slice(2)
      var done = false
      var timer = window.setTimeout(function () { finish(null) }, timeoutMs || 30000)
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
    state.deviceBrand = kv.device_brand || ''
    state.deviceModel = kv.device_model || ''
    state.deviceAndroid = kv.device_android || ''
    state.deviceSdk = kv.device_sdk || ''
    state.hwTee = kv.hw_tee || ''
    state.hwStrongbox = kv.hw_strongbox || ''
    state.hwRkpTee = kv.hw_rkp_tee || ''
    state.hwRkpStrongbox = kv.hw_rkp_strongbox || ''
    state.svcKeymint = kv.svc_keymint || ''
    state.svcInjector = kv.svc_injector || ''
    state.localStatus = kv.local_status || ''
    state.localSource = kv.local_source || ''
    state.localLevel = kv.local_level || ''
    state.localRemaining = parseInt(kv.local_remaining, 10) || 0
    state.localRevocation = kv.local_revocation || ''
    state.bestId = kv.best_id || ''
    state.bestExpiry = kv.best_expiry || ''
    state.bestSbId = kv.best_sb_id || ''
    state.bestSbExpiry = kv.best_sb_expiry || ''
    state.matchedId = kv.matched_id || kv.best_id || ''
    state.matchedExpiry = kv.matched_expiry || kv.best_expiry || ''
    state.matchedFormat = kv.matched_format || kv.best_format || ''
    state.matchedRkp = kv.matched_rkp || kv.best_rkp || ''
    state.matchedType = kv.matched_type || 'tee'
    state.recommendedAction = kv.recommended_action || ''
    state.lastCheck = kv.last_check || ''
    state.hasNewer = kv.has_newer === '1'
    state.loaded = true
  }

  function section() {
    return document.getElementById(SECTION_ID)
  }

  function setStatus(message, tone) {
    var host = section()
    if (!host) return
    var el = host.querySelector('[data-takr-status]')
    if (!el) return
    el.textContent = message || ''
    el.classList.remove('is-error', 'is-success')
    if (tone === 'error') el.classList.add('is-error')
    if (tone === 'success') el.classList.add('is-success')
  }

  function setBusy(next) {
    state.busy = next
    var host = section()
    if (!host) return
    var btns = host.querySelectorAll('[data-takr-action]')
    for (var i = 0; i < btns.length; i++) btns[i].disabled = next
    var cb = host.querySelector('[data-takr-toggle]')
    if (cb) cb.disabled = next
  }

  function formatLocalStatus(text) {
    var base
    switch (state.localStatus) {
      case 'ok':
        base = fmt(text.statusOk, Math.max(1, Math.floor(state.localRemaining / 86400)))
        break
      case 'expiring': base = text.statusExpiring; break
      case 'expired': base = text.statusExpired; break
      case 'revoked': base = text.statusRevoked; break
      case 'suspended': base = text.statusSuspended; break
      case 'invalid': base = text.statusInvalid; break
      default: return text.unset
    }
    var tags = []
    if (state.localLevel === 'strongbox') tags.push(text.lvlSb)
    else if (state.localLevel === 'tee') tags.push(text.lvlTee)
    if (state.localSource === 'google_hardware') tags.push(text.srcHw)
    else if (state.localSource === 'google_remote') tags.push(text.srcRkp)
    return tags.length ? (base + ' · ' + tags.join(' / ')) : base
  }

  function hasLocalRkp() {
    return state.hwRkpTee === 'available' || state.hwRkpStrongbox === 'available'
  }

  // Trigger native ToolsView rows by section & row index (language-independent).
  // Section 0: [0=keybox-manager]
  // Section 1: [0=installKeybox, 1=openKeyboxRepo, 2=rkp-sheet, 3=soter]
  // Section 2: [0=integrity-preset, 1=pif, 2=duck-compat, 3=gms-cache, 4=security-patch]
  function clickToolsRow(sectionIdx, rowIdx) {
    var sections = document.querySelectorAll('.tools-page .preference-section')
    if (!sections || sectionIdx >= sections.length) {
      setStatus(labels().jumpNotFound, 'error')
      return false
    }
    var sec = sections[sectionIdx]
    var rows = sec.querySelectorAll('.m-basic-component')
    if (!rows || rowIdx >= rows.length) {
      var card = sec.querySelector('.preference-card')
      rows = card ? card.children : null
    }
    if (!rows || rowIdx >= rows.length) {
      setStatus(labels().jumpNotFound, 'error')
      return false
    }
    var row = rows[rowIdx]
    if (row.disabled || row.getAttribute('aria-disabled') === 'true' || row.classList.contains('is-disabled')) {
      setStatus(labels().jumpDisabled, 'error')
      return false
    }
    row.click()
    return true
  }

  function syncPanelClasses() {
    var keys = ['boothash', 'gki', 'bootguard']
    keys.forEach(function (k) {
      var el = document.getElementById(PANEL_IDS[k])
      if (!el) return
      var want = state.openPanel === k
      if (el.classList.contains('takr-panel-open') !== want) {
        if (want) el.classList.add('takr-panel-open')
        else el.classList.remove('takr-panel-open')
      }
    })
  }

  function applyUnifiedMode() {
    var root = document.documentElement
    if (root) {
      var wantClassic = !state.unified
      if (root.classList.contains('takr-classic-mode') !== wantClassic) {
        if (wantClassic) root.classList.add('takr-classic-mode')
        else root.classList.remove('takr-classic-mode')
      }
    }
    syncPanelClasses()
    var host = section()
    if (host) {
      var modeBtn = host.querySelector('[data-takr-mode]')
      if (modeBtn) {
        var text = labels()
        var wantText = state.unified ? text.modeShowAll : text.modeUnified
        if (modeBtn.textContent !== wantText) modeBtn.textContent = wantText
      }
    }
  }

  function jumpToTarget(target, customTakrId) {
    if (target === 'takr') {
      openRepoOverlay(customTakrId || state.matchedId || state.bestId)
      return
    }
    if (target === 'manager') { clickToolsRow(0, 0); return }
    if (target === 'replace_kb') { clickToolsRow(1, 0); return }
    if (target === 'onetap_kb') { clickToolsRow(1, 1); return }
    if (target === 'rkp') { clickToolsRow(1, 2); return }
    if (target === 'soter') { clickToolsRow(1, 3); return }
    if (target === 'preset') { clickToolsRow(2, 0); return }
    if (target === 'pif') { clickToolsRow(2, 1); return }
    if (target === 'duck') { clickToolsRow(2, 2); return }
    if (target === 'gms_cache') { clickToolsRow(2, 3); return }
    if (target === 'patch') { clickToolsRow(2, 4); return }
    if (target === 'boothash' || target === 'gki' || target === 'bootguard') {
      var elId = PANEL_IDS[target]
      var panel = document.getElementById(elId)
      if (!panel) {
        setStatus(labels().jumpNotFound, 'error')
        return
      }
      if (state.unified) {
        state.openPanel = (state.openPanel === target) ? '' : target
        syncPanelClasses()
        var host = section()
        if (host) renderJumpChips(host, labels())
        if (!state.openPanel) return
      }
      panel.scrollIntoView({ behavior: 'smooth', block: 'start' })
      panel.classList.remove('takr-jump-highlight')
      void panel.offsetWidth
      panel.classList.add('takr-jump-highlight')
    }
  }

  function renderBadges(host, text) {
    var box = host.querySelector('[data-takr-badges]')
    if (!box) return
    box.innerHTML = ''
    var items = []
    if (state.hwTee === 'available') items.push({ t: text.badgeTeeOk, c: 'is-good' })
    if (state.hwStrongbox === 'available') items.push({ t: text.badgeSbOk, c: 'is-good' })
    else if (state.hwStrongbox === 'unavailable') items.push({ t: text.badgeSbNo, c: '' })
    if (hasLocalRkp()) items.push({ t: text.badgeRkpOk, c: 'is-good' })
    else if (state.hwRkpTee === 'unavailable') items.push({ t: text.badgeRkpNo, c: '' })
    if (state.svcKeymint === 'stopped' || state.svcInjector === 'stopped') {
      items.push({ t: text.badgeSvcWarn, c: 'is-warn' })
    }
    items.forEach(function (item) {
      var span = document.createElement('span')
      span.className = 'takr-auto-badge' + (item.c ? (' ' + item.c) : '')
      span.textContent = item.t
      box.appendChild(span)
    })
  }

  function renderJumpChips(host, text) {
    var box = host.querySelector('[data-takr-jumps]')
    if (!box) return
    box.innerHTML = ''

    var keyboxChips = []
    if (state.bestId && state.matchedId && state.bestId !== state.matchedId) {
      keyboxChips.push({
        label: fmt(text.jumpTeeBest, state.bestId),
        onClick: function () { jumpToTarget('takr', state.bestId) },
      })
    }
    keyboxChips.push(
      { label: text.jumpManager, onClick: function () { jumpToTarget('manager') } },
      { label: text.jumpReplaceKb, onClick: function () { jumpToTarget('replace_kb') } },
      { label: text.jumpOneTapKb, onClick: function () { jumpToTarget('onetap_kb') } },
      { label: text.jumpRkp, onClick: function () { jumpToTarget('rkp') }, rec: state.recommendedAction === 'rkp_issue' },
      { label: text.jumpSoter, onClick: function () { jumpToTarget('soter') } }
    )

    var integrityChips = [
      { label: text.jumpPreset, onClick: function () { jumpToTarget('preset') }, rec: state.recommendedAction === 'integrity_preset' },
      { label: text.jumpPif, onClick: function () { jumpToTarget('pif') } },
      { label: text.jumpDuck, onClick: function () { jumpToTarget('duck') } },
      { label: text.jumpGmsCache, onClick: function () { jumpToTarget('gms_cache') } },
      { label: text.jumpPatch, onClick: function () { jumpToTarget('patch') } },
    ]

    var advancedChips = [
      { label: text.jumpBootHash, onClick: function () { jumpToTarget('boothash') }, active: state.unified && state.openPanel === 'boothash' },
      { label: text.jumpGki, onClick: function () { jumpToTarget('gki') }, active: state.unified && state.openPanel === 'gki' },
      { label: text.jumpBootGuard, onClick: function () { jumpToTarget('bootguard') }, active: state.unified && state.openPanel === 'bootguard' },
    ]

    var groups = [
      { title: text.grpKeybox, items: keyboxChips },
      { title: text.grpIntegrity, items: integrityChips },
      { title: text.grpAdvanced, items: advancedChips },
    ]

    groups.forEach(function (g) {
      var wrap = document.createElement('div')
      wrap.className = 'takr-auto-jump-group'
      var lbl = document.createElement('div')
      lbl.className = 'takr-auto-group-label'
      lbl.textContent = g.title
      var row = document.createElement('div')
      row.className = 'takr-auto-jumps'
      g.items.forEach(function (c) {
        var btn = document.createElement('button')
        btn.type = 'button'
        btn.className = 'takr-auto-chip' + (c.active ? ' is-active' : (c.rec ? ' is-recommended' : ''))
        btn.textContent = c.label
        btn.addEventListener('click', c.onClick)
        row.appendChild(btn)
      })
      wrap.appendChild(lbl)
      wrap.appendChild(row)
      box.appendChild(wrap)
    })
  }

  function updateView() {
    var host = section()
    if (!host) return
    var text = labels()
    var cb = host.querySelector('[data-takr-toggle]')
    var deviceEl = host.querySelector('[data-takr-device]')
    var localEl = host.querySelector('[data-takr-local]')
    var repoEl = host.querySelector('[data-takr-repo]')
    var lastEl = host.querySelector('[data-takr-last]')
    var openBtn = host.querySelector('[data-takr-open]')
    var alertEl = host.querySelector('[data-takr-alert]')

    if (cb) cb.checked = state.enabled

    if (deviceEl) {
      var devParts = []
      if (state.deviceBrand || state.deviceModel) {
        var name = (state.deviceBrand && state.deviceModel && state.deviceModel.toLowerCase().indexOf(state.deviceBrand.toLowerCase()) === 0)
          ? state.deviceModel
          : [state.deviceBrand, state.deviceModel].filter(Boolean).join(' ')
        devParts.push(name)
      }
      if (state.deviceAndroid) {
        devParts.push('Android ' + state.deviceAndroid + (state.deviceSdk ? (' (SDK ' + state.deviceSdk + ')') : ''))
      }
      deviceEl.textContent = devParts.join(' · ') || text.unset
    }

    var localStr = formatLocalStatus(text)
    if (localEl) localEl.textContent = localStr

    if (repoEl) {
      if (state.matchedId) {
        var parts = ['TAKR ' + state.matchedId]
        parts.push(state.matchedType === 'strongbox' ? 'StrongBox' : 'TEE')
        if (state.matchedExpiry) parts.push(state.matchedExpiry.slice(0, 10))
        if (state.matchedFormat) parts.push(state.matchedFormat.toUpperCase())
        if (state.matchedRkp === 'true') parts.push('RKP')
        repoEl.textContent = parts.join(' · ')
      } else {
        repoEl.textContent = text.noBest
      }
    }

    if (lastEl) lastEl.textContent = state.lastCheck || text.unset

    if (openBtn) {
      if (state.recommendedAction === 'takr_strongbox' && state.matchedId) {
        openBtn.textContent = fmt(text.openRepoSb, state.matchedId)
      } else if (state.matchedId) {
        openBtn.textContent = fmt(text.openRepoWithId, state.matchedId)
      } else {
        openBtn.textContent = text.openRepo
      }
    }

    if (alertEl) {
      alertEl.classList.remove('is-info')
      if (state.localStatus && state.localStatus !== 'ok') {
        alertEl.textContent = fmt(text.alertUrgent, localStr)
      } else if (state.recommendedAction === 'takr_strongbox' && state.matchedId) {
        alertEl.classList.add('is-info')
        alertEl.textContent = fmt(text.alertSbUpgrade, state.matchedId)
      } else if (state.recommendedAction === 'rkp_issue') {
        alertEl.classList.add('is-info')
        alertEl.textContent = text.alertRkpHint
      } else {
        alertEl.textContent = ''
      }
    }

    renderBadges(host, text)
    renderJumpChips(host, text)
  }

  async function loadStatus() {
    var res = await ksuExec('/system/bin/sh ' + shellQuote(HELPER) + ' status', 15000)
    if (res && res.errno === 0) {
      applyKv(parseKv(res.stdout))
      updateView()
      if (!state.lastCheck || !state.deviceModel) {
        void runCheck()
      }
    }
  }

  async function runCheck() {
    if (state.busy) return
    var text = labels()
    setBusy(true)
    setStatus(text.checking, 'normal')
    try {
      var res = await ksuExec('/system/bin/sh ' + shellQuote(HELPER) + ' force', 30000)
      if (!res || res.errno !== 0) {
        throw new Error((res && (res.stderr || res.stdout)) || 'unknown')
      }
      applyKv(parseKv(res.stdout))
      updateView()
      setStatus('', 'normal')
    } catch (err) {
      setStatus(fmt(text.checkFailed, err instanceof Error ? err.message : String(err)), 'error')
    } finally {
      setBusy(false)
    }
  }

  async function toggleEnabled(checked) {
    if (state.busy) return
    var text = labels()
    setBusy(true)
    try {
      var val = checked ? '1' : '0'
      var res = await ksuExec('/system/bin/sh ' + shellQuote(HELPER) + ' set-enabled ' + val, 15000)
      if (!res || res.errno !== 0) throw new Error((res && res.stderr) || 'failed')
      state.enabled = checked
      updateView()
      setStatus(checked ? text.toggleSavedOn : text.toggleSavedOff, 'success')
    } catch (err) {
      updateView()
      setStatus(fmt(text.checkFailed, err instanceof Error ? err.message : String(err)), 'error')
    } finally {
      setBusy(false)
    }
  }

  function bytesToBase64(bytes) {
    var binary = ''
    for (var i = 0; i < bytes.length; i++) binary += String.fromCharCode(bytes[i])
    return window.btoa(binary)
  }

  async function installFromUrl(downloadUrl) {
    var text = labels()
    var parsed
    try {
      parsed = new URL(downloadUrl, TAKR_ORIGIN)
    } catch (_) {
      setStatus(text.repoDownloadErr, 'error')
      return
    }
    if (parsed.origin !== TAKR_ORIGIN) {
      setStatus(text.repoDownloadErr, 'error')
      return
    }

    setBusy(true)
    setStatus(text.installing, 'normal')
    try {
      var resp = await fetch(parsed.href, { credentials: 'omit', cache: 'no-store' })
      if (!resp.ok) throw new Error('HTTP ' + resp.status)
      var bytes = new Uint8Array(await resp.arrayBuffer())
      if (!bytes.byteLength) throw new Error('empty keybox')
      var b64 = bytesToBase64(bytes)
      var chunks = []
      for (var i = 0; i < b64.length; i += CHUNK_SIZE) {
        chunks.push(shellQuote(b64.slice(i, i + CHUNK_SIZE)))
      }
      var cmd = '/system/bin/sh ' + shellQuote(HELPER) + ' install-b64 ' + chunks.join(' ')
      var res = await ksuExec(cmd, 30000)
      if (!res || res.errno !== 0) {
        throw new Error((res && (res.stderr || res.stdout)) || 'install failed')
      }
      var rev = (res.stdout.trim().split('\t')[1] || 'unknown')
      setStatus(fmt(text.installed, rev), 'success')
      setBusy(false)
      void runCheck()
    } catch (err) {
      setStatus(fmt(text.installFailed, err instanceof Error ? err.message : String(err)), 'error')
      setBusy(false)
    }
  }

  function openRepoOverlay(targetId) {
    var existing = document.getElementById(OVERLAY_ID)
    if (existing) existing.remove()

    var focusId = targetId || state.matchedId || state.bestId
    var lang = isChinese() ? 'zh-CN' : 'en'
    var url = TAKR_ORIGIN + '/' + lang + (focusId ? ('?id=' + encodeURIComponent(focusId)) : '')

    var overlay = document.createElement('div')
    overlay.id = OVERLAY_ID
    overlay.className = 'takr-repo-overlay'

    var frame = document.createElement('iframe')
    frame.src = url
    frame.allow = 'clipboard-read *; clipboard-write *'

    var closeBtn = document.createElement('button')
    closeBtn.type = 'button'
    closeBtn.className = 'takr-repo-close'
    closeBtn.textContent = '×'

    var handshakeTimer = null
    function onKeyDown(ev) {
      if (ev.key === 'Escape') cleanup()
    }
    function cleanup() {
      if (handshakeTimer !== null) {
        window.clearInterval(handshakeTimer)
        handshakeTimer = null
      }
      window.removeEventListener('message', onMessage)
      window.removeEventListener('keydown', onKeyDown)
      overlay.remove()
    }

    function sendHandshake() {
      try {
        if (frame.contentWindow) frame.contentWindow.postMessage({ type: 'handshake' }, TAKR_ORIGIN)
      } catch (_) {}
    }

    function onMessage(event) {
      if (event.origin !== TAKR_ORIGIN || event.source !== frame.contentWindow) return
      var data = event.data
      if (!data || typeof data !== 'object') return
      if (data.type === 'handshake_ack') {
        if (handshakeTimer !== null) {
          window.clearInterval(handshakeTimer)
          handshakeTimer = null
        }
        return
      }
      if (data.type === 'download' && typeof data.url === 'string' && data.url) {
        var targetUrl = data.url
        cleanup()
        void installFromUrl(targetUrl)
      } else if (data.type === 'error') {
        cleanup()
        setStatus(labels().repoDownloadErr, 'error')
      }
    }

    frame.addEventListener('load', function () {
      sendHandshake()
      if (handshakeTimer !== null) window.clearInterval(handshakeTimer)
      handshakeTimer = window.setInterval(sendHandshake, 500)
    })
    closeBtn.addEventListener('click', cleanup)
    window.addEventListener('message', onMessage)
    window.addEventListener('keydown', onKeyDown)

    overlay.appendChild(frame)
    overlay.appendChild(closeBtn)
    document.body.appendChild(overlay)
  }

  function buildSection() {
    var text = labels()
    var wrapper = document.createElement('section')
    wrapper.id = SECTION_ID
    wrapper.className = 'takr-auto-section'
    wrapper.innerHTML =
      '<div class="takr-auto-header">' +
        '<div class="takr-auto-title"></div>' +
        '<button type="button" class="takr-mode-btn" data-takr-mode></button>' +
      '</div>' +
      '<div class="m-card takr-auto-card">' +
        '<div class="takr-auto-body">' +
          '<div class="takr-auto-alert" data-takr-alert></div>' +
          '<div class="takr-auto-desc"></div>' +
          '<div class="takr-auto-badges" data-takr-badges></div>' +
          '<label class="takr-auto-toggle-row">' +
            '<span class="takr-auto-toggle-label"></span>' +
            '<input type="checkbox" data-takr-toggle>' +
          '</label>' +
          '<div class="takr-auto-row">' +
            '<span class="takr-auto-label"></span>' +
            '<code class="takr-auto-value" data-takr-device></code>' +
          '</div>' +
          '<div class="takr-auto-row">' +
            '<span class="takr-auto-label"></span>' +
            '<code class="takr-auto-value" data-takr-local></code>' +
          '</div>' +
          '<div class="takr-auto-row">' +
            '<span class="takr-auto-label"></span>' +
            '<code class="takr-auto-value" data-takr-repo></code>' +
          '</div>' +
          '<div class="takr-auto-row">' +
            '<span class="takr-auto-label"></span>' +
            '<code class="takr-auto-value" data-takr-last></code>' +
          '</div>' +
          '<div class="takr-auto-actions">' +
            '<button type="button" class="takr-auto-button takr-auto-button--primary" data-takr-action data-takr-open></button>' +
            '<button type="button" class="takr-auto-button" data-takr-action data-takr-check></button>' +
          '</div>' +
          '<div class="takr-auto-jump-title"></div>' +
          '<div class="takr-auto-groups" data-takr-jumps></div>' +
          '<div class="takr-auto-status" role="status" aria-live="polite" data-takr-status></div>' +
        '</div>' +
      '</div>'

    wrapper.querySelector('.takr-auto-title').textContent = text.title
    wrapper.querySelector('[data-takr-mode]').textContent = state.unified ? text.modeShowAll : text.modeUnified
    wrapper.querySelector('.takr-auto-desc').textContent = text.desc
    wrapper.querySelector('.takr-auto-toggle-label').textContent = text.toggle
    wrapper.querySelector('.takr-auto-jump-title').textContent = text.jumpTitle
    var lbls = wrapper.querySelectorAll('.takr-auto-label')
    lbls[0].textContent = text.deviceLabel
    lbls[1].textContent = text.localLabel
    lbls[2].textContent = text.repoLabel
    lbls[3].textContent = text.lastLabel
    wrapper.querySelector('[data-takr-open]').textContent = text.openRepo
    wrapper.querySelector('[data-takr-check]').textContent = text.checkNow

    wrapper.querySelector('[data-takr-mode]').addEventListener('click', function () {
      state.unified = !state.unified
      if (!state.unified) state.openPanel = ''
      saveUnifiedPref(state.unified)
      applyUnifiedMode()
      renderJumpChips(wrapper, labels())
    })
    wrapper.querySelector('[data-takr-toggle]').addEventListener('change', function (e) {
      void toggleEnabled(!!e.target.checked)
    })
    wrapper.querySelector('[data-takr-check]').addEventListener('click', function () {
      void runCheck()
    })
    wrapper.querySelector('[data-takr-open]').addEventListener('click', function () {
      jumpToTarget('takr')
    })
    return wrapper
  }

  function toolsContainer() {
    return document.getElementById('tools-enhance') || document.querySelector('.tools-page')
  }

  var observer = null
  var ensureTimer = null

  function startObserve() {
    if (observer && document.body) {
      observer.observe(document.body, { childList: true, subtree: true })
    }
  }

  function ensureSection() {
    ensureTimer = null
    if (observer) observer.disconnect()
    try {
      var existing = section()
      var container = toolsContainer()
      if (!container) return
      if (existing) {
        if (existing.parentNode !== container) container.appendChild(existing)
        applyUnifiedMode()
        return
      }
      var wrapper = buildSection()
      container.appendChild(wrapper)
      applyUnifiedMode()
      renderJumpChips(wrapper, labels())
      if (!state.loaded) {
        void loadStatus()
      } else {
        updateView()
      }
    } catch (_) {
    } finally {
      startObserve()
    }
  }

  function scheduleEnsure() {
    if (ensureTimer !== null) return
    ensureTimer = window.setTimeout(ensureSection, 0)
  }

  // Sync html.takr-classic-mode immediately before first paint.
  try {
    if (!state.unified && document.documentElement) {
      document.documentElement.classList.add('takr-classic-mode')
    }
  } catch (_) {}

  observer = new MutationObserver(function () { scheduleEnsure() })
  startObserve()
  ensureSection()
  window.setInterval(ensureSection, 2000)
})()
