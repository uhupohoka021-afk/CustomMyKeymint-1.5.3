#!/system/bin/sh
# Anti-Bootloop / Boot-Safety Guard for CustomMyKeymint
#
# Prevents bootloops, hung boots, and keystore2 crash-loops with staged protection:
#   - Level 1 (1st failed boot): disables GKI LKM / SUSFS auto-apply, keeps core running
#   - Level 2 (>= max_fails failed boots, boot timeout, or keystore2 crash-loop):
#       * stops daemon / daemon-injector
#       * restores last-known-good (LKG) config.toml & keybox.xml
#       * disables GKI guard & creates $MODDIR/disable so next boot is 100% clean
#   - Healthy boot (sys.boot_completed=1 + keystore2 stable):
#       * clears pending boot flag & resets fail counter to 0
#       * saves LKG snapshot of config.toml & keybox.xml
#
# Modes:
#   early                 - called at start of post-fs-data.sh (returns 10 if tripped)
#   check-tripped         - called at start of service.sh (returns 10 if tripped/disabled)
#   watch                 - background boot watchdog launched from service.sh
#   status                - print config + state for WebUI
#   set-opt <key> <0|1>   - toggle enabled | disable_on_trip | restore_on_trip
#   snapshot              - manually save current config.toml & keybox.xml as LKG
#   restore               - manually restore LKG config.toml & keybox.xml
#   clear                 - clear tripped state, remove $MODDIR/disable, reset fail count
#   safe-next             - arm one-shot safe mode for next boot (skips GKI LKM/SUSFS)

