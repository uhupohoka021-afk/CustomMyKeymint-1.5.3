#!/system/bin/sh
# Read or change trust.vb_hash in OMK's config.toml, then ask the keymint
# daemon wrapper to restart keymint. Modes:
#   get      - print {"value":"...","device":"..."}
#   set VAL  - set auto, random or exactly 64 hex chars; request restart

MODE=$1
CFG=/data/misc/keystore/omk/config.toml
STATE_DIR=/data/adb/omk
MARKER=$STATE_DIR/restart.keymint
TMP=

cleanup() {
  [ -n "$TMP" ] && rm -f "$TMP"
}
trap cleanup EXIT HUP INT TERM

normalize() {
  printf '%s' "$1" | tr -d '[:space:]' | tr 'A-F' 'a-f'
}

valid_value() {
  case "$1" in
    auto|random) return 0 ;;
  esac
  case "$1" in
    *[!0-9a-f]*|'') return 1 ;;
  esac
  [ "${#1}" -eq 64 ]
}

read_current() {
  awk '
    BEGIN { in_trust = 0 }
    /^[[:space:]]*\[[[:space:]]*[A-Za-z0-9_.-]+[[:space:]]*\]([[:space:]]*#.*)?[[:space:]]*$/ {
      in_trust = ($0 ~ /^[[:space:]]*\[[[:space:]]*trust[[:space:]]*\]([[:space:]]*#.*)?[[:space:]]*$/)
      next
    }
    in_trust && /^[[:space:]]*vb_hash[[:space:]]*=/ {
      line = $0
      sub(/^[^=]*=[[:space:]]*/, "", line)
      sub(/[[:space:]]*#.*$/, "", line)
      gsub(/^"|"$/, "", line)
      print line
      exit
    }
  ' "$CFG"
}

current=
if [ -f "$CFG" ]; then
  current=$(read_current | tr 'A-F' 'a-f' | tr -d '[:space:]')
fi
if ! valid_value "$current"; then
  current=
fi

if [ "$MODE" = "get" ]; then
  [ -f "$CFG" ] || {
    printf 'boot_hash_config_missing\n' >&2
    exit 3
  }

  if [ -x /system/bin/getprop ]; then
    device=$(/system/bin/getprop ro.boot.vbmeta.digest 2>/dev/null)
  else
    device=$(getprop ro.boot.vbmeta.digest 2>/dev/null)
  fi
  device=$(printf '%s' "$device" | tr 'A-F' 'a-f' | tr -d '[:space:]')
  if ! valid_value "$device" || [ "$device" = "auto" ] || [ "$device" = "random" ]; then
    device=
  fi
  printf '{"value":"%s","device":"%s"}\n' "$current" "$device"
  exit 0
fi

if [ "$MODE" != "set" ]; then
  printf 'boot_hash_bad_mode\n' >&2
  exit 2
fi

VALUE=$(normalize "$2")
case "$VALUE" in
  0x*) VALUE=${VALUE#0x} ;;
esac
if ! valid_value "$VALUE"; then
  printf 'boot_hash_invalid\n' >&2
  exit 2
fi

[ -f "$CFG" ] || {
  printf 'boot_hash_config_missing\n' >&2
  exit 3
}

previous=$current
TMP="${CFG}.tmp.$$"
umask 077

if ! awk -v value="$VALUE" '
  BEGIN { in_trust = 0; found = 0; wrote = 0 }
  /^[[:space:]]*\[[[:space:]]*[A-Za-z0-9_.-]+[[:space:]]*\]([[:space:]]*#.*)?[[:space:]]*$/ {
    if (in_trust && !wrote) {
      print "vb_hash = \"" value "\""
      wrote = 1
    }
    in_trust = ($0 ~ /^[[:space:]]*\[[[:space:]]*trust[[:space:]]*\]([[:space:]]*#.*)?[[:space:]]*$/)
    if (in_trust) found = 1
    print
    next
  }
  in_trust && !wrote && /^[[:space:]]*vb_hash[[:space:]]*=/ {
    print "vb_hash = \"" value "\""
    wrote = 1
    next
  }
  { print }
  END {
    if (!found) exit 3
    if (in_trust && !wrote) print "vb_hash = \"" value "\""
  }
' "$CFG" > "$TMP"; then
  printf 'boot_hash_no_trust_section\n' >&2
  exit 4
fi

owner=$(stat -c '%u:%g' "$CFG" 2>/dev/null)
mode=$(stat -c '%a' "$CFG" 2>/dev/null)
[ -n "$owner" ] || owner=1017:1017
[ -n "$mode" ] || mode=600
if ! chown "$owner" "$TMP" 2>/dev/null || ! chmod "$mode" "$TMP" 2>/dev/null; then
  printf 'boot_hash_write_failed\n' >&2
  exit 5
fi

if ! mv -f "$TMP" "$CFG"; then
  printf 'boot_hash_write_failed\n' >&2
  exit 5
fi
TMP=

reboot_required=false
if [ "$previous" = "random" ] && [ "$VALUE" = "auto" ]; then
  reboot_required=true
fi

mkdir -p "$STATE_DIR" 2>/dev/null
if ! : > "$MARKER"; then
  printf 'boot_hash_restart_failed\n' >&2
  exit 6
fi

printf '{"ok":true,"value":"%s","previous":"%s","reboot_required":%s}\n' \
  "$VALUE" "$previous" "$reboot_required"
exit 0
