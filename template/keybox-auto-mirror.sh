#!/system/bin/sh
# Third-party mirror auto-update for the installed Keybox.
#
# OFF by default. When the WebUI switch enables it, this script runs from
# service.sh every hour and, if less than a day remains, the current Keybox is
# revoked/suspended, or the current Keybox is invalid, tries the custom URL,
# Evoker's graded green=3 list, and GitHub raw sources below, installing the
# first Keybox that passes the native Keymint validator, revocation check, and
# expiry check.

MODDIR=${0%/*}
STATE_DIR=/data/adb/omk
CONF="$STATE_DIR/keybox-mirror.conf"
LAST="$STATE_DIR/keybox-mirror.last"
LOG="$STATE_DIR/keybox-mirror.log"
TMP="$STATE_DIR/keybox-mirror.tmp"
BACKUP="$STATE_DIR/keybox-mirror-backup.xml"
WINDOW_SECONDS=86400
COOLDOWN_SECONDS=21600
STATE_FILE="$STATE_DIR/keybox-mirror.state"
HISTORY="$STATE_DIR/keybox-history.log"
NOTIFY_STAMP="$STATE_DIR/keybox-notify.last"
FORCE=0
[ "$1" = "force" ] && FORCE=1

case "$(uname -m)" in
  aarch64|arm64) KEYMINT="$MODDIR/libs/arm64-v8a/keymint" ;;
  x86_64) KEYMINT="$MODDIR/libs/x86_64/keymint" ;;
  *) exit 0 ;;
esac
[ -x "$KEYMINT" ] || exit 0

mkdir -p "$STATE_DIR" 2>/dev/null
chmod 700 "$STATE_DIR" 2>/dev/null

log_message() {
  printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)" "$1" >>"$LOG" 2>/dev/null
  size=$(wc -c <"$LOG" 2>/dev/null | tr -d ' ')
  case "$size" in
    ''|*[!0-9]*) return 0 ;;
  esac
  if [ "$size" -gt 65536 ]; then
    tail -n 200 "$LOG" >"$LOG.tmp" 2>/dev/null && mv "$LOG.tmp" "$LOG" 2>/dev/null
  fi
}

enabled=0
custom_url=""
if [ -f "$CONF" ]; then
  configured=$(grep '^enabled=' "$CONF" 2>/dev/null | head -n 1)
  [ "$configured" = "enabled=1" ] && enabled=1
  custom_url=$(sed -n 's/^url=//p' "$CONF" 2>/dev/null | head -n 1 | tr -d '\r')
fi
if [ -n "$custom_url" ]; then
  case "$custom_url" in
    https://*) ;;
    *)
      log_message "ignoring non-HTTPS custom mirror URL: $custom_url"
      custom_url=""
      ;;
  esac
fi

now=$(date +%s 2>/dev/null)
case "$now" in
  ''|*[!0-9]*) exit 0 ;;
esac

RESULT=skipped
SOURCE=""
DETAIL=""
STATE_WRITTEN=0
write_state() {
  [ "$STATE_WRITTEN" = "1" ] && return 0
  [ -n "$now" ] || return 0
  next=0
  [ "$enabled" = "1" ] && next=$((now + 3600))
  printf 'last_check=%s\nnext_check=%s\nlast_result=%s\nlast_source=%s\nlast_detail=%s\n' \
    "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)" "$next" "$RESULT" "$SOURCE" "$DETAIL" >"$STATE_FILE" 2>/dev/null
  chmod 600 "$STATE_FILE" 2>/dev/null
  STATE_WRITTEN=1
}
trap 'write_state' EXIT

[ "$enabled" = "1" ] || [ "$FORCE" = "1" ] || { RESULT=disabled; DETAIL="mirror disabled"; exit 0; }

busybox=""
for candidate in \
  /data/adb/ksu/bin/busybox \
  /data/adb/magisk/busybox \
  /data/adb/ap/bin/busybox \
  /system/bin/busybox \
  /system/xbin/busybox; do
  if [ -x "$candidate" ]; then
    busybox="$candidate"
    break
  fi
done

# Pure POSIX awk UTC date parser: converts RFC 2822 ("Thu, 31 Dec 2026 06:21:33 +0000")
# or ISO-8601 ("2027-01-04T00:28:11Z") to Unix epoch without relying on toybox/busybox date -d.
to_epoch() {
  printf '%s\n' "$1" | awk '
    function days_before_year(y,   ym1) {
      ym1 = y - 1
      return ym1 * 365 + int(ym1 / 4) - int(ym1 / 100) + int(ym1 / 400) - 719162
    }
    function is_leap(y) {
      return (y % 4 == 0 && (y % 100 != 0 || y % 400 == 0))
    }
    BEGIN {
      m["Jan"]=1; m["Feb"]=2; m["Mar"]=3; m["Apr"]=4
      m["May"]=5; m["Jun"]=6; m["Jul"]=7; m["Aug"]=8
      m["Sep"]=9; m["Oct"]=10; m["Nov"]=11; m["Dec"]=12
      md[1]=0; md[2]=31; md[3]=59; md[4]=90; md[5]=120; md[6]=151
      md[7]=181; md[8]=212; md[9]=243; md[10]=273; md[11]=304; md[12]=334
    }
    {
      s = $0
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
      y = 0; mo = 0; d = 0; H = 0; M = 0; S = 0; tz = 0
      if (s ~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]/) {
        y = substr(s, 1, 4) + 0
        mo = substr(s, 6, 2) + 0
        d = substr(s, 9, 2) + 0
        if (length(s) >= 19) {
          H = substr(s, 12, 2) + 0
          M = substr(s, 15, 2) + 0
          S = substr(s, 18, 2) + 0
        }
      } else {
        n = split(s, a, /[[:space:]]+/)
        if (n >= 5 && (a[3] in m)) {
          d = a[2] + 0
          mo = m[a[3]]
          y = a[4] + 0
          split(a[5], t, ":")
          H = t[1] + 0; M = t[2] + 0; S = t[3] + 0
          if (n >= 6 && a[6] ~ /^[+-][0-9][0-9][0-9][0-9]$/) {
            sgn = (substr(a[6], 1, 1) == "-") ? -1 : 1
            tz = sgn * ((substr(a[6], 2, 2) + 0) * 3600 + (substr(a[6], 4, 2) + 0) * 60)
          }
        }
      }
      if (y < 1970 || mo < 1 || mo > 12 || d < 1 || d > 31) exit 1
      days = days_before_year(y) + md[mo] + (d - 1)
      if (mo > 2 && is_leap(y)) days++
      epoch = days * 86400 + H * 3600 + M * 60 + S - tz
      printf "%.0f\n", epoch
    }
  ' 2>/dev/null
}

# Return the earliest (minimum numeric epoch) valid_until from inspector JSON.
inspector_min_expiry() {
  _json="$1"
  _min=""
  _dates=$(printf '%s' "$_json" \
    | grep -o '"valid_until"[[:space:]]*:[[:space:]]*"[^"]*"' \
    | cut -d'"' -f4)
  [ -n "$_dates" ] || return 1
  while IFS= read -r _d; do
    [ -n "$_d" ] || continue
    _ep=$(to_epoch "$_d")
    case "$_ep" in
      ''|*[!0-9]*) continue ;;
    esac
    if [ -z "$_min" ] || [ "$_ep" -lt "$_min" ]; then
      _min="$_ep"
    fi
  done <<EOF
$_dates
EOF
  [ -n "$_min" ] || return 1
  printf '%s\n' "$_min"
}

has_base64() {
  if command -v base64 >/dev/null 2>&1; then
    return 0
  fi
  if [ -n "$busybox" ] && "$busybox" --list 2>/dev/null | grep -qx base64; then
    return 0
  fi
  return 1
}

run_base64_encode() {
  if command -v base64 >/dev/null 2>&1; then
    base64 "$1" 2>/dev/null | tr -d '\r\n'
  else
    "$busybox" base64 "$1" 2>/dev/null | tr -d '\r\n'
  fi
}

run_base64_decode() {
  if command -v base64 >/dev/null 2>&1; then
    base64 -d "$1" >"$2" 2>/dev/null
  else
    "$busybox" base64 -d "$1" >"$2" 2>/dev/null
  fi
}

# Keymint enforces WEBUI_KEYBOX_CHUNK_BYTES = 48 KiB per CLI arg (max 4 chunks).
install_keybox_chunked() {
  _b64="$1"
  _len=${#_b64}
  if [ "$_len" -le 45000 ]; then
    "$KEYMINT" --webui-install-keybox "$_b64" 2>/dev/null
    return $?
  fi
  _c1=$(printf '%s' "$_b64" | cut -c1-45000)
  _c2=$(printf '%s' "$_b64" | cut -c45001-90000)
  _c3=$(printf '%s' "$_b64" | cut -c90001-135000)
  _c4=$(printf '%s' "$_b64" | cut -c135001-180000)
  set -- "$_c1"
  [ -n "$_c2" ] && set -- "$@" "$_c2"
  [ -n "$_c3" ] && set -- "$@" "$_c3"
  [ -n "$_c4" ] && set -- "$@" "$_c4"
  "$KEYMINT" --webui-install-keybox "$@" 2>/dev/null
}

restore_backup() {
  if [ -s "$BACKUP" ]; then
    _backup_b64=$(run_base64_encode "$BACKUP")
    [ -n "$_backup_b64" ] && install_keybox_chunked "$_backup_b64" >/dev/null 2>&1
  fi
}

last=0
[ -f "$LAST" ] && last=$(cat "$LAST" 2>/dev/null)
case "$last" in
  ''|*[!0-9]*) last=0 ;;
esac

current_valid=1
current_revoked=0
expires=0
remaining=0
trigger_reason="force"

inspector=$("$KEYMINT" --webui-get-keybox-inspector 2>/dev/null)
if [ -z "$inspector" ] || printf '%s' "$inspector" | grep -q '"valid"[[:space:]]*:[[:space:]]*false'; then
  current_valid=0
  trigger_reason="invalid_keybox"
  log_message "installed Keybox is missing or invalid; will attempt recovery"
else
  expires=$(inspector_min_expiry "$inspector")
  case "$expires" in
    ''|*[!0-9]*)
      current_valid=0
      trigger_reason="unparseable_expiry"
      log_message "cannot parse installed Keybox expiry; will attempt recovery"
      ;;
    *)
      remaining=$((expires - now))
      ;;
  esac
fi

if [ "$current_valid" = "1" ]; then
  current_rev=$("$KEYMINT" --webui-check-keybox-revocation 2>/dev/null)
  case "$current_rev" in
    revoked|suspended)
      current_revoked=1
      trigger_reason="$current_rev"
      log_message "installed Keybox is $current_rev; forcing immediate update"
      ;;
  esac
fi

urgent=0
if [ "$current_valid" = "0" ] || [ "$current_revoked" = "1" ] || [ "$remaining" -le 0 ]; then
  urgent=1
fi

if [ "$FORCE" = "0" ] && [ "$urgent" = "0" ]; then
  if [ $((now - last)) -lt "$COOLDOWN_SECONDS" ]; then
    RESULT=cooldown
    DETAIL="cooldown"
    exit 0
  fi
  if [ "$remaining" -ge "$WINDOW_SECONDS" ]; then
    RESULT=not_due
    DETAIL="remaining ${remaining}s"
    exit 0
  fi
  trigger_reason="expiring_soon"
elif [ "$FORCE" = "0" ] && [ "$remaining" -le 0 ] && [ "$current_valid" = "1" ] && [ "$current_revoked" = "0" ]; then
  trigger_reason="expired"
  log_message "installed Keybox is expired; forcing update"
fi

record_result() {
  result="$1"
  source_url="$2"
  detail="$3"
  RESULT="$result"
  SOURCE="$source_url"
  DETAIL="$detail"
  write_state
  printf '%s\t%s\t%s\t%s\n' \
    "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)" "$result" "$source_url" "$detail" >>"$HISTORY" 2>/dev/null
  size=$(wc -c <"$HISTORY" 2>/dev/null | tr -d ' ')
  case "$size" in
    ''|*[!0-9]*) ;; *)
      [ "$size" -gt 32768 ] && { tail -n 100 "$HISTORY" >"$HISTORY.tmp" 2>/dev/null && mv "$HISTORY.tmp" "$HISTORY"; }
      ;;
  esac
}

# $1 = message, $2 = "force" to bypass cooldown (used for final update result)
notify_user() {
  message="$1"
  bypass="$2"
  command -v cmd >/dev/null 2>&1 || return 0
  if [ "$bypass" != "force" ]; then
    last_notify=0
    [ -f "$NOTIFY_STAMP" ] && last_notify=$(cat "$NOTIFY_STAMP" 2>/dev/null)
    case "$last_notify" in ''|*[!0-9]*) last_notify=0 ;; esac
    [ $((now - last_notify)) -ge 21600 ] || return 0
    date +%s >"$NOTIFY_STAMP" 2>/dev/null
  fi
  cmd notification post -S bigtext -t "CustomMyKeymint" keybox "$message" >/dev/null 2>&1 || true
}

download() {
  source_url="$1"
  target="$2"
  rm -f "$target" 2>/dev/null
  if command -v curl >/dev/null 2>&1; then
    if curl -fsSL --connect-timeout 10 --max-time 30 -o "$target" "$source_url" 2>/dev/null && [ -s "$target" ]; then
      return 0
    fi
    rm -f "$target" 2>/dev/null
  fi
  if [ -n "$busybox" ] && "$busybox" --list 2>/dev/null | grep -qx wget; then
    if "$busybox" wget -q -T 20 -O "$target" "$source_url" 2>/dev/null && [ -s "$target" ]; then
      return 0
    fi
    rm -f "$target" 2>/dev/null
  fi
  return 1
}

if ! has_base64; then
  RESULT=failed
  DETAIL="base64 unavailable"
  log_message "base64 unavailable; skipping"
  exit 0
fi

log_message "trigger=${trigger_reason} remaining=${remaining}s; trying mirror sources"
success=0
LIST="$STATE_DIR/keybox-mirror.list"
JSON="$STATE_DIR/keybox-mirror.json"
LINES="$STATE_DIR/keybox-mirror.lines"
: >"$LIST" 2>/dev/null

# Custom user-configured HTTPS URL gets highest priority when set.
[ -n "$custom_url" ] && printf '%s\n' "$custom_url" >>"$LIST"

# Evoker publishes a graded list; take only entries with green=3 and no CRL
# revocation. Parse by JSON object blocks so formatting changes do not break it.
if download "https://evoker.qzz.io/keys.json" "$JSON"; then
  tr '\r\n' '  ' <"$JSON" \
    | tr '}' '\n' \
    | awk '
      /"green"[[:space:]]*:[[:space:]]*3([^0-9]|$)/ && /"crl_revoked"[[:space:]]*:[[:space:]]*false/ {
        if (match($0, /"file"[[:space:]]*:[[:space:]]*"[^"]+"/)) {
          s = substr($0, RSTART, RLENGTH)
          sub(/.*"file"[[:space:]]*:[[:space:]]*"/, "", s)
          sub(/"$/, "", s)
          if (s != "") print s
        }
      }
    ' >"$LINES" 2>/dev/null
  count=0
  while IFS= read -r file; do
    [ -n "$file" ] || continue
    printf '%s\n' "https://evoker.qzz.io/$file" >>"$LIST"
    count=$((count + 1))
    [ "$count" -ge 3 ] && break
  done <"$LINES"
  rm -f "$JSON" "$LINES" 2>/dev/null
fi

printf '%s\n' \
  "https://raw.githubusercontent.com/dare-devil-ex/keyboxxBot/main/keybox.xml" \
  "https://raw.githubusercontent.com/Yurii0307/yurikey/main/key" \
  "https://raw.githubusercontent.com/wangyishanjiadao/kp-keybox/main/key" >>"$LIST"
chmod 600 "$LIST" 2>/dev/null

while IFS= read -r source_url; do
  [ -n "$source_url" ] || continue
  rm -f "$TMP" "$TMP.xml" 2>/dev/null
  if ! download "$source_url" "$TMP"; then
    log_message "download failed: $source_url"
    continue
  fi
  # The GitHub sources publish base64-wrapped XML; accept plain XML too.
  xml="$TMP"
  if ! grep -q '<AndroidAttestation' "$TMP" 2>/dev/null; then
    run_base64_decode "$TMP" "$TMP.xml"
    xml="$TMP.xml"
  fi
  size=$(wc -c <"$xml" 2>/dev/null | tr -d ' ')
  case "$size" in
    ''|*[!0-9]*) size=0 ;;
  esac
  if [ "$size" -lt 100 ] || [ "$size" -gt 65536 ]; then
    log_message "invalid size ${size}: $source_url"
    rm -f "$TMP" "$TMP.xml" 2>/dev/null
    continue
  fi
  if ! grep -q '<AndroidAttestation' "$xml" 2>/dev/null || ! grep -q 'PrivateKey' "$xml" 2>/dev/null; then
    log_message "not a keybox: $source_url"
    rm -f "$TMP" "$TMP.xml" 2>/dev/null
    continue
  fi

  rm -f "$BACKUP" 2>/dev/null
  if [ "$current_valid" = "1" ] && [ -s /data/misc/keystore/omk/keybox.xml ]; then
    cp -f /data/misc/keystore/omk/keybox.xml "$BACKUP" 2>/dev/null
    chmod 600 "$BACKUP" 2>/dev/null
  fi

  encoded=$(run_base64_encode "$xml")
  rm -f "$TMP" "$TMP.xml" 2>/dev/null
  if [ -z "$encoded" ]; then
    log_message "encode failed: $source_url"
    continue
  fi
  result=$(install_keybox_chunked "$encoded")
  if [ "$result" = "ok" ]; then
    # Verify revocation status against Google's attestation status list.
    revocation=$("$KEYMINT" --webui-check-keybox-revocation 2>/dev/null)
    case "$revocation" in
      revoked|suspended)
        log_message "mirror Keybox is $revocation ($source_url); restoring previous Keybox"
        restore_backup
        continue
        ;;
    esac

    # Verify the newly installed Keybox is not already expired and improves on a valid chain.
    new_inspector=$("$KEYMINT" --webui-get-keybox-inspector 2>/dev/null)
    new_expires=$(inspector_min_expiry "$new_inspector")
    case "$new_expires" in
      ''|*[!0-9]*)
        log_message "mirror Keybox expiry unreadable ($source_url); restoring previous Keybox"
        restore_backup
        continue
        ;;
    esac
    if [ "$new_expires" -le "$now" ]; then
      log_message "mirror Keybox is already expired ($source_url); restoring previous Keybox"
      restore_backup
      continue
    fi
    if [ "$current_valid" = "1" ] && [ "$current_revoked" = "0" ] && [ "$remaining" -gt 0 ] && [ "$new_expires" -le "$expires" ]; then
      log_message "mirror Keybox expires no later than current ($source_url); restoring previous Keybox"
      restore_backup
      continue
    fi

    date +%s >"$LAST" 2>/dev/null
    # Keep a timestamped copy of the replaced Keybox so the WebUI can roll back.
    backup_dir="$STATE_DIR/keybox-backups"
    mkdir -p "$backup_dir" 2>/dev/null && chmod 700 "$backup_dir" 2>/dev/null
    if [ -s "$BACKUP" ]; then
      cp -f "$BACKUP" "$backup_dir/keybox-auto-$(date '+%Y%m%d-%H%M%S').xml" 2>/dev/null
      chmod 600 "$backup_dir"/keybox-auto-*.xml 2>/dev/null
      ls -1t "$backup_dir"/keybox-auto-*.xml 2>/dev/null | tail -n +21 | while IFS= read -r old; do rm -f "$old"; done
    fi
    log_message "installed from $source_url (revocation: ${revocation:-unknown}, expires: $new_expires)"
    record_result ok "$source_url" "revocation=${revocation:-unknown}"
    notify_user "Keybox 已自动更新完成（原因：${trigger_reason}）" force
    success=1
    break
  fi
  log_message "validator rejected $source_url: $(printf '%s' "$result" | head -c 160)"
done <"$LIST"
rm -f "$LIST" "$BACKUP" 2>/dev/null

[ "$success" = "1" ] || {
  log_message "no mirror produced a valid Keybox"
  record_result failed "" "no valid mirror source"
  notify_user "Keybox 自动更新失败，请打开工具查看或前往 TS 密钥仓库更换"
}
exit 0