MODDIR=${0%/*}
STATE_DIR=/data/adb/omk
OMK_DIR=/data/misc/keystore/omk
LKG_DIR="$STATE_DIR/boot-guard-lkg"
CONF="$STATE_DIR/boot-guard.conf"
STATE_FILE="$STATE_DIR/boot-guard.state"
PENDING_FILE="$STATE_DIR/boot-guard.pending"
FAILS_FILE="$STATE_DIR/boot-guard.fails"
TRIPPED_FILE="$STATE_DIR/boot-guard.tripped"
SAFE_ACTIVE="$STATE_DIR/boot-guard.safe_active"
SAFE_NEXT_FILE="$STATE_DIR/boot-guard.safe_next"
WATCH_PIDFILE="$STATE_DIR/boot-guard-watch.pid"
LOG="$STATE_DIR/boot-guard.log"
GKI_CONF="$STATE_DIR/gki-guard.conf"
DISABLE_FILE="$MODDIR/disable"

MODE=${1:-status}

umask 077
mkdir -p "$STATE_DIR" "$LKG_DIR" || exit 1
chmod 700 "$STATE_DIR" "$LKG_DIR" || exit 1

log_msg() {
  printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)" "$1" >>"$LOG" 2>/dev/null
  _sz=$(wc -c <"$LOG" 2>/dev/null | tr -d ' ')
  case "$_sz" in ''|*[!0-9]*) return 0 ;; esac
  if [ "$_sz" -gt 65536 ]; then
    tail -n 200 "$LOG" >"$LOG.tmp" 2>/dev/null && mv "$LOG.tmp" "$LOG" 2>/dev/null
  fi
}

# Defaults: ON by default for safety.
opt_enabled=1
opt_max_fails=2
opt_boot_timeout=150
opt_disable_on_trip=1
opt_restore_on_trip=1

load_conf() {
  [ -f "$CONF" ] || return 0
  while IFS='=' read -r k v; do
    v=$(printf '%s' "$v" | tr -d '\r')
    case "$k" in
      enabled) [ "$v" = "0" ] && opt_enabled=0 || opt_enabled=1 ;;
      max_fails)
        case "$v" in ''|*[!0-9]*) ;; *) [ "$v" -ge 1 ] && [ "$v" -le 5 ] && opt_max_fails="$v" ;; esac
        ;;
      boot_timeout)
        case "$v" in ''|*[!0-9]*) ;; *) [ "$v" -ge 60 ] && [ "$v" -le 600 ] && opt_boot_timeout="$v" ;; esac
        ;;
      disable_on_trip) [ "$v" = "0" ] && opt_disable_on_trip=0 || opt_disable_on_trip=1 ;;
      restore_on_trip) [ "$v" = "0" ] && opt_restore_on_trip=0 || opt_restore_on_trip=1 ;;
    esac
  done <"$CONF"
}

save_conf() {
  {
    printf 'enabled=%s\n' "$opt_enabled"
    printf 'max_fails=%s\n' "$opt_max_fails"
    printf 'boot_timeout=%s\n' "$opt_boot_timeout"
    printf 'disable_on_trip=%s\n' "$opt_disable_on_trip"
    printf 'restore_on_trip=%s\n' "$opt_restore_on_trip"
  } >"$CONF.tmp.$$" && chmod 600 "$CONF.tmp.$$" &&
    mv -f "$CONF.tmp.$$" "$CONF"
}

read_fails() {
  _f=0
  [ -f "$FAILS_FILE" ] && _f=$(cat "$FAILS_FILE" 2>/dev/null | tr -d ' \r\n')
  case "$_f" in ''|*[!0-9]*) _f=0 ;; esac
  printf '%s' "$_f"
}

write_fails() {
  printf '%s\n' "$1" >"$FAILS_FILE" 2>/dev/null
  chmod 600 "$FAILS_FILE" 2>/dev/null
}

get_boot_id() {
  _boot=$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)
  printf '%s' "${_boot:-unknown}"
}

disable_gki_guard() {
  if [ -f "$GKI_CONF" ]; then
    _tmp="$GKI_CONF.bg.$$"
    if awk '
      /^enabled=/ { print "enabled=0"; e=1; next }
      /^lkm=/ { print "lkm=0"; l=1; next }
      { print }
      END { if (!e) print "enabled=0"; if (!l) print "lkm=0" }
    ' "$GKI_CONF" >"$_tmp" 2>/dev/null; then
      mv -f "$_tmp" "$GKI_CONF" 2>/dev/null || rm -f "$_tmp" 2>/dev/null
    else
      rm -f "$_tmp" 2>/dev/null
    fi
    chmod 600 "$GKI_CONF" 2>/dev/null
  else
    printf 'enabled=0\nlkm=0\n' >"$GKI_CONF" 2>/dev/null
    chmod 600 "$GKI_CONF" 2>/dev/null
  fi
}

apply_keystore_selinux() {
  _target="$1"
  _ctx=$(ls -Zd "$OMK_DIR" 2>/dev/null | head -n 1 | tr ' ' '\n' | grep 'u:object_r:' | head -n 1)
  if [ -n "$_ctx" ]; then
    chcon "$_ctx" "$_target" 2>/dev/null
  elif command -v restorecon >/dev/null 2>&1; then
    restorecon "$_target" 2>/dev/null
  fi
}

# Never combine legacy loose files. Only a complete, checked slot is restorable.
current_slot() {
  _slot=$(cat "$LKG_DIR/current" 2>/dev/null)
  case "$_slot" in a|b) printf '%s/%s' "$LKG_DIR" "$_slot" ;; *) return 1 ;; esac
}

valid_pair() {
  for _name in config.toml keybox.xml; do
    [ -f "$1/$_name" ] && [ ! -L "$1/$_name" ] && [ -s "$1/$_name" ] || return 1
  done
  grep -Eq '^[[:space:]]*\[[[:space:]]*trust[[:space:]]*\]' "$1/config.toml" &&
    grep -q '<AndroidAttestation' "$1/keybox.xml" &&
    grep -q '</AndroidAttestation>' "$1/keybox.xml" &&
    grep -q '</PrivateKey>' "$1/keybox.xml"
}

pair_digest() (
  cd "$1" && sha256sum config.toml keybox.xml timestamp
)

save_pair() {
  valid_pair "$OMK_DIR" || return 1
  case "$(current_slot)" in
    "$LKG_DIR/a") next=b ;;
    *) next=a ;;
  esac
  slot="$LKG_DIR/$next"
  mkdir -p "$slot" && chmod 700 "$slot" || return 1
  for name in config.toml keybox.xml; do
    cp "$OMK_DIR/$name" "$slot/$name" && chmod 600 "$slot/$name" || return 1
  done
  valid_pair "$slot" &&
    cmp -s "$OMK_DIR/config.toml" "$slot/config.toml" &&
    cmp -s "$OMK_DIR/keybox.xml" "$slot/keybox.xml" &&
    date '+%Y-%m-%d %H:%M:%S' >"$slot/timestamp" &&
    pair_digest "$slot" >"$slot/digest" &&
    printf '%s\n' "$next" >"$LKG_DIR/current.tmp" &&
    mv -f "$LKG_DIR/current.tmp" "$LKG_DIR/current"
}

# Stage on the destination filesystem. The journal stays in root-only storage
# until both renames succeed, so even an interrupted restore can be rolled back.
install_saved_file() (
  target="$OMK_DIR/$2"
  [ ! -L "$target" ] && [ ! -d "$target" ] || exit 1
  tmp=$(mktemp "$OMK_DIR/.boot-guard.XXXXXX") || exit 1
  trap 'rm -f "$tmp"' EXIT
  cat "$1/$2" >"$tmp" &&
    chmod 600 "$tmp" &&
    apply_keystore_selinux "$tmp" &&
    chown 1017:1017 "$tmp" &&
    mv -f "$tmp" "$target"
)

recover_pair() {
  [ -d "$LKG_DIR/rollback" ] || return 0
  for name in config.toml keybox.xml; do
    if [ -f "$LKG_DIR/rollback/$name.absent" ]; then
      rm -f "$OMK_DIR/$name" || return 1
    else
      install_saved_file "$LKG_DIR/rollback" "$name" || return 1
    fi
  done
  mv "$LKG_DIR/rollback" "$LKG_DIR/finished" || return 1
  rm -rf "$LKG_DIR/finished"
}

restore_pair() {
  slot=$(current_slot) || return 1
  valid_pair "$slot" && [ -d "$OMK_DIR" ] || return 1
  digest=$(pair_digest "$slot") || return 1
  [ "$digest" = "$(cat "$slot/digest")" ] || return 1
  stage="$LKG_DIR/preparing"
  rm -rf "$stage" && mkdir "$stage" || return 1
  for name in config.toml keybox.xml; do
    src="$OMK_DIR/$name"
    [ ! -L "$src" ] || return 1
    if [ -e "$src" ]; then
      [ -f "$src" ] && cp "$src" "$stage/$name" || return 1
    else
      touch "$stage/$name.absent" || return 1
    fi
  done
  mv "$stage" "$LKG_DIR/rollback" || return 1
  if install_saved_file "$slot" config.toml &&
     install_saved_file "$slot" keybox.xml &&
     mv "$LKG_DIR/rollback" "$LKG_DIR/finished"; then
    rm -rf "$LKG_DIR/finished"
    return 0
  fi
  recover_pair || log_msg "restore interrupted; rollback pending"
  return 1
}

snapshot_action() (
  umask 077
  # mkdir is atomic and works on Android shells without flock.
  lock="$LKG_DIR/snapshot.lock"
  mkdir "$lock" 2>/dev/null || { echo "snapshot busy" >&2; exit 1; }
  trap 'rm -f "$lock/owner"; rmdir "$lock" 2>/dev/null' EXIT
  printf '%s %s\n' "$(get_boot_id)" "$$" >"$lock/owner" || exit 1
  rm -rf "$LKG_DIR/finished" || exit 1
  recover_pair || exit 1
  case "$1" in
    save) save_pair ;;
    restore) restore_pair ;;
    recover) exit 0 ;;
    *) exit 1 ;;
  esac
)

# Only early boot may reclaim a stale lock. Never steal one from an active
# writer during a duplicate invocation within the same boot.
recover_snapshot_lock() {
  lock="$LKG_DIR/snapshot.lock"
  [ -d "$lock" ] || return 0
  if [ ! -s "$lock/owner" ]; then
    sleep 1
    [ -d "$lock" ] || return 0
    if [ ! -s "$lock/owner" ]; then
      rm -f "$lock/owner" && rmdir "$lock"
      return
    fi
  fi
  read -r owner_boot owner_pid <"$lock/owner" || return 1
  if [ "$owner_boot" = "$cur_boot_id" ]; then
    case "$owner_pid" in ''|*[!0-9]*) return 1 ;; esac
    [ ! -d "/proc/$owner_pid" ] || return 1
  fi
  rm -f "$lock/owner" && rmdir "$lock"
}

signal_daemon() {
  _pid=$(cat "$1" 2>/dev/null)
  case "$_pid" in ''|0|1|*[!0-9]*) return ;; esac
  case "$1" in
    */injector-daemon.pid) _script=daemon-injector ;;
    */keymint-daemon.pid) _script=daemon ;;
    *) return ;;
  esac
  [ -r "/proc/$_pid/cmdline" ] &&
    tr '\000' '\n' <"/proc/$_pid/cmdline" | grep -Fxq "$MODDIR/$_script" &&
    kill "-$2" "$_pid" 2>/dev/null
}

