(function () {
  'use strict'

  var SECTION_ID = 'gki-guard-section'
  var HELPER = '/data/adb/modules/oh_my_keymint/gki-guard.sh'

  var state = {
    loaded: false,
    busy: false,
    enabled: false,
    cmdline: false,
    maps: true,
    uname: false,
    paths: false,
    lkm: false,
    isGki: false,
    kernelProfile: '',
    gkiAllowed: false,
    kmi: '',
    unameR: '',
    rootImpl: '',
    rootMode: '',
    driverMode: '',
    susfsKernel: false,
    susfsSource: '',
    susfsBin: '',
    susfsKsud: '',
    susfsKsudType: '',
    susfsFinasuOwn: '',
    susfsBinStale: '',
    susfsVer: '',
    hasKpm: false,
    cmdlineLeak: '',
    unameLeak: '',
    lkmFile: '',
    lkmVermagic: '',
    lkmKmi: '',
    lkmMatch: '',
    lkmLoaded: false,
    lastApplied: '',
  }

  function isChinese() {
    return (document.documentElement.lang || navigator.language || 'en')
      .toLowerCase().indexOf('zh') === 0
  }

  function labels() {
    if (isChinese()) {
      return {
        title: 'GKI / LKM 共用内核隐身与联动',
        desc: '自动识别 GKI / LKM 运行模式、内核 KMI、SUSFS 版本与 omk_gki_hide.ko 版本。若你已安装独立 SUSFS 模块，建议保持默认关闭或仅按需勾选 maps，避免重复覆盖 SUSFS 配置导致白屏冲突。',
        kmiLabel: '内核 / KMI',
        envLabel: 'Root / 驱动模式',
        appliedLabel: '上次生效项',
        optEnabled: '开机自动应用 GKI/LKM 隐身',
        optCmdline: '1. [仅 GKI] /proc/cmdline 绿锁与 Boot Hash 伪装',
        optMaps: '2. [仅 GKI] 隐藏 OMK 注入内存映射 (maps)',
        optUname: '3. [仅 GKI] 清理 uname -r (-dirty/-ksu) 特征',
        optPaths: '4. [仅 GKI] 内核 VFS 隐藏 /data/adb/omk',
        optLkm: '5. [LKM] 独立驱动加载 (omk_gki_hide.ko)',
        applyNow: '立即应用隐身',
        redetect: '重新检测',
        applying: '正在应用对应模式内核隐身…',
        detecting: '正在检测 GKI/LKM 与 SUSFS 版本…',
        appliedOk: '已应用：%s',
        appliedNone: '未检测到可应用项（LKM 模式已锁定禁用 GKI 专属项；如需 LKM 驱动请放对应 KMI 的 omk_gki_hide.ko）。',
        appliedBuiltinNoCli: '已检测到内核内置 SUSFS，但未检出可用的 ksu_susfs、SukiSU、BakaSU 或 FinaSU 内置 ksud 通道；请确认使用支持 susfs 的管理器或安装匹配的 ksu_susfs。',
        appliedFinasuExternal: '检测到 FinaSU 内置 SUSFS，但当前处于外部接管（external）模式且未安装 ksu_susfs；请在 FinaSU 管理器切回内置接管即可免模块直接使用。',
        appliedCliIncompatible: '已检测到内核内置 SUSFS，但检出的 ksu_susfs 工具与当前内核 ABI 不兼容，请更新与内核版本匹配的 ksu_susfs。',
        appliedGkiNoDriver: '当前为 GKI 模式，但未检测到可用的 SUSFS 工具或对应 KMI 的 omk_gki_hide.ko。',
        appliedNoop: '当前勾选项已满足条件，无需重复变更。',
        failed: '执行失败：%s',
        lkmBlocked: '当前为 LKM / 非 GKI 模式，不允许开启 GKI 专属功能。',
        nonGki: '非 GKI 内核',
        badgeGki: 'GKI %s',
        badgeGkiLocked: 'LKM 模式 · GKI 项已禁用',
        badgeSusfs: 'SUSFS %s',
        badgeSusfsFinasu: 'FinaSU 内置 SUSFS %s',
        badgeSusfsFinasuReady: 'FinaSU 内置 SUSFS',
        badgeSusfsSukisu: 'SukiSU 内置 SUSFS %s',
        badgeSusfsSukisuReady: 'SukiSU 内置 SUSFS',
        badgeSusfsBakasu: 'BakaSU 内置 SUSFS %s',
        badgeSusfsBakasuReady: 'BakaSU 内置 SUSFS',
        badgeSusfsReady: 'SUSFS 已就绪',
        badgeSusfsBuiltin: 'SUSFS 内核内置',
        badgeSusfsBuiltinVer: 'SUSFS %s · 内核内置',
        badgeSusfsNoCli: '缺 ksu_susfs 工具',
        badgeSusfsCliBad: 'ksu_susfs 不兼容',
        badgeNoSusfs: '未检测到 SUSFS',
        badgeKpm: '支持 KPM',
        badgeClLeak: 'cmdline 暴露解锁',
        badgeClClean: 'cmdline 正常',
        badgeUnLeak: 'uname 含特征词',
        badgeUnClean: 'uname 干净',
        badgeLkmOk: 'LKM 已加载',
        badgeLkmReady: 'LKM 就绪 %s',
        badgeLkmMismatch: 'LKM KMI 不匹配 (%s)',
        modeDual: 'GKI (SUSFS) + LKM 备用',
        modeSusfs: 'GKI (SUSFS) 模式',
        modeSusfsBuiltin: 'GKI (内核内置 SUSFS · 缺 CLI 工具)',
        modeSusfsBuiltinLkm: 'GKI (内核内置 SUSFS) + LKM 驱动',
        modeGkiLkm: 'GKI + LKM 独立驱动模式',
        modeLkm: 'LKM 独立驱动模式（GKI 项已禁用）',
        modeLkmUserspace: 'LKM 通用模式（GKI 项已禁用）',
        modeUserspace: '通用用户态模式',
        susfsBuiltinShort: '内核内置',
        susfsAvailShort: '可用',
      }
    }
    return {
      title: 'GKI / LKM Coexistent Kernel Guard',
      desc: 'Detects GKI/LKM Root mode, KMI, SUSFS version, and omk_gki_hide.ko vermagic. Coordinates SUSFS and LKM safely without duplicate hooks.',
      kmiLabel: 'Kernel / KMI',
      envLabel: 'Root / Driver',
      appliedLabel: 'Last applied',
      optEnabled: 'Auto-apply GKI/LKM guard on boot',
      optCmdline: '1. [GKI only] Spoof /proc/cmdline',
      optMaps: '2. [GKI only] Hide OMK memory maps',
      optUname: '3. [GKI only] Sanitize uname -r',
      optPaths: '4. [GKI only] VFS hide /data/adb/omk',
      optLkm: '5. [LKM] Standalone driver (omk_gki_hide.ko)',
      applyNow: 'Apply Guard Now',
      redetect: 'Re-detect',
      applying: 'Applying profile kernel guard…',
      detecting: 'Detecting GKI/LKM & SUSFS versions…',
      appliedOk: 'Applied: %s',
      appliedNone: 'Nothing applied (GKI features are locked in LKM mode).',
      appliedBuiltinNoCli: 'Built-in kernel SUSFS detected, but no usable ksu_susfs, SukiSU, BakaSU, or FinaSU built-in ksud control was found.',
      appliedFinasuExternal: 'FinaSU SUSFS is in external ownership mode with no ksu_susfs binary. Switch FinaSU back to built-in mode to apply without an external module.',
      appliedCliIncompatible: 'Built-in kernel SUSFS detected, but the found ksu_susfs binary is incompatible with the kernel ABI. Update ksu_susfs to match.',
      appliedGkiNoDriver: 'GKI mode active, but no usable SUSFS tool or matching omk_gki_hide.ko was found.',
      appliedNoop: 'Selected protections are already clean or no changes were needed.',
      failed: 'Failed: %s',
      lkmBlocked: 'GKI-only features are blocked in LKM / non-GKI mode.',
      nonGki: 'Non-GKI kernel',
      badgeGki: 'GKI %s',
      badgeGkiLocked: 'LKM Mode · GKI Locked',
      badgeSusfs: 'SUSFS %s',
      badgeSusfsFinasu: 'FinaSU SUSFS %s',
      badgeSusfsFinasuReady: 'FinaSU SUSFS Ready',
      badgeSusfsSukisu: 'SukiSU SUSFS %s',
      badgeSusfsSukisuReady: 'SukiSU SUSFS Ready',
      badgeSusfsBakasu: 'BakaSU SUSFS %s',
      badgeSusfsBakasuReady: 'BakaSU SUSFS Ready',
      badgeSusfsReady: 'SUSFS Ready',
      badgeSusfsBuiltin: 'SUSFS Built-in',
      badgeSusfsBuiltinVer: 'SUSFS %s · Built-in',
      badgeSusfsNoCli: 'No ksu_susfs CLI',
      badgeSusfsCliBad: 'ksu_susfs Incompatible',
      badgeNoSusfs: 'No SUSFS',
      badgeKpm: 'KPM Ready',
      badgeClLeak: 'cmdline unlocked',
      badgeClClean: 'cmdline clean',
      badgeUnLeak: 'uname dirty/ksu',
      badgeUnClean: 'uname clean',
      badgeLkmOk: 'LKM Loaded',
      badgeLkmReady: 'LKM Ready %s',
      badgeLkmMismatch: 'LKM KMI Mismatch (%s)',
      modeDual: 'GKI (SUSFS) + LKM Standby',
      modeSusfs: 'GKI (SUSFS) Mode',
      modeSusfsBuiltin: 'GKI (Built-in SUSFS · No CLI)',
      modeSusfsBuiltinLkm: 'GKI (Built-in SUSFS) + LKM',
      modeGkiLkm: 'GKI + LKM Driver Mode',
      modeLkm: 'LKM Driver Mode (GKI locked)',
      modeLkmUserspace: 'LKM Userspace Mode (GKI locked)',
      modeUserspace: 'Userspace Mode',
      susfsBuiltinShort: 'built-in',
      susfsAvailShort: 'available',
    }
  }

  function fmt(t, v) { return t.replace('%s', String(v)) }
  function shellQuote(v) { return "'" + String(v).replace(/'/g, "'\\''") + "'" }

  function ksuExec(command, timeoutMs) {
    return new Promise(function (resolve) {
      if (!window.ksu || typeof window.ksu.exec !== 'function') {
        resolve(null)
        return
      }
      var cb = '__gki_guard_' + Date.now() + '_' + Math.random().toString(36).slice(2)
      var done = false
      var timer = window.setTimeout(function () { finish(null) }, timeoutMs || 25000)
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
    if (kv.cmdline === '0' || kv.cmdline === '1') state.cmdline = kv.cmdline === '1'
    if (kv.maps === '0' || kv.maps === '1') state.maps = kv.maps === '1'
    if (kv.uname === '0' || kv.uname === '1') state.uname = kv.uname === '1'
    if (kv.paths === '0' || kv.paths === '1') state.paths = kv.paths === '1'
    if (kv.lkm === '0' || kv.lkm === '1') state.lkm = kv.lkm === '1'
    state.isGki = kv.is_gki === '1'
    state.kernelProfile = kv.kernel_profile || ''
    state.gkiAllowed = kv.gki_allowed === '1'
    state.kmi = kv.kmi || ''
    state.unameR = kv.uname_r || ''
    state.rootImpl = kv.root_impl || ''
    state.rootMode = kv.root_mode || ''
    state.driverMode = kv.driver_mode || ''
    state.susfsBin = kv.susfs_bin || ''
    state.susfsKsud = kv.susfs_ksud || ''
    state.susfsKsudType = kv.susfs_ksud_type || ''
    state.susfsFinasuOwn = kv.susfs_finasu_own || ''
    state.susfsBinStale = kv.susfs_bin_stale || ''
    state.susfsSource = kv.susfs_source || ''
    state.susfsVer = kv.susfs_ver || ''
    state.susfsKernel = kv.susfs_kernel === '1' || (kv.susfs_kernel !== '0' && !!state.susfsVer)
    state.hasKpm = kv.has_kpm === '1'
    state.cmdlineLeak = kv.cmdline_leak || ''
    state.unameLeak = kv.uname_leak || ''
    state.lkmFile = kv.lkm_file || ''
    state.lkmVermagic = kv.lkm_vermagic || ''
    state.lkmKmi = kv.lkm_kmi || ''
    state.lkmMatch = kv.lkm_match || ''
    state.lkmLoaded = kv.lkm_loaded === '1'
    state.lastApplied = kv.last_applied || ''
    state.loaded = true
  }

  function section() { return document.getElementById(SECTION_ID) }

  function setStatus(msg, tone) {
    var host = section()
    if (!host) return
    var el = host.querySelector('[data-gki-status]')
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
    var items = host.querySelectorAll('[data-gki-action], [data-gki-opt]')
    for (var i = 0; i < items.length; i++) {
      var opt = items[i].getAttribute('data-gki-opt')
      var lockedGki = !state.gkiAllowed && (opt === 'cmdline' || opt === 'maps' || opt === 'uname' || opt === 'paths')
      items[i].disabled = next || lockedGki
    }
  }

  function updateView() {
    var host = section()
    if (!host) return
    var text = labels()

    var badges = host.querySelector('[data-gki-badges]')
    if (badges) {
      badges.innerHTML = ''
      var list = []
      if (state.rootImpl && state.rootImpl !== 'unknown') {
        var rBadge = state.rootImpl + (state.rootMode && state.rootMode !== 'unknown' ? (' · ' + state.rootMode) : '')
        list.push({ t: rBadge, c: 'is-good' })
      }
      if (state.isGki && state.kmi) list.push({ t: fmt(text.badgeGki, state.kmi), c: 'is-good' })
      else if (state.loaded) list.push({ t: text.nonGki, c: '' })
      if (state.loaded && !state.gkiAllowed) list.push({ t: text.badgeGkiLocked, c: 'is-warn' })
      if (state.gkiAllowed && state.susfsKernel) {
        var hasExplicitVer = !!state.susfsVer && state.susfsVer !== 'available' && state.susfsVer !== 'builtin'
        if (state.susfsBin) {
          list.push({ t: hasExplicitVer ? fmt(text.badgeSusfs, state.susfsVer) : text.badgeSusfsReady, c: 'is-good' })
        } else if (state.susfsKsud) {
          var isSukisu = state.susfsKsudType === 'sukisu' || state.susfsSource.indexOf('sukisu') === 0
          var isBakasu = state.susfsKsudType === 'bakasu' || state.susfsSource.indexOf('bakasu') === 0
          var ksudBadge = isSukisu
            ? (hasExplicitVer ? fmt(text.badgeSusfsSukisu, state.susfsVer) : text.badgeSusfsSukisuReady)
            : (isBakasu
              ? (hasExplicitVer ? fmt(text.badgeSusfsBakasu, state.susfsVer) : text.badgeSusfsBakasuReady)
              : (hasExplicitVer ? fmt(text.badgeSusfsFinasu, state.susfsVer) : text.badgeSusfsFinasuReady))
          list.push({ t: ksudBadge, c: 'is-good' })
        } else {
          list.push({
            t: hasExplicitVer ? fmt(text.badgeSusfsBuiltinVer, state.susfsVer) : text.badgeSusfsBuiltin,
            c: 'is-good',
          })
          list.push({ t: state.susfsBinStale ? text.badgeSusfsCliBad : text.badgeSusfsNoCli, c: 'is-warn' })
        }
      } else if (state.loaded && state.gkiAllowed) {
        list.push({ t: text.badgeNoSusfs, c: 'is-warn' })
      }
      if (state.hasKpm) list.push({ t: text.badgeKpm, c: 'is-good' })
      if (state.cmdlineLeak === 'leaked') list.push({ t: text.badgeClLeak, c: 'is-warn' })
      else if (state.cmdlineLeak === 'clean') list.push({ t: text.badgeClClean, c: 'is-good' })
      if (state.unameLeak === 'leaked') list.push({ t: text.badgeUnLeak, c: 'is-warn' })
      else if (state.unameLeak === 'clean') list.push({ t: text.badgeUnClean, c: 'is-good' })
      if (state.lkmLoaded) list.push({ t: text.badgeLkmOk, c: 'is-good' })
      else if (state.lkmMatch === 'mismatch') list.push({ t: fmt(text.badgeLkmMismatch, state.lkmKmi || state.lkmVermagic || '?'), c: 'is-warn' })
      else if (state.lkmFile) list.push({ t: fmt(text.badgeLkmReady, state.lkmKmi || state.lkmVermagic || '.ko'), c: 'is-good' })
      list.forEach(function (b) {
        var span = document.createElement('span')
        span.className = 'gki-guard-badge' + (b.c ? (' ' + b.c) : '')
        span.textContent = b.t
        badges.appendChild(span)
      })
    }

    var kmiEl = host.querySelector('[data-gki-kmi]')
    var envEl = host.querySelector('[data-gki-env]')
    var appEl = host.querySelector('[data-gki-applied]')
    if (kmiEl) kmiEl.textContent = state.unameR ? ((state.kmi ? (state.kmi + ' · ') : '') + state.unameR) : '-'
    if (envEl) {
      var modeLabel = ''
      if (state.driverMode === 'dual_gki_lkm') modeLabel = text.modeDual
      else if (state.driverMode === 'gki_susfs') modeLabel = text.modeSusfs
      else if (state.driverMode === 'gki_susfs_builtin_lkm') modeLabel = text.modeSusfsBuiltinLkm
      else if (state.driverMode === 'gki_susfs_builtin') modeLabel = text.modeSusfsBuiltin
      else if (state.driverMode === 'lkm_only') modeLabel = state.gkiAllowed ? text.modeGkiLkm : text.modeLkm
      else if (state.driverMode === 'lkm_userspace') modeLabel = text.modeLkmUserspace
      else if (state.driverMode === 'gki_userspace' || state.driverMode === 'userspace_only') modeLabel = text.modeUserspace
      var parts = []
      if (state.rootImpl && state.rootImpl !== 'unknown') {
        parts.push(state.rootImpl + (state.rootMode && state.rootMode !== 'unknown' ? ('[' + state.rootMode + ']') : ''))
      }
      if (modeLabel) parts.push(modeLabel)
      if (state.gkiAllowed && state.susfsKernel) {
        var sv = state.susfsVer === 'builtin'
          ? text.susfsBuiltinShort
          : (state.susfsVer === 'available' ? text.susfsAvailShort : (state.susfsVer || text.susfsBuiltinShort))
        var src = state.susfsSource && state.susfsSource !== 'none' ? (' (' + state.susfsSource + ')') : ''
        parts.push('SUSFS ' + sv + src)
      }
      if (state.lkmVermagic) parts.push('LKM ' + state.lkmVermagic)
      envEl.textContent = parts.join(' · ') || '-'
    }
    if (appEl) appEl.textContent = state.lastApplied || 'none'

    var opts = ['enabled', 'cmdline', 'maps', 'uname', 'paths', 'lkm']
    opts.forEach(function (k) {
      var el = host.querySelector('[data-gki-opt="' + k + '"]')
      if (!el) return
      var lockedGki = !state.gkiAllowed && (k === 'cmdline' || k === 'maps' || k === 'uname' || k === 'paths')
      el.checked = lockedGki ? false : !!state[k]
      el.disabled = state.busy || lockedGki
      if (el.parentNode) el.parentNode.style.opacity = lockedGki ? '0.45' : ''
    })
  }

  async function runCmd(mode, statusMsg) {
    if (state.busy) return
    var text = labels()
    setBusy(true)
    if (statusMsg) setStatus(statusMsg, 'normal')
    try {
      var res = await ksuExec('/system/bin/sh ' + shellQuote(HELPER) + ' ' + mode, 25000)
      if (!res || res.errno !== 0) {
        throw new Error((res && (res.stderr || res.stdout)) || 'unknown')
      }
      applyKv(parseKv(res.stdout))
      updateView()
      if (mode === 'apply') {
        if (state.lastApplied === 'susfs_finasu_external') {
          setStatus(text.appliedFinasuExternal, 'error')
        } else if (state.lastApplied === 'susfs_builtin_no_cli') {
          setStatus(text.appliedBuiltinNoCli, 'normal')
        } else if (state.lastApplied === 'susfs_cli_incompatible') {
          setStatus(text.appliedCliIncompatible, 'error')
        } else if (state.lastApplied && state.lastApplied !== 'none' && state.lastApplied !== 'no_changes') {
          setStatus(fmt(text.appliedOk, state.lastApplied), 'success')
        } else if (!state.gkiAllowed) {
          setStatus(text.appliedNone, 'error')
        } else if (state.susfsKernel && (state.susfsBin || state.susfsKsud)) {
          setStatus(text.appliedNoop, 'normal')
        } else {
          setStatus(text.appliedGkiNoDriver, 'error')
        }
      } else {
        setStatus('', 'normal')
      }
    } catch (err) {
      setStatus(fmt(text.failed, err instanceof Error ? err.message : String(err)), 'error')
    } finally {
      setBusy(false)
    }
  }

  async function toggleOpt(key, checked) {
    if (state.busy) return
    var text = labels()
    if (checked && !state.gkiAllowed && (key === 'cmdline' || key === 'maps' || key === 'uname' || key === 'paths')) {
      updateView()
      setStatus(text.lkmBlocked, 'error')
      return
    }
    setBusy(true)
    try {
      var res = await ksuExec(
        '/system/bin/sh ' + shellQuote(HELPER) + ' set-opt ' + shellQuote(key) + ' ' + (checked ? '1' : '0'),
        15000
      )
      if (!res || res.errno !== 0) throw new Error((res && res.stderr) || 'failed')
      state[key] = checked
      setStatus('', 'normal')
      updateView()
    } catch (err) {
      updateView()
      setStatus(fmt(text.failed, err instanceof Error ? err.message : String(err)), 'error')
    } finally {
      setBusy(false)
    }
  }

  function buildSection() {
    var text = labels()
    var wrapper = document.createElement('section')
    wrapper.id = SECTION_ID
    wrapper.className = 'gki-guard-section'
    wrapper.innerHTML =
      '<div class="gki-guard-title"></div>' +
      '<div class="m-card gki-guard-card">' +
        '<div class="gki-guard-body">' +
          '<div class="gki-guard-desc"></div>' +
          '<div class="gki-guard-badges" data-gki-badges></div>' +
          '<div class="gki-guard-row"><span class="gki-guard-label"></span><code class="gki-guard-value" data-gki-kmi></code></div>' +
          '<div class="gki-guard-row"><span class="gki-guard-label"></span><code class="gki-guard-value" data-gki-env></code></div>' +
          '<div class="gki-guard-row"><span class="gki-guard-label"></span><code class="gki-guard-value" data-gki-applied></code></div>' +
          '<div class="gki-guard-switches">' +
            '<label class="gki-guard-toggle"><span data-gki-lbl="enabled"></span><input type="checkbox" data-gki-opt="enabled"></label>' +
            '<label class="gki-guard-toggle"><span data-gki-lbl="cmdline"></span><input type="checkbox" data-gki-opt="cmdline"></label>' +
            '<label class="gki-guard-toggle"><span data-gki-lbl="maps"></span><input type="checkbox" data-gki-opt="maps"></label>' +
            '<label class="gki-guard-toggle"><span data-gki-lbl="uname"></span><input type="checkbox" data-gki-opt="uname"></label>' +
            '<label class="gki-guard-toggle"><span data-gki-lbl="paths"></span><input type="checkbox" data-gki-opt="paths"></label>' +
            '<label class="gki-guard-toggle"><span data-gki-lbl="lkm"></span><input type="checkbox" data-gki-opt="lkm"></label>' +
          '</div>' +
          '<div class="gki-guard-actions">' +
            '<button type="button" class="gki-guard-button gki-guard-button--primary" data-gki-action data-gki-apply></button>' +
            '<button type="button" class="gki-guard-button" data-gki-action data-gki-detect></button>' +
          '</div>' +
          '<div class="gki-guard-status" role="status" aria-live="polite" data-gki-status></div>' +
        '</div>' +
      '</div>'

    wrapper.querySelector('.gki-guard-title').textContent = text.title
    wrapper.querySelector('.gki-guard-desc').textContent = text.desc
    var lbls = wrapper.querySelectorAll('.gki-guard-label')
    lbls[0].textContent = text.kmiLabel
    lbls[1].textContent = text.envLabel
    lbls[2].textContent = text.appliedLabel
    wrapper.querySelector('[data-gki-lbl="enabled"]').textContent = text.optEnabled
    wrapper.querySelector('[data-gki-lbl="cmdline"]').textContent = text.optCmdline
    wrapper.querySelector('[data-gki-lbl="maps"]').textContent = text.optMaps
    wrapper.querySelector('[data-gki-lbl="uname"]').textContent = text.optUname
    wrapper.querySelector('[data-gki-lbl="paths"]').textContent = text.optPaths
    wrapper.querySelector('[data-gki-lbl="lkm"]').textContent = text.optLkm
    wrapper.querySelector('[data-gki-apply]').textContent = text.applyNow
    wrapper.querySelector('[data-gki-detect]').textContent = text.redetect

    var cbs = wrapper.querySelectorAll('[data-gki-opt]')
    for (var i = 0; i < cbs.length; i++) {
      (function (cb) {
        cb.addEventListener('change', function () {
          void toggleOpt(cb.getAttribute('data-gki-opt'), !!cb.checked)
        })
      })(cbs[i])
    }
    wrapper.querySelector('[data-gki-apply]').addEventListener('click', function () {
      void runCmd('apply', text.applying)
    })
    wrapper.querySelector('[data-gki-detect]').addEventListener('click', function () {
      void runCmd('detect', text.detecting)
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
      if (existing) {
        if (container && existing.parentNode !== container) container.appendChild(existing)
        return
      }
      if (!container) return
      var wrapper = buildSection()
      container.appendChild(wrapper)
      if (!state.loaded) {
        void runCmd('status', '')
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

  observer = new MutationObserver(function () { scheduleEnsure() })
  startObserve()
  ensureSection()
  window.setInterval(ensureSection, 2000)
})()
