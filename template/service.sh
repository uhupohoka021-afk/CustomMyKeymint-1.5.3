MODDIR=${0%/*}
STATE_DIR=/data/adb/omk

mkdir -p "$STATE_DIR"

# Anti-bootloop guard: abort starting daemons/hooks if tripped, otherwise watch boot health.
if [ -x "$MODDIR/boot-guard.sh" ]; then
  sh "$MODDIR/boot-guard.sh" check-tripped || exit 0
  sh "$MODDIR/boot-guard.sh" watch >/dev/null 2>&1 &
fi

pid_matches_script() {
  pid=$1
  script=$2
  [ -r "/proc/$pid/cmdline" ] || return 1
  cmdline=$(tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null)
  echo "$cmdline" | grep -F "$script" >/dev/null 2>&1
}

start_daemon() {
  script=$1
  pidfile=$2

  if [ -f "$pidfile" ]; then
    pid=$(cat "$pidfile" 2>/dev/null)
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && pid_matches_script "$pid" "$script"; then
      return 0
    fi
    rm -f "$pidfile"
  fi

  # The daemon records its own pid after it takes the single-instance lock, so a
  # duplicate start leaves the pid file pointing at the daemon that owns the role.
  sh "$script" &
  sleep 2
  pid=$(cat "$pidfile" 2>/dev/null)
  if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null && pid_matches_script "$pid" "$script"; then
    return 0
  fi
  rm -f "$pidfile"
  return 1
}

start_daemon "$MODDIR/daemon" "$STATE_DIR/keymint-daemon.pid"
start_daemon "$MODDIR/daemon-injector" "$STATE_DIR/injector-daemon.pid"
# Resolve the active root implementation's resetprop binary.
RESETPROP_BIN="$(command -v resetprop 2>/dev/null)"
if [ -z "$RESETPROP_BIN" ]; then
  if [ -x /data/adb/ksu/bin/resetprop ]; then
    RESETPROP_BIN=/data/adb/ksu/bin/resetprop
  elif [ -x /data/adb/magisk/resetprop ]; then
    RESETPROP_BIN=/data/adb/magisk/resetprop
  fi
fi

check_reset_prop() {
  local NAME="$1"
  local EXPECTED="$2"
  local VALUE
  VALUE=$("$RESETPROP_BIN" "$NAME")
  [ -z "$VALUE" ] || [ "$VALUE" = "$EXPECTED" ] || "$RESETPROP_BIN" "$NAME" "$EXPECTED"
}

check_missing_prop() {
  local NAME="$1"
  local EXPECTED="$2"
  local VALUE
  VALUE=$("$RESETPROP_BIN" "$NAME")
  [ -z "$VALUE" ] && "$RESETPROP_BIN" "$NAME" "$EXPECTED"
}

check_missing_match_prop() {
  local NAME="$1"
  local EXPECTED="$2"
  local VALUE
  VALUE=$("$RESETPROP_BIN" "$NAME")
  [ -z "$VALUE" ] || [ "$VALUE" = "$EXPECTED" ] || "$RESETPROP_BIN" "$NAME" "$EXPECTED"
  [ -z "$VALUE" ] && "$RESETPROP_BIN" "$NAME" "$EXPECTED"
}

contains_reset_prop() {
  local NAME="$1"
  local CONTAINS="$2"
  local NEWVAL="$3"
  case "$("$RESETPROP_BIN" "$NAME")" in
    *"$CONTAINS"*) "$RESETPROP_BIN" "$NAME" "$NEWVAL" ;;
  esac
}

sleep 20
sh "$MODDIR/boot-guard.sh" check-tripped || exit 0

if [ -n "$RESETPROP_BIN" ]; then
  "$RESETPROP_BIN" -w sys.boot_completed 0
  sh "$MODDIR/boot-guard.sh" check-tripped || exit 0
  check_missing_prop "ro.boot.vbmeta.invalidate_on_error" "yes"
  check_reset_prop "ro.boot.vbmeta.avb_version" "1.2"
  check_reset_prop "ro.boot.vbmeta.hash_alg" "sha256"
  check_reset_prop "ro.boot.vbmeta.size" "19968"
  check_missing_match_prop "ro.boot.vbmeta.device_state" "locked"
  check_missing_match_prop "ro.boot.verifiedbootstate" "green"
  check_reset_prop "ro.boot.flash.locked" "1"
  check_reset_prop "ro.boot.veritymode" "enforcing"
  check_reset_prop "ro.boot.warranty_bit" "0"
  check_reset_prop "ro.warranty_bit" "0"
  check_reset_prop "ro.debuggable" "0"
  check_reset_prop "ro.force.debuggable" "0"
  check_reset_prop "ro.secure" "1"
  check_reset_prop "ro.adb.secure" "1"
  check_reset_prop "ro.build.type" "user"
  check_reset_prop "ro.build.tags" "release-keys"
  check_reset_prop "ro.vendor.boot.warranty_bit" "0"
  check_reset_prop "ro.vendor.warranty_bit" "0"
  check_missing_match_prop "vendor.boot.vbmeta.device_state" "locked"
  check_missing_match_prop "vendor.boot.verifiedbootstate" "green"
  check_reset_prop "sys.oem_unlock_allowed" "0"
  check_reset_prop "ro.secureboot.lockstate" "locked"
  check_reset_prop "ro.boot.realmebootstate" "green"
  check_reset_prop "ro.boot.realme.lockstate" "1"
  check_reset_prop "ro.crypto.state" "encrypted"

  # Hide adb debugging traces.
  "$RESETPROP_BIN" "sys.usb.adb.disabled" " "
  # Hide recovery boot mode.
  contains_reset_prop "ro.bootmode" "recovery" "unknown"
  contains_reset_prop "ro.boot.bootmode" "recovery" "unknown"
  contains_reset_prop "vendor.boot.bootmode" "recovery" "unknown"
fi

#Hide Lsposed Logd
setprop persist.logd.size ""
setprop persist.logd.size.crash ""
setprop persist.logd.size.system ""
setprop persist.logd.size.main ""

# Hide cloudphone detection.
if [ -n "$RESETPROP_BIN" ] && [ -n "$("$RESETPROP_BIN" ro.kernel.qemu)" ]; then
  "$RESETPROP_BIN" ro.kernel.qemu ""
fi

# GKI Guard: apply kernel-level SUSFS/LKM hiding on boot when enabled in WebUI.
if [ ! -f "$STATE_DIR/boot-guard.safe_active" ] && [ -x "$MODDIR/gki-guard.sh" ]; then
  sh "$MODDIR/gki-guard.sh" apply boot >/dev/null 2>&1 &
fi

# Hourly Keybox check loop:
# 1) TS Keybox Repo (T.A.K.R.) read-only expiry/revocation check & reminder (ON by default)
# 2) Third-party mirror auto-update (OFF by default until WebUI switch writes enabled=1)
if [ -x "$MODDIR/keybox-auto-mirror.sh" ] || [ -x "$MODDIR/keybox-takr-check.sh" ]; then
  MIRROR_PIDFILE=/data/adb/omk/keybox-mirror.pid
  mirror_running=0
  if [ -f "$MIRROR_PIDFILE" ]; then
    mirror_pid=$(cat "$MIRROR_PIDFILE" 2>/dev/null)
    if [ -n "$mirror_pid" ] && kill -0 "$mirror_pid" 2>/dev/null && [ -r "/proc/$mirror_pid/cmdline" ]; then
      if tr '\0' ' ' <"/proc/$mirror_pid/cmdline" 2>/dev/null | grep -Eq 'sh|service\.sh'; then
        mirror_running=1
      fi
    fi
  fi
  if [ "$mirror_running" = "0" ]; then
    (
      # Run as soon as Android finishes booting instead of waiting five minutes.
      waited=0
      while [ "$waited" -lt 120 ]; do
        [ "$(getprop sys.boot_completed 2>/dev/null)" = "1" ] && break
        sleep 5
        waited=$((waited + 1))
      done
      sleep 20
      while true; do
        sh "$MODDIR/boot-guard.sh" check-tripped || exit 0
        [ -x "$MODDIR/keybox-auto-mirror.sh" ] && sh "$MODDIR/keybox-auto-mirror.sh" >/dev/null 2>&1
        [ -x "$MODDIR/keybox-takr-check.sh" ] && sh "$MODDIR/keybox-takr-check.sh" >/dev/null 2>&1
        sleep 3600
      done
    ) &
    echo $! >"$MIRROR_PIDFILE"
  fi
fi