stop_omk_daemons() {
  for pf in "$STATE_DIR/injector-daemon.pid" "$STATE_DIR/keymint-daemon.pid"; do
    if [ -f "$pf" ]; then
      signal_daemon "$pf" TERM
    fi
  done
  sleep 1
  for pf in "$STATE_DIR/injector-daemon.pid" "$STATE_DIR/keymint-daemon.pid"; do
    if [ -f "$pf" ]; then
      signal_daemon "$pf" KILL
      rm -f "$pf" 2>/dev/null
    fi
  done
  pkill -9 -f "$MODDIR/libs/.*/inject" 2>/dev/null || true
  pkill -TERM -f "$MODDIR/libs/.*/keymint" 2>/dev/null || true
}

write_state() {
  _st="$1"
  _act="$2"
  _lgb="$3"
  _fails=$(read_fails)
  _lkg_ts=""
  _slot_path=$(current_slot)
  [ -n "$_slot_path" ] && _lkg_ts=$(cat "$_slot_path/timestamp" 2>/dev/null | tr -d '\r\n')
  if [ -z "$_lgb" ] && [ -f "$STATE_FILE" ]; then
    _lgb=$(sed -n 's/^last_good_boot=//p' "$STATE_FILE" 2>/dev/null | head -n 1)
  fi
  {
    printf 'status=%s\n' "$_st"
    printf 'fail_count=%s\n' "$_fails"
    printf 'last_action=%s\n' "$_act"
    printf 'last_good_boot=%s\n' "$_lgb"
    printf 'lkg_timestamp=%s\n' "$_lkg_ts"
    printf 'tripped=%s\n' "$([ -f "$TRIPPED_FILE" ] && printf 1 || printf 0)"
    printf 'module_disabled=%s\n' "$([ -f "$DISABLE_FILE" ] && printf 1 || printf 0)"
    printf 'safe_next=%s\n' "$([ -f "$SAFE_NEXT_FILE" ] && printf 1 || printf 0)"
    printf 'updated_at=%s\n' "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)"
  } >"$STATE_FILE.tmp.$$" && mv -f "$STATE_FILE.tmp.$$" "$STATE_FILE"
}

