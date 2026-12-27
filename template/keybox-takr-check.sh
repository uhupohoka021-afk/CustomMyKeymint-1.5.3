#!/system/bin/sh
# TS Keybox Repository (T.A.K.R. - https://keybox.kowx712.cc) automatic
# device/hardware + keybox detector, notification helper, and WebUI install helper.
#
# Modes:
#   check (default)           - hourly background check (honors enabled=1 default)
#   force                     - run check immediately regardless of enabled/cooldown
#   status                    - print current config + last saved state
#   set-enabled 0|1           - toggle background check & reminder
#   install-b64 <c1> [c2...]  - backup current keybox, install chunked base64, verify

MODDIR=${0%/*}
STATE_DIR=/data/adb/omk
CONF="$STATE_DIR/keybox-takr.conf"
STATE_FILE="$STATE_DIR/keybox-takr.state"
NOTIFY_STAMP="$STATE_DIR/keybox-takr-notify.last"
HISTORY="$STATE_DIR/keybox-history.log"
BACKUP_DIR="$STATE_DIR/keybox-backups"
KEYBOX_PATH=/data/misc/keystore/omk/keybox.xml
TAKR_API="https://keybox.kowx712.cc/api/keyboxes"
WINDOW_SECONDS=86400
NOTIFY_COOLDOWN=21600

MODE=${1:-check}

case "$(uname -m)" in
  aarch64|arm64) KEYMINT="$MODDIR/libs/arm64-v8a/keymint" ;;
  x86_64) KEYMINT="$MODDIR/libs/x86_64/keymint" ;;
  *) KEYMINT="" ;;
esac
[ -x /data/adb/omk/keymint ] && KEYMINT=/data/adb/omk/keymint

mkdir -p "$STATE_DIR" 2>/dev/null
chmod 700 "$STATE_DIR" 2>/dev/null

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

read_enabled() {
  _en=1
  if [ -f "$CONF" ]; then
    _line=$(grep '^enabled=' "$CONF" 2>/dev/null | head -n 1 | tr -d '\r')
    [ "$_line" = "enabled=0" ] && _en=0
    [ "$_line" = "enabled=1" ] && _en=1
  fi
  printf '%s' "$_en"
}

if [ "$MODE" = "set-enabled" ]; then
  case "$2" in
    0|1)
      printf 'enabled=%s\n' "$2" >"$CONF" 2>/dev/null || exit 1
      chmod 600 "$CONF" 2>/dev/null
      printf 'enabled=%s\n' "$2"
      exit 0
      ;;
    *)
      printf 'invalid enabled value\n' >&2
      exit 2
      ;;
  esac
fi

if [ "$MODE" = "status" ]; then
  printf 'enabled=%s\n' "$(read_enabled)"
  [ -f "$STATE_FILE" ] && cat "$STATE_FILE" 2>/dev/null
  exit 0
fi

if [ "$MODE" = "install-b64" ]; then
  shift
  [ -x "$KEYMINT" ] || { printf 'keymint_missing\n' >&2; exit 3; }
  [ "$#" -ge 1 ] || { printf 'empty_payload\n' >&2; exit 2; }
  mkdir -p "$BACKUP_DIR" 2>/dev/null && chmod 700 "$BACKUP_DIR" 2>/dev/null
  if [ -s "$KEYBOX_PATH" ]; then
    backup_file="$BACKUP_DIR/keybox-takr-$(date '+%Y%m%d-%H%M%S').xml"
    cp -f "$KEYBOX_PATH" "$backup_file" 2>/dev/null
    chmod 600 "$backup_file" 2>/dev/null
    ls -1t "$BACKUP_DIR"/keybox-*.xml 2>/dev/null | tail -n +21 | while IFS= read -r old; do rm -f "$old"; done
  fi
  result=$("$KEYMINT" --webui-install-keybox "$@" 2>&1)
  if [ "$result" != "ok" ]; then
    printf '%s\n' "$result" >&2
    exit 4
  fi
  rev=$("$KEYMINT" --webui-check-keybox-revocation 2>/dev/null)
  printf '%s\t%s\t%s\t%s\n' \
    "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)" "ok" "https://keybox.kowx712.cc" "takr_install revocation=${rev:-unknown}" >>"$HISTORY" 2>/dev/null
  printf 'ok\t%s\n' "${rev:-unknown}"
  exit 0
fi

[ -x "$KEYMINT" ] || exit 0
enabled=$(read_enabled)
if [ "$MODE" != "force" ] && [ "$enabled" != "1" ]; then
  exit 0
fi

now=$(date +%s 2>/dev/null)
case "$now" in
  ''|*[!0-9]*) exit 0 ;;
esac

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

json_field() {
  printf '%s' "$1" | sed -n "s/.*\"$2\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" | head -n 1
}

diag_status() {
  printf '%s' "$1" | sed -n "s/.*\"$2\"[[:space:]]*:[[:space:]]*{[^}]*\"status\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" | head -n 1
}

download() {
  source_url="$1"
  target="$2"
  rm -f "$target" 2>/dev/null
  if command -v curl >/dev/null 2>&1; then
    if curl -fsSL -H "Accept: application/json" --connect-timeout 10 --max-time 20 -o "$target" "$source_url" 2>/dev/null && [ -s "$target" ]; then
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

# 1. Detect device model & hardware capabilities (TEE / StrongBox / RKP)
GETPROP=/system/bin/getprop
[ -x "$GETPROP" ] || GETPROP=getprop
device_brand=$("$GETPROP" ro.product.manufacturer 2>/dev/null | tr -d '\r\n')
device_model=$("$GETPROP" ro.product.model 2>/dev/null | tr -d '\r\n')
device_android=$("$GETPROP" ro.build.version.release 2>/dev/null | tr -d '\r\n')
device_sdk=$("$GETPROP" ro.build.version.sdk 2>/dev/null | tr -d '\r\n')

diag=$("$KEYMINT" --webui-get-diagnostics 2>/dev/null)
hw_tee=$(diag_status "$diag" tee)
hw_strongbox=$(diag_status "$diag" strongbox)
hw_rkp_tee=$(diag_status "$diag" rkp_tee)
hw_rkp_strongbox=$(diag_status "$diag" rkp_strongbox)
svc_keymint=$(diag_status "$diag" keymint)
svc_injector=$(diag_status "$diag" injector)
[ -n "$hw_tee" ] || hw_tee="unknown"
[ -n "$hw_strongbox" ] || hw_strongbox="unknown"
[ -n "$hw_rkp_tee" ] || hw_rkp_tee="unknown"
[ -n "$hw_rkp_strongbox" ] || hw_rkp_strongbox="unknown"
[ -n "$svc_keymint" ] || svc_keymint="unknown"
[ -n "$svc_injector" ] || svc_injector="unknown"

# 2. Detect local Keybox status, source, hardware level, expiry, revocation
kb_state=$("$KEYMINT" --webui-get-keybox-state 2>/dev/null)
local_source=$(json_field "$kb_state" source)
local_level=$(json_field "$kb_state" level)
[ -n "$local_source" ] || local_source="unknown"
[ -n "$local_level" ] || local_level="unknown"

local_status="ok"
local_expiry_epoch=0
local_remaining=0
local_revocation="not_checked"

inspector=$("$KEYMINT" --webui-get-keybox-inspector 2>/dev/null)
if [ -z "$inspector" ] || printf '%s' "$inspector" | grep -q '"valid"[[:space:]]*:[[:space:]]*false'; then
  local_status="invalid"
else
  local_expiry_epoch=$(inspector_min_expiry "$inspector")
  case "$local_expiry_epoch" in
    ''|*[!0-9]*)
      local_expiry_epoch=0
      local_status="invalid"
      ;;
    *)
      local_remaining=$((local_expiry_epoch - now))
      if [ "$local_remaining" -le 0 ]; then
        local_status="expired"
      elif [ "$local_remaining" -lt "$WINDOW_SECONDS" ]; then
        local_status="expiring"
      fi
      ;;
  esac
fi

if [ "$local_status" != "invalid" ]; then
  local_revocation=$("$KEYMINT" --webui-check-keybox-revocation 2>/dev/null)
  [ -n "$local_revocation" ] || local_revocation="not_checked"
  case "$local_revocation" in
    revoked|suspended)
      local_status="$local_revocation"
      ;;
  esac
fi

# 3. Query TS Keybox Repo for both general best AND StrongBox-capable best
best_id=""
best_expiry=""
best_expiry_epoch=0
best_format=""
best_rkp=""

best_sb_id=""
best_sb_expiry=""
best_sb_expiry_epoch=0
best_sb_format=""
best_sb_rkp=""

api_ok=0

TMP_JSON="$STATE_DIR/keybox-takr.json.$$"
if download "$TAKR_API" "$TMP_JSON"; then
  api_ok=1
  parsed=$(tr '\r\n' '  ' <"$TMP_JSON" \
    | tr '}' '\n' \
    | awk -v now="$now" '
      function days_before_year(y,   ym1) {
        ym1 = y - 1
        return ym1 * 365 + int(ym1 / 4) - int(ym1 / 100) + int(ym1 / 400) - 719162
      }
      function is_leap(y) {
        return (y % 4 == 0 && (y % 100 != 0 || y % 400 == 0))
      }
      function iso_epoch(s,   y, mo, d, H, M, S, days) {
        if (s !~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]/) return 0
        y = substr(s, 1, 4) + 0
        mo = substr(s, 6, 2) + 0
        d = substr(s, 9, 2) + 0
        H = 0; M = 0; S = 0
        if (length(s) >= 19) {
          H = substr(s, 12, 2) + 0
          M = substr(s, 15, 2) + 0
          S = substr(s, 18, 2) + 0
        }
        if (y < 1970 || mo < 1 || mo > 12 || d < 1 || d > 31) return 0
        days = days_before_year(y) + md[mo] + (d - 1)
        if (mo > 2 && is_leap(y)) days++
        return days * 86400 + H * 3600 + M * 60 + S
      }
      BEGIN {
        md[1]=0; md[2]=31; md[3]=59; md[4]=90; md[5]=120; md[6]=151
        md[7]=181; md[8]=212; md[9]=243; md[10]=273; md[11]=304; md[12]=334
        best_ep = 0; best_id = ""; best_exp = ""; best_fmt = ""; best_rkp = ""
        best_hw_ep = 0; best_hw_id = ""; best_hw_exp = ""; best_hw_fmt = ""
        sb_ep = 0; sb_id = ""; sb_exp = ""; sb_fmt = ""; sb_rkp = ""
        sb_hw_ep = 0; sb_hw_id = ""; sb_hw_exp = ""; sb_hw_fmt = ""
      }
      /"status"[[:space:]]*:[[:space:]]*"valid"/ {
        id = ""; exps = ""; fmt = ""; rkp = "false"; has_sb = 0
        if (match($0, /"id"[[:space:]]*:[[:space:]]*[0-9]+/)) {
          id = substr($0, RSTART, RLENGTH)
          sub(/.*:[[:space:]]*/, "", id)
        }
        if (match($0, /"nearest_expiry"[[:space:]]*:[[:space:]]*"[^"]+"/)) {
          exps = substr($0, RSTART, RLENGTH)
          sub(/.*"nearest_expiry"[[:space:]]*:[[:space:]]*"/, "", exps)
          sub(/"$/, "", exps)
        }
        if (match($0, /"key_format"[[:space:]]*:[[:space:]]*"[^"]+"/)) {
          fmt = substr($0, RSTART, RLENGTH)
          sub(/.*"key_format"[[:space:]]*:[[:space:]]*"/, "", fmt)
          sub(/"$/, "", fmt)
        }
        if ($0 ~ /"is_rkp"[[:space:]]*:[[:space:]]*true/) {
          rkp = "true"
        }
        if ($0 ~ /"strongbox"[[:space:]]*:[[:space:]]*\[[[:space:]]*"/) {
          has_sb = 1
        }
        if (id != "" && exps != "") {
          ep = iso_epoch(exps)
          if (ep > now) {
            if (ep > best_ep) {
              best_ep = ep; best_id = id; best_exp = exps; best_fmt = fmt; best_rkp = rkp
            }
            if (rkp == "false" && ep > best_hw_ep) {
              best_hw_ep = ep; best_hw_id = id; best_hw_exp = exps; best_hw_fmt = fmt
            }
            if (has_sb && ep > sb_ep) {
              sb_ep = ep; sb_id = id; sb_exp = exps; sb_fmt = fmt; sb_rkp = rkp
            }
            if (has_sb && rkp == "false" && ep > sb_hw_ep) {
              sb_hw_ep = ep; sb_hw_id = id; sb_hw_exp = exps; sb_hw_fmt = fmt
            }
          }
        }
      }
      END {
        # Prefer non-RKP OEM hardware keyboxes (avoid orange ProvisioningInfo mismatches on unlocked BL).
        if (best_hw_id != "") {
          best_id = best_hw_id; best_exp = best_hw_exp; best_ep = best_hw_ep; best_fmt = best_hw_fmt; best_rkp = "false"
        }
        if (sb_hw_id != "") {
          sb_id = sb_hw_id; sb_exp = sb_hw_exp; sb_ep = sb_hw_ep; sb_fmt = sb_hw_fmt; sb_rkp = "false"
        }
        printf "%s|%s|%.0f|%s|%s|%s|%s|%.0f|%s|%s\n", \
          best_id, best_exp, best_ep, best_fmt, best_rkp, \
          sb_id, sb_exp, sb_ep, sb_fmt, sb_rkp
      }
    ' 2>/dev/null)
  if [ -n "$parsed" ]; then
    IFS='|' read -r best_id best_expiry best_expiry_epoch best_format best_rkp \
      best_sb_id best_sb_expiry best_sb_expiry_epoch best_sb_format best_sb_rkp <<EOF
$parsed
EOF
  fi
fi
rm -f "$TMP_JSON" 2>/dev/null

# 4. Match best keybox & recommended jump action for this device
matched_id="$best_id"
matched_expiry="$best_expiry"
matched_expiry_epoch="$best_expiry_epoch"
matched_format="$best_format"
matched_rkp="$best_rkp"
matched_type="tee"

if [ "$hw_strongbox" = "available" ] && [ -n "$best_sb_id" ]; then
  matched_id="$best_sb_id"
  matched_expiry="$best_sb_expiry"
  matched_expiry_epoch="$best_sb_expiry_epoch"
  matched_format="$best_sb_format"
  matched_rkp="$best_sb_rkp"
  matched_type="strongbox"
fi

recommended_action="integrity_preset"
if [ "$local_status" != "ok" ]; then
  recommended_action="takr_replace"
elif [ "$hw_strongbox" = "available" ] && [ "$local_level" != "strongbox" ] && [ -n "$best_sb_id" ]; then
  recommended_action="takr_strongbox"
elif [ "$local_source" = "unknown" ] && { [ "$hw_rkp_tee" = "available" ] || [ "$hw_rkp_strongbox" = "available" ]; }; then
  recommended_action="rkp_issue"
fi

case "$matched_expiry_epoch" in ''|*[!0-9]*) matched_expiry_epoch=0 ;; esac
case "$local_expiry_epoch" in ''|*[!0-9]*) local_expiry_epoch=0 ;; esac

has_newer=0
if [ -n "$matched_id" ]; then
  if [ "$local_status" != "ok" ] || [ "$matched_expiry_epoch" -gt "$local_expiry_epoch" ]; then
    has_newer=1
  fi
fi

{
  printf 'last_check=%s\n' "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)"
  printf 'api_ok=%s\n' "$api_ok"
  printf 'device_brand=%s\n' "$device_brand"
  printf 'device_model=%s\n' "$device_model"
  printf 'device_android=%s\n' "$device_android"
  printf 'device_sdk=%s\n' "$device_sdk"
  printf 'hw_tee=%s\n' "$hw_tee"
  printf 'hw_strongbox=%s\n' "$hw_strongbox"
  printf 'hw_rkp_tee=%s\n' "$hw_rkp_tee"
  printf 'hw_rkp_strongbox=%s\n' "$hw_rkp_strongbox"
  printf 'svc_keymint=%s\n' "$svc_keymint"
  printf 'svc_injector=%s\n' "$svc_injector"
  printf 'local_status=%s\n' "$local_status"
  printf 'local_source=%s\n' "$local_source"
  printf 'local_level=%s\n' "$local_level"
  printf 'local_expiry_epoch=%s\n' "$local_expiry_epoch"
  printf 'local_remaining=%s\n' "$local_remaining"
  printf 'local_revocation=%s\n' "$local_revocation"
  printf 'best_id=%s\n' "$best_id"
  printf 'best_expiry=%s\n' "$best_expiry"
  printf 'best_expiry_epoch=%s\n' "$best_expiry_epoch"
  printf 'best_format=%s\n' "$best_format"
  printf 'best_rkp=%s\n' "$best_rkp"
  printf 'best_sb_id=%s\n' "$best_sb_id"
  printf 'best_sb_expiry=%s\n' "$best_sb_expiry"
  printf 'best_sb_expiry_epoch=%s\n' "$best_sb_expiry_epoch"
  printf 'matched_id=%s\n' "$matched_id"
  printf 'matched_expiry=%s\n' "$matched_expiry"
  printf 'matched_format=%s\n' "$matched_format"
  printf 'matched_rkp=%s\n' "$matched_rkp"
  printf 'matched_type=%s\n' "$matched_type"
  printf 'recommended_action=%s\n' "$recommended_action"
  printf 'has_newer=%s\n' "$has_newer"
} >"$STATE_FILE" 2>/dev/null
chmod 600 "$STATE_FILE" 2>/dev/null

if [ "$local_status" != "ok" ] && command -v cmd >/dev/null 2>&1; then
  last_notify=0
  [ -f "$NOTIFY_STAMP" ] && last_notify=$(cat "$NOTIFY_STAMP" 2>/dev/null)
  case "$last_notify" in ''|*[!0-9]*) last_notify=0 ;; esac
  if [ $((now - last_notify)) -ge "$NOTIFY_COOLDOWN" ]; then
    date +%s >"$NOTIFY_STAMP" 2>/dev/null
    case "$local_status" in
      revoked) reason="已被 Google 吊销" ;;
      suspended) reason="已被 Google 暂停" ;;
      expired) reason="已过期" ;;
      expiring) reason="剩余不足 1 天" ;;
      *) reason="当前无效" ;;
    esac
    if [ -n "$matched_id" ]; then
      short_exp=$(printf '%s' "$matched_expiry" | cut -c1-10)
      msg="Keybox ${reason}，已为本机匹配 TS 仓库密钥 TAKR ${matched_id}（${matched_type}，到期 ${short_exp}），请打开模块 WebUI 一键更换"
    else
      msg="Keybox ${reason}，请打开模块 WebUI 前往 TS 密钥仓库更换"
    fi
    cmd notification post -S bigtext -t "CustomMyKeymint" keybox_takr "$msg" >/dev/null 2>&1 || true
  fi
fi

if [ "$MODE" = "force" ]; then
  printf 'enabled=%s\n' "$enabled"
  cat "$STATE_FILE" 2>/dev/null
fi
exit 0
