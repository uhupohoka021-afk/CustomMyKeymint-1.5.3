(function () {
  'use strict'

  var active = null
  var suppressClick = null
  var tapGuard = null

  function isGlassSlider(target) {
    return !!target && typeof target.matches === 'function' &&
      target.matches('.glass-slider input[type="range"]')
  }

  document.addEventListener('pointerdown', function (event) {
    if (!isGlassSlider(event.target)) return
    if (event.isPrimary === false) return
    if (typeof event.button === 'number' && event.button !== 0) return
    active = {
      input: event.target,
      pointerId: event.pointerId,
      startX: event.clientX,
      startY: event.clientY,
      startValue: event.target.value,
      moved: false,
    }
    suppressClick = null
    tapGuard = null
  }, true)

  // Keep the Vue/input handlers from applying values until the gesture is a
  // real horizontal drag and the pointer is released. The native range still
  // shows its thumb moving, which gives immediate drag feedback.
  document.addEventListener('input', function (event) {
    if (tapGuard && event.target === tapGuard.input &&
      Date.now() < tapGuard.until) {
      event.stopImmediatePropagation()
      try { tapGuard.input.value = tapGuard.startValue } catch (_) {}
      return
    }
    if (!active || event.target !== active.input) return
    event.stopImmediatePropagation()
  }, true)

  document.addEventListener('pointermove', function (event) {
    if (!active || event.pointerId !== active.pointerId) return
    var dx = event.clientX - active.startX
    var dy = event.clientY - active.startY
    if (!active.moved && Math.abs(dx) >= 10 && Math.abs(dx) > Math.abs(dy)) {
      active.moved = true
    }
  }, true)

  function finish(event, cancelled) {
    if (!active || event.pointerId !== active.pointerId) return
    var state = active
    active = null
    suppressClick = { input: state.input, until: Date.now() + 450 }

    if (cancelled || !state.moved) {
      try { state.input.value = state.startValue } catch (_) {}
      tapGuard = { input: state.input, startValue: state.startValue, until: Date.now() + 180 }
      return
    }

    tapGuard = null

    try {
      state.input.dispatchEvent(new Event('input', { bubbles: true }))
    } catch (_) {}
  }

  document.addEventListener('pointerup', function (event) {
    finish(event, false)
  }, true)

  document.addEventListener('pointercancel', function (event) {
    finish(event, true)
  }, true)

  document.addEventListener('click', function (event) {
    if (!suppressClick || event.target !== suppressClick.input ||
      Date.now() >= suppressClick.until) {
      return
    }
    event.preventDefault()
    event.stopImmediatePropagation()
  }, true)

  window.addEventListener('blur', function () {
    if (!active) return
    var state = active
    active = null
    try { state.input.value = state.startValue } catch (_) {}
    tapGuard = { input: state.input, startValue: state.startValue, until: Date.now() + 180 }
  })

})()