trip_level2() {
  _reason="$1"
  log_msg "LEVEL2 TRIP: $_reason"
  disable_gki_guard
  if [ "$opt_restore_on_trip" = "1" ]; then
    if snapshot_action restore; then
      log_msg "restored LKG config/keybox"
    else
      log_msg "restore failed or no verified snapshot"
    fi
  fi
  if [ "$opt_disable_on_trip" = "1" ]; then
    : >"$DISABLE_FILE" 2>/dev/null
    log_msg "created module disable file: $DISABLE_FILE"
  fi
  printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)" "$_reason" >"$TRIPPED_FILE" 2>/dev/null
  chmod 600 "$TRIPPED_FILE" 2>/dev/null
  rm -f "$PENDING_FILE" 2>/dev/null
  write_state "tripped" "level2:$_reason" ""
  sync
}

print_status() {
  printf 'enabled=%s\n' "$opt_enabled"
  printf 'max_fails=%s\n' "$opt_max_fails"
  printf 'boot_timeout=%s\n' "$opt_boot_timeout"
  printf 'disable_on_trip=%s\n' "$opt_disable_on_trip"
  printf 'restore_on_trip=%s\n' "$opt_restore_on_trip"
  [ -f "$STATE_FILE" ] || write_state "ready" "none" ""
  sed '/^module_disabled=/d; /^tripped=/d; /^safe_next=/d' "$STATE_FILE"
  # Report current marker files even if the last state predates a manager action.
  printf 'module_disabled=%s\n' "$([ -f "$DISABLE_FILE" ] && printf 1 || printf 0)"
  printf 'tripped=%s\n' "$([ -f "$TRIPPED_FILE" ] && printf 1 || printf 0)"
  printf 'safe_next=%s\n' "$([ -f "$SAFE_NEXT_FILE" ] && printf 1 || printf 0)"
  if [ -f "$TRIPPED_FILE" ]; then
    printf 'tripped_reason=%s\n' "$(cat "$TRIPPED_FILE" 2>/dev/null | tr -d '\r\n')"
  fi
}

