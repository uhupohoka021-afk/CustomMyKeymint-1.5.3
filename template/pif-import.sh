#!/system/bin/sh
# Install a locally supplied PIF profile (generated from pif.prop/pif.json by
# the WebUI importer) and refresh Google Play services / Play Store.

TARGET=/data/misc/keystore/omk/data/pif_fingerprint.json
DIR=/data/misc/keystore/omk/data
MODDIR=${0%/*}
TMP=$DIR/.pif-import.$$.tmp
BACKUP=$DIR/.pif-import.$$.bak
HAD_TARGET=0

cleanup() {
  rm -f "$TMP" "$BACKUP" 2>/dev/null
}
trap cleanup EXIT

fail() {
  printf '%s\n' "$1" >&2
  exit "${2:-1}"
}

[ -n "$1" ] || fail "pif_import_empty_input" 2
command -v base64 >/dev/null 2>&1 || fail "pif_import_no_base64" 3
if [ ! -d "$DIR" ]; then
  mkdir -p "$DIR" 2>/dev/null || fail "pif_import_no_data_dir" 4
  chown 1017:1017 "$DIR" 2>/dev/null
  chmod 0770 "$DIR" 2>/dev/null
fi
[ -d "$DIR" ] || fail "pif_import_no_data_dir" 4

if [ -e "$TARGET" ]; then
  [ -L "$TARGET" ] && fail "pif_import_target_is_symlink" 5
  [ -f "$TARGET" ] || fail "pif_import_target_not_file" 5
  HAD_TARGET=1
fi

# Keep the existing SELinux label for the replacement file. The OMK daemon and
# the Zygisk PIF reader expect the keystore data label.
selinux_context() {
  ls -Z "$1" 2>/dev/null | head -n 1 | tr ' ' '\n' |
    grep 'u:object_r:' | head -n 1
}
selinux_dir_context() {
  ls -Zd "$1" 2>/dev/null | head -n 1 | tr ' ' '\n' |
    grep 'u:object_r:' | head -n 1
}
context=
if [ "$HAD_TARGET" = "1" ]; then
  context=$(selinux_context "$TARGET")
fi
if [ -z "$context" ]; then
  context=$(selinux_dir_context "$DIR")
fi

set_context() {
  [ -n "$context" ] && chcon "$context" "$1" 2>/dev/null || true
}

if printf '%s' "$1" | base64 -d >"$TMP" 2>/dev/null; then
  :
else
  fail "pif_import_bad_base64" 6
fi
size=$(wc -c <"$TMP" 2>/dev/null | tr -d ' ')
case "$size" in
  ''|*[!0-9]*) fail "pif_import_bad_size" 7 ;;
esac
if [ "$size" -le 0 ] || [ "$size" -gt 4096 ]; then
  fail "pif_import_bad_size" 7
fi

chown 1017:1017 "$TMP" 2>/dev/null
chmod 0600 "$TMP" 2>/dev/null
set_context "$TMP"

if [ "$HAD_TARGET" = "1" ]; then
  cp "$TARGET" "$BACKUP" 2>/dev/null || fail "pif_import_backup_failed" 8
  chown 1017:1017 "$BACKUP" 2>/dev/null
  chmod 0600 "$BACKUP" 2>/dev/null
  set_context "$BACKUP"
fi

mv "$TMP" "$TARGET" 2>/dev/null || fail "pif_import_write_failed" 9
sync

KEYMINT=
for candidate in /data/adb/omk/keymint "$MODDIR/libs/arm64-v8a/keymint" "$MODDIR/libs/x86_64/keymint"; do
  if [ -x "$candidate" ]; then
    KEYMINT="$candidate"
    break
  fi
done

if [ -n "$KEYMINT" ]; then
  if ! "$KEYMINT" --webui-get-pif-fingerprint-state >/dev/null 2>&1; then
    rm -f "$TARGET" 2>/dev/null
    if [ "$HAD_TARGET" = "1" ] && [ -f "$BACKUP" ]; then
      mv "$BACKUP" "$TARGET" 2>/dev/null
    fi
    fail "pif_import_validation_failed" 10
  fi
fi

rm -f "$BACKUP" 2>/dev/null

# The Zygisk payload reads the profile when a target process starts. Stop the
# same processes the OMK WebUI stops after a normal PIF apply.
for proc in /proc/[0-9]*; do
  [ -r "$proc/cmdline" ] || continue
  cmd=$(tr '\000' '\n' <"$proc/cmdline" 2>/dev/null | head -n 1)
  case "$cmd" in
    com.google.android.gms.unstable|com.google.android.gms.unstable:*|com.android.vending|com.android.vending:*)
      kill -9 "${proc#/proc/}" 2>/dev/null
      ;;
  esac
done

printf 'pif_import_ok\n'
