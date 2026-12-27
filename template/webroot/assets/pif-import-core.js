(function (root, factory) {
  var api = factory()
  if (root) root.PifImportCore = api
  if (typeof module === 'object' && module.exports) module.exports = api
})(typeof globalThis !== 'undefined' ? globalThis : this, function () {
  'use strict'

  var MAX_PROFILE_BYTES = 4096
  var MAX_DISPLAY_BYTES = 126
  var MAX_ZIP_ENTRY_BYTES = 512 * 1024
  var PRODUCT_RE = /^[a-z0-9][a-z0-9_]*$/
  var COMPONENT_RE = /^[A-Za-z0-9_.\-+,]+$/

  function fail(message) {
    throw new Error(message)
  }

  function validateText(value, label) {
    if (typeof value !== 'string' || value.length === 0) fail(label + ' 为空')
    if (value.trim() !== value) fail(label + ' 前后有空格')
    if (value.length > MAX_DISPLAY_BYTES) fail(label + ' 超过 126 字节')
    for (var i = 0; i < value.length; i++) {
      var code = value.charCodeAt(i)
      if (code < 0x20 || code > 0x7e) fail(label + ' 含非打印 ASCII 字符')
    }
  }

  function validateDisplay(value, label) {
    validateText(value, label)
    if (!/^[A-Za-z0-9 _.\-+()]+$/.test(value)) fail(label + ' 含不支持的字符')
  }

  function validateComponent(value, label) {
    validateText(value, label)
    if (!COMPONENT_RE.test(value)) fail(label + ' 含不支持的字符')
  }

  function validatePatch(value) {
    validateText(value, 'SECURITY_PATCH')
    var match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(value)
    if (!match) fail('SECURITY_PATCH 必须为 YYYY-MM-DD')
    var year = Number(match[1])
    var month = Number(match[2])
    var day = Number(match[3])
    var leap = year % 4 === 0 && (year % 100 !== 0 || year % 400 === 0)
    var maxDay = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][month - 1]
    if (year < 2000 || !maxDay || day < 1 || day > maxDay) fail('SECURITY_PATCH 不是有效日期')
  }

  function parseFingerprint(value) {
    validateText(value, 'FINGERPRINT')
    var match = /^([A-Za-z0-9_.\-+,]+)\/([A-Za-z0-9_.\-+,]+)\/([A-Za-z0-9_.\-+,]+):([A-Za-z0-9_.\-+,]+)\/([A-Za-z0-9_.\-+,]+)\/([A-Za-z0-9_.\-+,]+):([A-Za-z0-9_.\-+,]+)\/([A-Za-z0-9_.\-+,]+)$/.exec(value)
    if (!match) fail('FINGERPRINT 必须包含 8 个由 / 和 : 分隔的字段')
    var parts = {
      brand: match[1],
      product: match[2],
      device: match[3],
      release: match[4],
      id: match[5],
      incremental: match[6],
      buildType: match[7],
      tags: match[8],
    }
    if (!PRODUCT_RE.test(parts.product)) fail('FINGERPRINT 的 product 只允许小写字母、数字和下划线')
    return parts
  }

  function parseBoolean(value, fallback, label) {
    if (value === undefined || value === null || value === '') return fallback
    var normalized = String(value).trim().toLowerCase()
    if (normalized === '1' || normalized === 'true' || normalized === 'yes' || normalized === 'on') return true
    if (normalized === '0' || normalized === 'false' || normalized === 'no' || normalized === 'off') return false
    fail(label + ' 不是有效的开关值')
  }

  function lowerMap(object) {
    var map = {}
    Object.keys(object).forEach(function (key) {
      var value = object[key]
      if (value === null || value === undefined) return
      if (typeof value !== 'string' && typeof value !== 'number' && typeof value !== 'boolean') return
      map[String(key).toLowerCase()] = String(value).trim()
    })
    return map
  }

  function mapFromProp(text) {
    var map = {}
    text.replace(/\r\n/g, '\n').replace(/\r/g, '\n').split('\n').forEach(function (line) {
      var trimmed = line.trim()
      if (!trimmed || trimmed.charAt(0) === '#') return
      var index = trimmed.indexOf('=')
      if (index <= 0) return
      var key = trimmed.slice(0, index).trim().toLowerCase()
      if (key) map[key] = trimmed.slice(index + 1).trim()
    })
    return map
  }

  function pick(map, names) {
    for (var i = 0; i < names.length; i++) {
      var value = map[names[i].toLowerCase()]
      if (value !== undefined && value !== '') return value
    }
    return undefined
  }

  function componentMatches(map, names, actual, label) {
    var value = pick(map, names)
    if (value !== undefined && value !== actual) fail(label + ' 与 FINGERPRINT 不一致')
  }

  function profileFromMap(sourceMap, sourceName) {
    var map = lowerMap(sourceMap)
    var fingerprint = pick(map, ['FINGERPRINT'])
    var manufacturer = pick(map, ['MANUFACTURER'])
    var model = pick(map, ['MODEL'])
    var securityPatch = pick(map, ['SECURITY_PATCH'])
    if (!fingerprint) fail('缺少 FINGERPRINT')
    if (!manufacturer) fail('缺少 MANUFACTURER')
    if (!model) fail('缺少 MODEL')
    if (!securityPatch) fail('缺少 SECURITY_PATCH')
    validateDisplay(manufacturer, 'MANUFACTURER')
    validateDisplay(model, 'MODEL')
    validatePatch(securityPatch)
    var parts = parseFingerprint(fingerprint)
    if (manufacturer !== 'Google' || parts.brand !== 'google') fail('目前只接受 Google Pixel 指纹')
    if (parts.buildType !== 'user' || parts.tags !== 'release-keys') fail('FINGERPRINT 必须是 user/release-keys')
    componentMatches(map, ['BRAND'], parts.brand, 'BRAND')
    componentMatches(map, ['PRODUCT'], parts.product, 'PRODUCT')
    componentMatches(map, ['DEVICE'], parts.device, 'DEVICE')
    componentMatches(map, ['RELEASE'], parts.release, 'RELEASE')
    componentMatches(map, ['ID'], parts.id, 'ID')
    componentMatches(map, ['INCREMENTAL'], parts.incremental, 'INCREMENTAL')
    componentMatches(map, ['TYPE', 'BUILD_TYPE'], parts.buildType, 'TYPE')
    componentMatches(map, ['TAGS'], parts.tags, 'TAGS')

    var initialSdkText = pick(map, [
      'DEVICE_INITIAL_SDK_INT',
      'device_initial_sdk_int',
      'deviceInitialSdkInt',
      'initial_sdk_int',
      'initialSdk',
      'api_level',
    ])
    var initialSdk = null
    if (initialSdkText !== undefined) {
      if (!/^\d+$/.test(initialSdkText)) fail('DEVICE_INITIAL_SDK_INT 必须是正整数')
      initialSdk = Number(initialSdkText)
      if (!Number.isSafeInteger(initialSdk) || initialSdk <= 0) fail('DEVICE_INITIAL_SDK_INT 必须是正整数')
    }

    var spoofBuild = parseBoolean(
      pick(map, ['spoofBuild', 'spoof_build']),
      true,
      'spoofBuild',
    )
    var spoofProps = parseBoolean(
      pick(map, ['spoofProps', 'spoof_props']),
      true,
      'spoofProps',
    )
    var spoofVending = false
    var vendingValues = [
      pick(map, ['spoofVendingBuild', 'spoof_vending_build']),
      pick(map, ['spoofVendingFinger', 'spoof_vending_finger']),
      pick(map, ['spoofVendingSdk', 'spoof_vending_sdk']),
    ]
    vendingValues.forEach(function (value) {
      if (parseBoolean(value, false, 'spoofVendingBuild')) spoofVending = true
    })

    var profile = {
      version: 2,
      model: model,
      product: parts.product,
      manufacturer: manufacturer,
      fingerprint: fingerprint,
      brand: parts.brand,
      device: parts.device,
      release: parts.release,
      id: parts.id,
      incremental: parts.incremental,
      build_type: parts.buildType,
      tags: parts.tags,
      security_patch: securityPatch,
    }
    if (initialSdk !== null) profile.device_initial_sdk_int = initialSdk
    if (!spoofBuild) profile.spoof_build = false
    if (!spoofProps) profile.spoof_props = false
    if (spoofVending) profile.spoof_vending_build = true

    var json = JSON.stringify(profile)
    if (new TextEncoder().encode(json).length > MAX_PROFILE_BYTES) fail('生成的 PIF 配置超过 4 KiB')
    return {
      model: profile.model,
      product: profile.product,
      securityPatch: profile.security_patch,
      initialSdk: profile.device_initial_sdk_int,
      fingerprint: profile.fingerprint,
      profile: profile,
      profileJson: json,
      sourceName: sourceName || '',
    }
  }

  function parseProfileText(text, sourceName) {
    var trimmed = String(text || '').replace(/^\uFEFF/, '').trim()
    if (trimmed.charAt(0) === '{') {
      var parsed = JSON.parse(trimmed)
      if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) {
        fail('pif.json 必须是单个对象')
      }
      return profileFromMap(parsed, sourceName)
    }
    return profileFromMap(mapFromProp(trimmed), sourceName)
  }

  function inflateRaw(bytes) {
    if (typeof DecompressionStream === 'undefined') {
      return Promise.reject(new Error('当前 WebView 不支持 ZIP 解压，请先解压后再导入 .pif.prop'))
    }
    var stream
    try {
      stream = new DecompressionStream('deflate-raw')
    } catch (error) {
      return Promise.reject(new Error('当前 WebView 不支持 deflate 解压，请先解压 ZIP 后再导入'))
    }
    var writer = stream.writable.getWriter()
    var reader = stream.readable.getReader()
    var total = 0
    var chunks = []
    var reading = (async function () {
      while (true) {
        var result = await reader.read()
        if (result.done) break
        total += result.value.length
        if (total > MAX_ZIP_ENTRY_BYTES) fail('ZIP 内文件过大')
        chunks.push(result.value)
      }
      var out = new Uint8Array(total)
      var offset = 0
      chunks.forEach(function (chunk) {
        out.set(chunk, offset)
        offset += chunk.length
      })
      return out
    })()
    return writer.write(bytes).then(function () {
      return writer.close()
    }).then(function () {
      return reading
    }, function (error) {
      try { writer.abort(error) } catch (_) {}
      throw error
    })
  }

  async function readZipEntries(bytes) {
    if (bytes.length < 22) fail('不是有效的 ZIP 文件')
    var view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength)
    var eocd = -1
    var lower = Math.max(0, bytes.length - 22 - 65535)
    for (var offset = bytes.length - 22; offset >= lower; offset--) {
      if (view.getUint32(offset, true) === 0x06054b50) {
        eocd = offset
        break
      }
    }
    if (eocd < 0) fail('不是有效的 ZIP 文件（找不到目录）')
    var totalEntries = view.getUint16(eocd + 10, true)
    var centralSize = view.getUint32(eocd + 12, true)
    var centralOffset = view.getUint32(eocd + 16, true)
    if (totalEntries === 0 || totalEntries > 512) fail('ZIP 文件条目数量异常')
    if (centralOffset + centralSize > bytes.length) fail('ZIP 中央目录超出文件范围')

    var entries = []
    var pointer = centralOffset
    for (var index = 0; index < totalEntries; index++) {
      if (pointer + 46 > bytes.length || view.getUint32(pointer, true) !== 0x02014b50) {
        fail('ZIP 中央目录损坏')
      }
      var flags = view.getUint16(pointer + 8, true)
      var method = view.getUint16(pointer + 10, true)
      var compressedSize = view.getUint32(pointer + 20, true)
      var uncompressedSize = view.getUint32(pointer + 24, true)
      var nameLength = view.getUint16(pointer + 28, true)
      var extraLength = view.getUint16(pointer + 30, true)
      var commentLength = view.getUint16(pointer + 32, true)
      var localOffset = view.getUint32(pointer + 42, true)
      if (pointer + 46 + nameLength + extraLength + commentLength > bytes.length) {
        fail('ZIP 中央目录损坏')
      }
      var name = new TextDecoder('utf-8', { fatal: false })
        .decode(bytes.subarray(pointer + 46, pointer + 46 + nameLength))
      pointer += 46 + nameLength + extraLength + commentLength
      if (flags & 1) fail('不支持加密的 ZIP 条目')
      if (name.endsWith('/') || name.indexOf('__MACOSX/') === 0) continue
      if (method !== 0 && method !== 8) fail('ZIP 使用了不支持的压缩方式')
      if (compressedSize > MAX_ZIP_ENTRY_BYTES || uncompressedSize > MAX_ZIP_ENTRY_BYTES) {
        fail('ZIP 内文件过大')
      }
      if (localOffset + 30 > bytes.length || view.getUint32(localOffset, true) !== 0x04034b50) {
        fail('ZIP 本地文件头损坏')
      }
      var localNameLength = view.getUint16(localOffset + 26, true)
      var localExtraLength = view.getUint16(localOffset + 28, true)
      var dataStart = localOffset + 30 + localNameLength + localExtraLength
      if (dataStart + compressedSize > bytes.length) fail('ZIP 文件数据超出范围')
      var compressed = bytes.subarray(dataStart, dataStart + compressedSize)
      var data
      if (method === 0) {
        if (compressedSize !== uncompressedSize) fail('ZIP 存储条目大小不一致')
        data = new Uint8Array(compressed)
      } else {
        data = await inflateRaw(compressed)
        if (data.length !== uncompressedSize) fail('ZIP 解压后大小不一致')
      }
      entries.push({ name: name, data: data })
    }
    return entries
  }

  function isProfileEntry(name) {
    var lower = name.toLowerCase()
    return lower.endsWith('.prop') || lower.endsWith('.json')
  }

  function decodeText(bytes) {
    return new TextDecoder('utf-8', { fatal: true }).decode(bytes)
  }

  async function extractDevices(bytes, fileName) {
    var name = (fileName || '').toLowerCase()
    var devices = []
    var skipped = 0
    var looksLikeZip = name.endsWith('.zip') ||
      (bytes.length >= 4 && bytes[0] === 0x50 && bytes[1] === 0x4b && bytes[2] === 0x03 && bytes[3] === 0x04)
    if (looksLikeZip) {
      var entries = await readZipEntries(bytes)
      entries.forEach(function (entry) {
        if (!isProfileEntry(entry.name)) return
        try {
          var text = decodeText(entry.data)
          devices.push(parseProfileText(text, entry.name))
        } catch (_) {
          skipped += 1
        }
      })
      if (devices.length === 0) fail('ZIP 中没有可解析的 pif.prop 或 pif.json')
    } else {
      try {
        devices.push(parseProfileText(decodeText(bytes), fileName || ''))
      } catch (error) {
        throw error
      }
    }
    devices.sort(function (left, right) {
      if (left.model !== right.model) return left.model.localeCompare(right.model)
      return left.sourceName.localeCompare(right.sourceName)
    })
    return { devices: devices, skipped: skipped }
  }

  return {
    extractDevices: extractDevices,
    parseProfileText: parseProfileText,
    parseFingerprint: parseFingerprint,
  }
})