load_conf

case "$MODE" in
  set-opt)
    key="$2"
    val="$3"
    case "$val" in 0|1) ;; *) printf 'invalid value\n' >&2; exit 2 ;; esac
    case "$key" in
      enabled) opt_enabled="$val" ;;
      disable_on_trip) opt_disable_on_trip="$val" ;;
      restore_on_trip) opt_restore_on_trip="$val" ;;
      *) printf 'invalid key\n' >&2; exit 2 ;;
    esac
    save_conf || { echo "configuration write failed" >&2; exit 1; }
    if [ "$key" = enabled ] && [ "$val" = 0 ]; then
      rm -f "$PENDING_FILE" "$SAFE_NEXT_FILE"
      write_state "disabled" "protection_off" ""
    elif [ "$key" = enabled ]; then
      write_state "ready" "protection_on" ""
    fi
    print_status
    exit 0
    ;;

  status)
    print_status
    exit 0
    ;;

  snapshot)
    if snapshot_action save; then
      log_msg "manual LKG snapshot saved"
      write_state "$([ -f "$TRIPPED_FILE" ] && printf tripped || printf ready)" "manual_snapshot" ""
      print_status
      exit 0
    fi
    printf 'snapshot_failed\n' >&2
    exit 1
    ;;

  restore)
    if snapshot_action restore; then
      log_msg "manual LKG snapshot restored"
      touch "$STATE_DIR/restart.keymint" || { echo "restored but restart request failed" >&2; exit 1; }
      write_state "restored" "manual_restore" ""
      print_status
      exit 0
    fi
    printf 'restore_failed\n' >&2
    exit 1
    ;;

  safe-next)
    [ "$opt_enabled" = 1 ] || { echo "guard disabled" >&2; exit 1; }
    touch "$SAFE_NEXT_FILE" && chmod 600 "$SAFE_NEXT_FILE" || exit 1
    log_msg "armed one-shot safe mode for next boot"
    write_state "safe_armed" "safe_next_armed" ""
    print_status
    exit 0
    ;;

  clear)
    rm -f "$TRIPPED_FILE" "$PENDING_FILE" "$SAFE_NEXT_FILE" "$DISABLE_FILE" || exit 1
    write_fails 0 || exit 1
    log_msg "cleared boot-guard tripped state and re-enabled module"
    write_state "ready" "cleared" ""
    print_status
    exit 0
    ;;

  check-tripped)
    [ ! -d "$LKG_DIR/rollback" ] || exit 10
    if [ -f "$TRIPPED_FILE" ] || [ -f "$DISABLE_FILE" ]; then
      log_msg "service.sh skipped because boot-guard tripped or module disabled"
      exit 10
    fi
    exit 0
    ;;

  early)
    cur_boot_id=$(get_boot_id)
    recover_snapshot_lock || { log_msg "snapshot lock still held"; exit 10; }
    if [ -d "$LKG_DIR/rollback" ] && ! snapshot_action recover; then
      log_msg "rollback pending; blocking startup"
      exit 10
    fi
    if [ -f "$SAFE_ACTIVE" ] && { [ "$(cat "$SAFE_ACTIVE")" != "$cur_boot_id" ] || [ "$cur_boot_id" = unknown ]; }; then
      rm -f "$SAFE_ACTIVE"
    fi
    # If the module was disabled by Level 2 trip, and the user explicitly
    # re-enabled it in KernelSU/Magisk Manager (removing $DISABLE_FILE), clear
    # the stale tripped marker so this boot is not permanently skipped.
    if [ -f "$TRIPPED_FILE" ] && [ "$opt_disable_on_trip" = "1" ] && [ ! -f "$DISABLE_FILE" ]; then
      rm -f "$TRIPPED_FILE" "$PENDING_FILE" 2>/dev/null
      write_fails 0
      log_msg "module manually re-enabled by user; cleared previous tripped state"
      write_state "ready" "user_reenabled" ""
    fi
    if [ -f "$TRIPPED_FILE" ] || [ -f "$DISABLE_FILE" ]; then
      log_msg "post-fs-data.sh skipped because boot-guard already tripped"
      exit 10
    fi

    [ "$opt_enabled" = "1" ] || exit 0
    # Suppress automatic actions for this boot only, including duplicate early calls.
    if [ -f "$SAFE_NEXT_FILE" ]; then
      printf '%s\n' "$cur_boot_id" >"$SAFE_ACTIVE" || exit 10
      rm -f "$SAFE_NEXT_FILE"
      log_msg "one-shot safe boot active"
    fi
    if [ -f "$SAFE_ACTIVE" ]; then
      write_state "degraded" "safe_next_applied" ""
    else
      write_state "checking" "boot_pending" ""
    fi
    prev_boot_id=""
    if [ -f "$PENDING_FILE" ]; then
      prev_boot_id=$(cat "$PENDING_FILE" 2>/dev/null | tr -d '\r\n')
      # Ignore duplicate post-fs-data invocations inside the same kernel boot.
      if [ "$prev_boot_id" != "$cur_boot_id" ] || [ "$cur_boot_id" = "unknown" ]; then
        fails=$(read_fails)
        fails=$((fails + 1))
        write_fails "$fails"
        log_msg "previous boot did not complete (fail_count=${fails}/${opt_max_fails})"
        if [ "$fails" -ge "$opt_max_fails" ]; then
          trip_level2 "consecutive_boot_failures_${fails}"
          exit 10
        else
          # Level 1 staged mitigation: disable GKI LKM/SUSFS before trying core boot.
          disable_gki_guard
          log_msg "LEVEL1 DEGRADE: disabled GKI guard after 1st failed boot"
          write_state "degraded" "level1_disable_gki" ""
        fi
      fi
    fi

    printf '%s\n' "$cur_boot_id" >"$PENDING_FILE" 2>/dev/null
    chmod 600 "$PENDING_FILE" 2>/dev/null
    sync
    exit 0
    ;;

  watch)
    [ "$opt_enabled" = "1" ] || exit 0
    # Prevent duplicate watchdog instances
    if [ -f "$WATCH_PIDFILE" ]; then
      _old=$(cat "$WATCH_PIDFILE" 2>/dev/null)
      if [ -n "$_old" ] && kill -0 "$_old" 2>/dev/null && [ -r "/proc/$_old/cmdline" ]; then
        if tr '\0' ' ' <"/proc/$_old/cmdline" 2>/dev/null | grep -F "boot-guard.sh" >/dev/null 2>&1; then
          exit 0
        fi
      fi
    fi
    printf '%s\n' "$$" >"$WATCH_PIDFILE" 2>/dev/null
    trap 'rm -f "$WATCH_PIDFILE" 2>/dev/null' EXIT

    elapsed=0
    step=5
    ks_prev_pid=""
    ks_restarts=0
    ks_window_start=0

    GETPROP=/system/bin/getprop
    [ -x "$GETPROP" ] || GETPROP=getprop

    stable_pid=""
    stable_since=0
    deadline=$(((opt_boot_timeout + step - 1) / step * step))
    initial_deadline="$deadline"
    while [ "$elapsed" -le "$deadline" ]; do
      # A user may disable monitoring while a boot is in progress.
      load_conf
      [ "$opt_enabled" = 1 ] || exit 0
      ks_pid=$(pidof keystore2 2>/dev/null)
      case "$ks_pid" in ''|0|1|*[!0-9]*) ks_pid="" ;; esac
      if [ -z "$ks_pid" ] || [ "$("$GETPROP" sys.boot_completed 2>/dev/null)" != "1" ]; then
        stable_pid=""
      elif [ "$ks_pid" != "$stable_pid" ]; then
        stable_pid="$ks_pid"
        stable_since="$elapsed"
      elif [ $((elapsed - stable_since)) -ge 15 ]; then
        rm -f "$PENDING_FILE" 2>/dev/null
        write_fails 0
        action=boot_verified
        if ! snapshot_action save; then
          action=boot_verified_snapshot_failed
          log_msg "snapshot failed; previous snapshot retained"
        fi
        now_str=$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)
        write_state "healthy" "$action" "$now_str"
        log_msg "boot completed and verified healthy (keystore2 stable)"
        exit 0
      fi

      # Detect keystore2 crash-loop during boot (>= 4 PID changes within 45s)
      if [ -n "$ks_pid" ] && [ -n "$ks_prev_pid" ] && [ "$ks_pid" != "$ks_prev_pid" ]; then
        if [ "$ks_restarts" -eq 0 ]; then
          ks_window_start="$elapsed"
        fi
        if [ $((elapsed - ks_window_start)) -le 45 ]; then
          ks_restarts=$((ks_restarts + 1))
          log_msg "keystore2 restarted during boot ($ks_restarts times, pid $ks_prev_pid -> $ks_pid)"
          if [ "$ks_restarts" -ge 4 ]; then
            stop_omk_daemons
            trip_level2 "keystore2_crash_loop"
            exit 0
          fi
        else
          ks_restarts=1
          ks_window_start="$elapsed"
        fi
      fi
      [ -n "$ks_pid" ] && ks_prev_pid="$ks_pid"

      # Allow one final observation window if boot completed just at the limit.
      if [ "$elapsed" -eq "$initial_deadline" ] && [ -n "$stable_pid" ]; then
        deadline=$((stable_since + 15))
      fi
      [ "$elapsed" -lt "$deadline" ] || break
      sleep "$step"
      elapsed=$((elapsed + step))
    done

    # No stable service within the boot deadline.
    stop_omk_daemons
    trip_level2 "boot_timeout_${opt_boot_timeout}s"

    exit 0
    ;;
esac
exit 0
