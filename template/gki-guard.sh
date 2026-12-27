#!/system/bin/sh
# GKI Exclusive Guard for CustomMyKeymint
#
# Provides 5 GKI-specific kernel-level features (via SUSFS when present, plus
# optional standalone GKI LKM loading):
#   1. /proc/cmdline Verified Boot spoofing (green / locked / vbmeta.digest)
#   2. Hide OMK injection memory maps (libomk_engineer.so / inject / zygisk)
#   3. Clean uname -r spoofing (strip -dirty / -ksu / -sukisu traces)
#   4. Kernel VFS path & mount hiding for OMK directories
#   5. GKI KMI environment detection & optional LKM (.ko) auto-loader
#
# Modes:
#   status               - print config + last detected GKI state
#   detect               - detect GKI KMI, SUSFS, KPM, cmdline/uname leaks
#   apply                - apply enabled GKI protections (called on boot or WebUI)
#   set-opt <key> <0|1>  - toggle feature (enabled|cmdline|maps|uname|paths|lkm)
#   set-uname <release>  - set custom uname release string (or "auto")

MODDIR=${0%/*}
STATE_DIR=/data/adb/omk
CONF="$STATE_DIR/gki-guard.conf"
STATE_FILE="$STATE_DIR/gki-guard.state"
INSTALL_ENV="$STATE_DIR/install-env.state"
LOG="$STATE_DIR/gki-guard.log"
OMK_CFG=/data/misc/keystore/omk/config.toml
MODE=${1:-detect}

mkdir -p "$STATE_DIR" 2>/dev/null
chmod 700 "$STATE_DIR" 2>/dev/null

log_msg() {
  printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)" "$1" >>"$LOG" 2>/dev/null
  _sz=$(wc -c <"$LOG" 2>/dev/null | tr -d ' ')
  case "$_sz" in
    ''|*[!0-9]*) return 0 ;;
  esac
  if [ "$_sz" -gt 65536 ]; then
    tail -n 200 "$LOG" >"$LOG.tmp" 2>/dev/null && mv -f "$LOG.tmp" "$LOG" 2>/dev/null
  fi
}

# Defaults: master switch OFF; only maps hiding enabled by default so we never
# clobber an existing susfs4ksu / ReSuSFS module's bootconfig/paths/uname setup.
opt_profile=""
opt_enabled=0
opt_cmdline=0
opt_maps=1
opt_uname=0
opt_paths=0
opt_lkm=0
opt_uname_val="auto"

load_conf() {
  [ -f "$CONF" ] || return 0
  while IFS='=' read -r k v; do
    v=$(printf '%s' "$v" | tr -d '\r')
    case "$k" in
      profile) [ -n "$v" ] && opt_profile="$v" ;;
      enabled) [ "$v" = "1" ] && opt_enabled=1 || opt_enabled=0 ;;
      cmdline) [ "$v" = "1" ] && opt_cmdline=1 || opt_cmdline=0 ;;
      maps) [ "$v" = "1" ] && opt_maps=1 || opt_maps=0 ;;
      uname) [ "$v" = "1" ] && opt_uname=1 || opt_uname=0 ;;
      paths) [ "$v" = "1" ] && opt_paths=1 || opt_paths=0 ;;
      lkm) [ "$v" = "1" ] && opt_lkm=1 || opt_lkm=0 ;;
      uname_val) [ -n "$v" ] && opt_uname_val="$v" ;;
    esac
  done <"$CONF"
}

save_conf() {
  {
    [ -n "$opt_profile" ] && printf 'profile=%s\n' "$opt_profile"
    printf 'enabled=%s\n' "$opt_enabled"
    printf 'cmdline=%s\n' "$opt_cmdline"
    printf 'maps=%s\n' "$opt_maps"
    printf 'uname=%s\n' "$opt_uname"
    printf 'paths=%s\n' "$opt_paths"
    printf 'lkm=%s\n' "$opt_lkm"
    printf 'uname_val=%s\n' "$opt_uname_val"
  } >"$CONF" 2>/dev/null
  chmod 600 "$CONF" 2>/dev/null
}

load_conf

is_lkm_runtime() {
  if [ -f /sys/module/kernelsu/initstate ] \
    || [ -f /sys/module/ksu_lkm/initstate ] \
    || [ -f /sys/module/sukisu/initstate ] \
    || [ -f /sys/module/bakasu/initstate ] \
    || ([ -r /proc/modules ] && awk '$1 == "kernelsu" || $1 == "ksu_lkm" || $1 == "sukisu" || $1 == "bakasu" { f=1 } END { exit !f }' /proc/modules 2>/dev/null); then
    return 0
  fi
  if [ -r "$INSTALL_ENV" ]; then
    _ip=$(sed -n 's/^kernel_profile=//p' "$INSTALL_ENV" 2>/dev/null | head -n 1 | tr -d '\r')
    [ "$_ip" = "lkm" ] && return 0
  fi
  [ "$opt_profile" = "lkm" ] && return 0
  return 1
}

is_gki_allowed() {
  if is_lkm_runtime; then
    return 1
  fi
  _rel=$(uname -r 2>/dev/null)
  _majmin=$(printf '%s' "$_rel" | sed -n 's/^\([0-9][0-9]*\.[0-9][0-9]*\).*/\1/p')
  _andr=$(printf '%s' "$_rel" | sed -n 's/.*-\(android[0-9][0-9]*\)-.*/\1/p')
  [ -n "$_andr" ] || _andr=$(printf '%s' "$_rel" | sed -n 's/.*-\(android[0-9][0-9]*\)$/\1/p')
  [ -n "$_majmin" ] && [ -n "$_andr" ]
}

if [ "$MODE" = "set-opt" ]; then
  key="$2"
  val="$3"
  case "$val" in 0|1) ;; *) printf 'invalid value\n' >&2; exit 2 ;; esac
  # Hard block: LKM / non-GKI devices cannot enable GKI-only features.
  if [ "$val" = "1" ]; then
    case "$key" in
      cmdline|maps|uname|paths)
        if ! is_gki_allowed; then
          printf 'GKI-only feature blocked in LKM/non-GKI mode\n' >&2
          exit 3
        fi
        ;;
    esac
  fi
  case "$key" in
    enabled) opt_enabled="$val" ;;
    cmdline) opt_cmdline="$val" ;;
    maps) opt_maps="$val" ;;
    uname) opt_uname="$val" ;;
    paths) opt_paths="$val" ;;
    lkm) opt_lkm="$val" ;;
    *) printf 'invalid key\n' >&2; exit 2 ;;
  esac
  save_conf
  printf '%s=%s\n' "$key" "$val"
  exit 0
fi

if [ "$MODE" = "set-uname" ]; then
  val=$(printf '%s' "$2" | tr -d '\r\n')
  [ -n "$val" ] || val="auto"
  opt_uname_val="$val"
  save_conf
  printf 'uname_val=%s\n' "$opt_uname_val"
  exit 0
fi

parse_susfs_ver() {
  printf '%s\n' "$1" | awk '
    {
      gsub(/\r/, "")
      low = tolower($0)
      if (low ~ /not[[:space:]]+supported|unsupported|error|fail|invalid|denied|usage|unrecognized|unknown|mismatch|missing|no such|cannot|can'\''t|warning|ksud|^\[-\]/) next
      if (match($0, /[vV][0-9]+\.[0-9]+(\.[0-9]+)?([._+-][0-9A-Za-z._+-]+)?/)) {
        v = substr($0, RSTART, RLENGTH)
        sub(/^V/, "v", v)
        print v
        exit
      }
      if (match($0, /(^|[^0-9.])([0-9]+\.[0-9]+(\.[0-9]+)?([._+-][0-9A-Za-z._+-]+)?)($|[^0-9A-Za-z._+-])/)) {
        seg = substr($0, RSTART, RLENGTH)
        if (match(seg, /[0-9]+\.[0-9]+(\.[0-9]+)?([._+-][0-9A-Za-z._+-]+)?/)) {
          print "v" substr(seg, RSTART, RLENGTH)
          exit
        }
      }
    }
  ' 2>/dev/null
}

read_kernel_config() {
  [ -r /proc/config.gz ] || return 1
  if command -v zcat >/dev/null 2>&1; then
    zcat /proc/config.gz 2>/dev/null
    return $?
  elif command -v gzip >/dev/null 2>&1; then
    gzip -dc /proc/config.gz 2>/dev/null
    return $?
  elif command -v toybox >/dev/null 2>&1; then
    toybox zcat /proc/config.gz 2>/dev/null
    return $?
  fi
  for _bb in /data/adb/ksu/bin/busybox /data/adb/ap/bin/busybox /data/adb/magisk/busybox; do
    if [ -x "$_bb" ]; then
      "$_bb" zcat /proc/config.gz 2>/dev/null
      return $?
    fi
  done
  return 1
}

read_dmesg() {
  if command -v dmesg >/dev/null 2>&1; then
    dmesg 2>/dev/null
    return $?
  elif [ -x /system/bin/dmesg ]; then
    /system/bin/dmesg 2>/dev/null
    return $?
  elif command -v toybox >/dev/null 2>&1; then
    toybox dmesg 2>/dev/null
    return $?
  fi
  for _bb in /data/adb/ksu/bin/busybox /data/adb/ap/bin/busybox /data/adb/magisk/busybox; do
    if [ -x "$_bb" ]; then
      "$_bb" dmesg 2>/dev/null
      return $?
    fi
  done
  return 1
}

probe_susfs_cli() {
  _bin="$1"
  [ -f "$_bin" ] && [ -x "$_bin" ] || return 1
  _raw=$("$_bin" show version 2>/dev/null | head -n 3)
  _ver=$(parse_susfs_ver "$_raw")
  if [ -n "$_ver" ]; then
    printf '%s' "$_ver"
    return 0
  fi
  _feat=$("$_bin" show enabled_features 2>/dev/null)
  case "$_feat" in
    *CONFIG_KSU_SUSFS*|*CONFIG_SUSFS*)
      printf 'available'
      return 0
      ;;
  esac
  return 1
}

list_susfs_candidates() {
  for _p in \
    /data/adb/ksu/bin/ksu_susfs \
    /data/adb/ksu/ksu_susfs \
    /data/adb/susfs4ksu/ksu_susfs \
    /data/adb/susfs4ksu/bin/ksu_susfs \
    /data/adb/ReSuSFS/ksu_susfs \
    /data/adb/ReSuSFS/bin/ksu_susfs \
    /data/adb/susfs/ksu_susfs \
    /data/adb/susfs/bin/ksu_susfs \
    /data/adb/ap/bin/ksu_susfs \
    /data/adb/magisk/ksu_susfs \
    /system/bin/ksu_susfs \
    /system/xbin/ksu_susfs \
    /vendor/bin/ksu_susfs \
    /debug_ramdisk/ksu_susfs; do
    [ -f "$_p" ] && [ -x "$_p" ] && printf '%s\n' "$_p"
  done

  _arch_tags=""
  case "$(uname -m 2>/dev/null)" in
    aarch64|arm64*) _arch_tags="arm64 aarch64" ;;
    x86_64|amd64)   _arch_tags="x86_64 amd64" ;;
  esac

  for _d in /data/adb/modules/susfs4ksu /data/adb/modules/*; do
    [ -d "$_d" ] || continue
    [ -e "$_d/disable" ] && continue
    [ -e "$_d/remove" ] && continue
    for _sub in ksu_susfs bin/ksu_susfs system/bin/ksu_susfs tools/ksu_susfs; do
      [ -f "$_d/$_sub" ] && [ -x "$_d/$_sub" ] && printf '%s\n' "$_d/$_sub"
    done
    for _a in $_arch_tags; do
      for _sub in "ksu_susfs_$_a" "bin/ksu_susfs_$_a" "tools/ksu_susfs_$_a"; do
        [ -f "$_d/$_sub" ] && [ -x "$_d/$_sub" ] && printf '%s\n' "$_d/$_sub"
      done
    done
  done

  for _d in /data/adb/*; do
    [ -d "$_d" ] || continue
    case "$_d" in
      /data/adb/modules|/data/adb/modules_update|/data/adb/omk) continue ;;
    esac
    for _sub in ksu_susfs bin/ksu_susfs; do
      [ -f "$_d/$_sub" ] && [ -x "$_d/$_sub" ] && printf '%s\n' "$_d/$_sub"
    done
  done

  _cmd=$(command -v ksu_susfs 2>/dev/null)
  [ -n "$_cmd" ] && [ -f "$_cmd" ] && [ -x "$_cmd" ] && printf '%s\n' "$_cmd"
  return 0
}

probe_susfs_dmesg() {
  read_dmesg | awk '
    {
      gsub(/\r/, "")
      low = tolower($0)
      if (low ~ /avc:|audit/) next
      if (low ~ /susfs is initialized|\[susfs_init\]/) {
        hit = 1
        line = $0
        if (tolower(line) ~ /version[[:space:]]*:/) {
          sub(/^.*[vV][eE][rR][sS][iI][oO][nN][[:space:]]*:[[:space:]]*/, "", line)
          if (match(line, /[vV]?[0-9]+\.[0-9]+(\.[0-9]+)?([._+-][0-9A-Za-z._+-]+)?/)) {
            v = substr(line, RSTART, RLENGTH)
            if (v !~ /^[vV]/) v = "v" v
            sub(/^V/, "v", v)
            ver = v
            exit
          }
        }
      } else if ($0 ~ /susfs:\[[0-9]+\]\[[0-9]+\]\[/ || $0 ~ /(^|\])[[:space:]]*susfs:[[:space:]]*(susfs_|CMD_SUSFS_|auto_|add_|set_|enable_|hide_|spoof_|try_umount)/) {
        hit = 1
      }
    }
    END {
      if (ver != "") print "ver:" ver
      else if (hit) print "hit"
    }
  ' 2>/dev/null
}

list_ksud_candidates() {
  for _k in /data/adb/ksud /data/adb/ksu/bin/ksud /system/bin/ksud; do
    [ -f "$_k" ] && [ -x "$_k" ] && printf '%s\n' "$_k"
  done
  _cmd=$(command -v ksud 2>/dev/null)
  [ -n "$_cmd" ] && [ -f "$_cmd" ] && [ -x "$_cmd" ] && printf '%s\n' "$_cmd"
  # FinaSU / SukiSU / BakaSU Manager APK native lib fallback.
  for _k in /data/app/*/*/lib/arm64/libksud.so /data/app/*/lib/arm64/libksud.so; do
    [ -f "$_k" ] && [ -x "$_k" ] || continue
    case "$_k" in
      *kernelsu*|*finasu*|*FinaSU*|*folksu*|*sukisu*|*SukiSU*|*bakasu*|*BakaSU*) printf '%s\n' "$_k" ;;
    esac
  done
}

# Probe SukiSU built-in `ksud susfs` control plane (returns "<impl>|<ver>|<can_direct>").
probe_sukisu_ksud() {
  _kbin="$1"
  [ -f "$_kbin" ] && [ -x "$_kbin" ] || return 1
  _kst=$("$_kbin" susfs status 2>/dev/null | head -n 1 | tr -d '\r\n ')
  case "$_kst" in
    true|TRUE) ;;
    *) return 1 ;;
  esac
  _raw_ver=$("$_kbin" susfs version 2>/dev/null | head -n 3)
  _kver=$(parse_susfs_ver "$_raw_ver")
  [ -n "$_kver" ] || _kver="builtin"
  _impl=$("$_kbin" susfs implementation 2>/dev/null | head -n 1 | tr -d '\r\n ')
  case "$_impl" in
    builtin|lkm|unsupported|unknown) ;;
    *) _impl="builtin" ;;
  esac
  _can_direct=0
  if "$_kbin" susfs --help 2>/dev/null | grep -q 'add-sus-map'; then
    _can_direct=1
  elif "$_kbin" susfs add-sus-map --help >/dev/null 2>&1; then
    _can_direct=1
  fi
  printf '%s|%s|%s\n' "$_impl" "$_kver" "$_can_direct"
  return 0
}

# Probe BakaSU built-in `ksud susfs` control plane (returns "<variant>|<ver>|<can_direct>").
probe_bakasu_ksud() {
  _kbin="$1"
  [ -f "$_kbin" ] && [ -x "$_kbin" ] || return 1
  _raw_ver=$("$_kbin" susfs show version 2>/dev/null | head -n 3)
  _kver=$(parse_susfs_ver "$_raw_ver")
  if [ -z "$_kver" ]; then
    _feat=$("$_kbin" susfs show enabled_features 2>/dev/null)
    case "$_feat" in
      *CONFIG_KSU_SUSFS*|*CONFIG_SUSFS*) _kver="builtin" ;;
      *) return 1 ;;
    esac
  fi
  _var=$("$_kbin" susfs show variant 2>/dev/null | head -n 1 | tr -d '\r\n ')
  [ -n "$_var" ] || _var="GKI"
  _can_direct=0
  if "$_kbin" susfs --help 2>/dev/null | grep -q 'add_sus_map'; then
    _can_direct=1
  elif "$_kbin" susfs add_sus_map --help >/dev/null 2>&1; then
    _can_direct=1
  fi
  printf '%s|%s|%s\n' "$_var" "$_kver" "$_can_direct"
  return 0
}

detect_ksud_meta() {
  ksud_flavor=""
  has_kpm=0
  [ -x /data/adb/apd ] && has_kpm=1
  _mcands=$(list_ksud_candidates)
  _mseen="
"
  _noglob=0
  case $- in *f*) _noglob=1 ;; esac
  set -f
  _old_ifs="$IFS"
  IFS='
'
  for _mk in $_mcands; do
    IFS="$_old_ifs"
    [ -n "$_mk" ] || continue
    case "$_mseen" in
      *"
$_mk
"*) continue ;;
    esac
    _mseen="${_mseen}${_mk}
"
    _kpm_out=$("$_mk" kpm num 2>/dev/null | head -n 1 | tr -d '\r\n ')
    if [ $? -eq 0 ]; then
      case "$_kpm_out" in
        ''|*[!0-9]*) ;;
        *)
          has_kpm=1
          ksud_flavor="sukisu"
          ;;
      esac
    fi
    if [ -z "$ksud_flavor" ]; then
      _kst=$("$_mk" susfs status 2>/dev/null | head -n 1 | tr -d '\r\n ')
      case "$_kst" in
        true|TRUE|false|FALSE)
          ksud_flavor="sukisu"
          ;;
        *)
          _shelp=$("$_mk" susfs --help 2>/dev/null)
          case "$_shelp" in
            *add_sus_map*slot_info*|*slot_info*add_sus_map*|*add_sus_map*set_priority_uid_filter*)
              ksud_flavor="bakasu"
              ;;
            *)
              _khelp=$("$_mk" --help 2>/dev/null)
              case "$_khelp" in
                *kpm*susfs*|*susfs*kpm*) ksud_flavor="sukisu" ;;
                *anykernel3*susfs*|*susfs*anykernel3*) ksud_flavor="bakasu" ;;
              esac
              ;;
          esac
          ;;
      esac
    fi
    [ "$has_kpm" = "1" ] && [ -n "$ksud_flavor" ] && break
  done
  IFS="$_old_ifs"
  [ "$_noglob" = "0" ] && set +f
}

# Probe FinaSU built-in `ksud susfs status` JSON control plane.
# Prints: "<ownership>|<ver>" (ownership: builtin|external|switching) and returns 0 when compatible.
probe_finasu_ksud() {
  _kbin="$1"
  [ -f "$_kbin" ] && [ -x "$_kbin" ] || return 1
  _kjson=$("$_kbin" susfs status 2>/dev/null | tr '\r\n' '  ')
  [ -n "$_kjson" ] || return 1
  printf '%s' "$_kjson" | grep -Eq '"detection"[[:space:]]*:[[:space:]]*\{[^}]*"status"[[:space:]]*:[[:space:]]*"compatible"' || return 1
  _raw_ver=$(printf '%s' "$_kjson" | sed -n 's/.*"detection"[[:space:]]*:[[:space:]]*{[^}]*"version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)
  _kver=$(parse_susfs_ver "$_raw_ver")
  [ -n "$_kver" ] || _kver="builtin"
  _own="builtin"
  if printf '%s' "$_kjson" | grep -Eq '"ownership"[[:space:]]*:[[:space:]]*\{[^}]*"mode"[[:space:]]*:[[:space:]]*"external"'; then
    _own="external"
  elif printf '%s' "$_kjson" | grep -Eq '"ownership"[[:space:]]*:[[:space:]]*\{[^}]*"pending"[[:space:]]*:[[:space:]]*\{'; then
    _own="switching"
  fi
  printf '%s|%s\n' "$_own" "$_kver"
  return 0
}

detect_susfs() {
  susfs_bin=""
  susfs_bin_stale=""
  susfs_ksud=""
  susfs_ksud_type=""
  susfs_finasu_own=""
  susfs_sukisu_impl=""
  susfs_kernel=0
  susfs_ver=""
  susfs_source="none"

  # 1. Search and handshake with ksu_susfs CLI binaries across standard/module paths.
  _cands=$(list_susfs_candidates)
  _seen="
"
  _noglob=0
  case $- in *f*) _noglob=1 ;; esac
  set -f
  _old_ifs="$IFS"
  IFS='
'
  for _cand in $_cands; do
    IFS="$_old_ifs"
    [ -n "$_cand" ] || continue
    case "$_seen" in
      *"
$_cand
"*) continue ;;
    esac
    _seen="${_seen}${_cand}
"
    _cli_ver=$(probe_susfs_cli "$_cand")
    if [ $? -eq 0 ]; then
      susfs_bin="$_cand"
      susfs_kernel=1
      susfs_ver="$_cli_ver"
      susfs_source="cli"
      break
    else
      [ -z "$susfs_bin_stale" ] && susfs_bin_stale="$_cand"
    fi
  done
  IFS="$_old_ifs"
  [ "$_noglob" = "0" ] && set +f

  # 2. Check FinaSU / KSU fork built-in `ksud susfs` control plane (no external SUSFS module required).
  if [ -z "$susfs_bin" ] || [ -z "$susfs_ver" ] || [ "$susfs_ver" = "available" ]; then
    _kcands=$(list_ksud_candidates)
    _kseen="
"
    _noglob=0
    case $- in *f*) _noglob=1 ;; esac
    set -f
    _old_ifs="$IFS"
    IFS='
'
    for _ksud in $_kcands; do
      IFS="$_old_ifs"
      [ -n "$_ksud" ] || continue
      case "$_kseen" in
        *"
$_ksud
"*) continue ;;
      esac
      _kseen="${_kseen}${_ksud}
"
      _fp=$(probe_finasu_ksud "$_ksud")
      if [ $? -eq 0 ] && [ -n "$_fp" ]; then
        _fown=""
        _fver=""
        IFS='|' read -r _fown _fver <<EOF
$_fp
EOF
        IFS="$_old_ifs"
        susfs_kernel=1
        susfs_finasu_own="$_fown"
        if [ -z "$susfs_ver" ] || [ "$susfs_ver" = "available" ] || [ "$susfs_ver" = "builtin" ]; then
          susfs_ver="$_fver"
        fi
        if [ "$_fown" = "builtin" ]; then
          susfs_ksud="$_ksud"
          susfs_ksud_type="finasu"
          [ "$susfs_source" = "none" ] && susfs_source="finasu-ksud"
        else
          [ "$susfs_source" = "none" ] && susfs_source="finasu-ksud($_fown)"
        fi
        break
      fi
      _sp=$(probe_sukisu_ksud "$_ksud")
      if [ $? -eq 0 ] && [ -n "$_sp" ]; then
        _simpl=""
        _sver=""
        _sdir=""
        IFS='|' read -r _simpl _sver _sdir <<EOF
$_sp
EOF
        IFS="$_old_ifs"
        susfs_kernel=1
        susfs_sukisu_impl="$_simpl"
        if [ -z "$susfs_ver" ] || [ "$susfs_ver" = "available" ] || [ "$susfs_ver" = "builtin" ]; then
          susfs_ver="$_sver"
        fi
        if [ "$_sdir" = "1" ]; then
          susfs_ksud="$_ksud"
          susfs_ksud_type="sukisu"
          [ "$susfs_source" = "none" ] && susfs_source="sukisu-ksud"
        else
          [ "$susfs_source" = "none" ] && susfs_source="sukisu-ksud(ro)"
        fi
        break
      fi
      _bp=$(probe_bakasu_ksud "$_ksud")
      if [ $? -eq 0 ] && [ -n "$_bp" ]; then
        _bvar=""
        _bver=""
        _bdir=""
        IFS='|' read -r _bvar _bver _bdir <<EOF
$_bp
EOF
        IFS="$_old_ifs"
        susfs_kernel=1
        if [ -z "$susfs_ver" ] || [ "$susfs_ver" = "available" ] || [ "$susfs_ver" = "builtin" ]; then
          susfs_ver="$_bver"
        fi
        if [ "$_bdir" = "1" ]; then
          susfs_ksud="$_ksud"
          susfs_ksud_type="bakasu"
          [ "$susfs_source" = "none" ] && susfs_source="bakasu-ksud"
        else
          [ "$susfs_source" = "none" ] && susfs_source="bakasu-ksud(ro)"
        fi
        break
      fi
      _kout=$("$_ksud" susfs version 2>/dev/null | head -n 3)
      _krc=$?
      _kver=""
      [ "$_krc" -eq 0 ] && _kver=$(parse_susfs_ver "$_kout")
      if [ -n "$_kver" ]; then
        susfs_kernel=1
        susfs_ver="$_kver"
        [ "$susfs_source" = "none" ] && susfs_source="ksud"
        break
      fi
    done
    IFS="$_old_ifs"
    [ "$_noglob" = "0" ] && set +f
  fi

  # 3. Check running kernel config (/proc/config.gz) for built-in CONFIG_KSU_SUSFS=y.
  if [ "$susfs_kernel" = "0" ]; then
    if read_kernel_config | awk '$0 == "CONFIG_KSU_SUSFS=y" || $0 == "CONFIG_SUSFS=y" { f=1; exit } END { exit !f }' 2>/dev/null; then
      susfs_kernel=1
      susfs_source="config.gz"
    fi
  fi

  # 4. Check kernel dmesg for susfs_init (detects built-in SUSFS and extracts version).
  if [ "$susfs_kernel" = "0" ] || [ -z "$susfs_ver" ] || [ "$susfs_ver" = "available" ]; then
    _dm=$(probe_susfs_dmesg)
    case "$_dm" in
      ver:*)
        _dm_ver=${_dm#ver:}
        susfs_kernel=1
        if [ -z "$susfs_ver" ] || [ "$susfs_ver" = "available" ] || [ "$susfs_ver" = "builtin" ]; then
          susfs_ver="$_dm_ver"
        fi
        if [ "$susfs_source" = "none" ]; then
          susfs_source="dmesg"
        elif [ "$susfs_source" = "config.gz" ]; then
          susfs_source="config.gz+dmesg"
        fi
        ;;
      hit)
        susfs_kernel=1
        [ "$susfs_source" = "none" ] && susfs_source="dmesg"
        ;;
    esac
  fi

  # 5. Fallback: check /proc/kallsyms for built-in SUSFS symbols (when unhidden).
  if [ "$susfs_kernel" = "0" ] && [ -r /proc/kallsyms ]; then
    if awk '$3 == "susfs_init" || $3 == "susfs_show_version" || $3 == "susfs_add_sus_path" || $3 == "susfs_add_sus_map" || $3 == "susfs_set_uname" || $3 == "susfs_set_cmdline_or_bootconfig" || $3 == "susfs_is_current_ksu_domain" { f=1; exit } END { exit !f }' /proc/kallsyms 2>/dev/null; then
      susfs_kernel=1
      susfs_source="kallsyms"
    fi
  fi

  if [ "$susfs_kernel" = "1" ] && [ -z "$susfs_ver" ]; then
    susfs_ver="builtin"
  fi
}

parse_kmi() {
  # e.g. "6.1.75-android14-11-g123456-ab12345" -> "android14-6.1"
  _rel="$1"
  _majmin=$(printf '%s' "$_rel" | sed -n 's/^\([0-9][0-9]*\.[0-9][0-9]*\).*/\1/p')
  _andr=$(printf '%s' "$_rel" | sed -n 's/.*-\(android[0-9][0-9]*\)-.*/\1/p')
  [ -n "$_andr" ] || _andr=$(printf '%s' "$_rel" | sed -n 's/.*-\(android[0-9][0-9]*\)$/\1/p')
  if [ -n "$_majmin" ] && [ -n "$_andr" ]; then
    printf '%s-%s' "$_andr" "$_majmin"
  fi
}

read_ko_vermagic() {
  [ -r "$1" ] || return 0
  LC_ALL=C tr '\0' '\n' <"$1" 2>/dev/null \
    | LC_ALL=C tr -cd '\040-\176\n' \
    | sed -n 's/^vermagic=//p' \
    | head -n 1
}

clean_uname_release() {
  # Strip -dirty / -ksu / -sukisu(-ultra|-nova) / -bakasu / -kernelsu / -susfs tags using POSIX BRE (toybox-safe).
  printf '%s' "$1" | sed \
    -e 's/-[dD][iI][rR][tT][yY]//g' \
    -e 's/-[kK][sS][uU][^-]*//g' \
    -e 's/-[sS][uU][kK][iI][sS][uU]-[uU][lL][tT][rR][aA]//g' \
    -e 's/-[sS][uU][kK][iI][sS][uU]-[nN][oO][vV][aA]//g' \
    -e 's/-[sS][uU][kK][iI][sS][uU][^-]*//g' \
    -e 's/-[bB][aA][kK][aA][sS][uU][^-]*//g' \
    -e 's/-[kK][eE][rR][nN][eE][lL][sS][uU][^-]*//g' \
    -e 's/-[sS][uU][sS][fF][sS][^-]*//g'
}

read_vb_hash() {
  [ -r "$OMK_CFG" ] || return 0
  awk '
    /^[[:space:]]*\[/ { in_trust = ($0 ~ /^[[:space:]]*\[[[:space:]]*trust[[:space:]]*\]/) }
    in_trust && /^[[:space:]]*vb_hash[[:space:]]*=/ {
      line = $0
      sub(/^[^=]*=[[:space:]]*/, "", line)
      sub(/[[:space:]]*#.*$/, "", line)
      gsub(/^"|"$/, "", line)
      gsub(/[[:space:]]/, "", line)
      if (length(line) == 64 && line ~ /^[0-9a-fA-F]+$/) { print tolower(line); exit }
    }
  ' "$OMK_CFG" 2>/dev/null
}

sanitize_bootconfig() {
  _vbh="$1"
  awk -v vbh="$_vbh" '
    /^[[:space:]]*androidboot\.verifiedbootstate[[:space:]]*=/ { print "androidboot.verifiedbootstate = \"green\""; next }
    /^[[:space:]]*androidboot\.vbmeta\.device_state[[:space:]]*=/ { print "androidboot.vbmeta.device_state = \"locked\""; next }
    /^[[:space:]]*androidboot\.flash\.locked[[:space:]]*=/ { print "androidboot.flash.locked = \"1\""; next }
    /^[[:space:]]*androidboot\.veritymode[[:space:]]*=/ { print "androidboot.veritymode = \"enforcing\""; next }
    /^[[:space:]]*androidboot\.warranty_bit[[:space:]]*=/ { print "androidboot.warranty_bit = \"0\""; next }
    vbh != "" && /^[[:space:]]*androidboot\.vbmeta\.digest[[:space:]]*=/ { print "androidboot.vbmeta.digest = \"" vbh "\""; next }
    { print }
  ' /proc/bootconfig 2>/dev/null
}

sanitize_cmdline() {
  _raw="$1"
  _vbh="$2"
  printf '%s\n' "$_raw" | awk -v vbh="$_vbh" '
    {
      n = split($0, a, /[[:space:]]+/)
      out = ""
      for (i = 1; i <= n; i++) {
        tok = a[i]
        if (tok == "") continue
        if (tok ~ /^androidboot\.verifiedbootstate=/) tok = "androidboot.verifiedbootstate=green"
        else if (tok ~ /^androidboot\.vbmeta\.device_state=/) tok = "androidboot.vbmeta.device_state=locked"
        else if (tok ~ /^androidboot\.flash\.locked=/) tok = "androidboot.flash.locked=1"
        else if (tok ~ /^androidboot\.veritymode=/) tok = "androidboot.veritymode=enforcing"
        else if (tok ~ /^androidboot\.warranty_bit=/) tok = "androidboot.warranty_bit=0"
        else if (vbh != "" && tok ~ /^androidboot\.vbmeta\.digest=/) tok = "androidboot.vbmeta.digest=" vbh
        out = (out == "" ? tok : out " " tok)
      }
      print out
    }
  '
}

detect_env() {
  uname_r=$(uname -r 2>/dev/null)
  uname_v=$(uname -v 2>/dev/null)
  kmi=$(parse_kmi "$uname_r")
  is_gki=0
  [ -n "$kmi" ] && is_gki=1

  detect_ksud_meta
  detect_susfs

  root_impl="unknown"
  root_mode="unknown"
  if [ -d /data/adb/ksu ] || [ -x /data/adb/ksud ]; then
    root_impl="KernelSU"
    _env_impl=""
    [ -r "$INSTALL_ENV" ] && _env_impl=$(sed -n 's/^root_impl=//p' "$INSTALL_ENV" 2>/dev/null | head -n 1 | tr -d '\r')
    if [ "$_env_impl" = "SukiSU" ] || [ "$ksud_flavor" = "sukisu" ] || [ "$susfs_ksud_type" = "sukisu" ]; then
      root_impl="SukiSU"
    elif [ "$_env_impl" = "BakaSU" ] || [ "$ksud_flavor" = "bakasu" ] || [ "$susfs_ksud_type" = "bakasu" ]; then
      root_impl="BakaSU"
    fi
    if [ -f /sys/module/kernelsu/initstate ] \
      || [ -f /sys/module/ksu_lkm/initstate ] \
      || [ -f /sys/module/sukisu/initstate ] \
      || [ -f /sys/module/bakasu/initstate ] \
      || ([ -r /proc/modules ] && awk '$1 == "kernelsu" || $1 == "ksu_lkm" || $1 == "sukisu" || $1 == "bakasu" { f=1 } END { exit !f }' /proc/modules 2>/dev/null); then
      root_mode="LKM"
    elif [ "$is_gki" = "1" ]; then
      root_mode="GKI"
    else
      root_mode="Non-GKI"
    fi
  elif [ -d /data/adb/ap ] || [ -x /data/adb/apd ]; then
    root_impl="APatch"
    root_mode=$([ "$is_gki" = "1" ] && printf 'GKI' || printf 'Non-GKI')
  elif [ -d /data/adb/magisk ] || command -v magisk >/dev/null 2>&1; then
    root_impl="Magisk"
    root_mode=$([ "$is_gki" = "1" ] && printf 'GKI' || printf 'Non-GKI')
  fi

  cmdline_leak="unknown"
  _boot_params=""
  if [ -r /proc/cmdline ]; then
    cmdline_leak="clean"
    _boot_params=$(cat /proc/cmdline 2>/dev/null)
  fi
  if [ -r /proc/bootconfig ]; then
    cmdline_leak="clean"
    _boot_params="${_boot_params}
$(cat /proc/bootconfig 2>/dev/null)"
  fi
  if [ -n "$_boot_params" ]; then
    case "$_boot_params" in
      *verifiedbootstate=orange*|*verifiedbootstate=yellow*|*device_state=unlocked*|*flash.locked=0*|\
      *verifiedbootstate\ =\ \"orange\"*|*verifiedbootstate\ =\ \"yellow\"*|*device_state\ =\ \"unlocked\"*|*flash.locked\ =\ \"0\"*)
        cmdline_leak="leaked"
        ;;
    esac
  fi

  uname_leak="clean"
  case "$uname_r" in
    *-dirty*|*-ksu*|*-KSU*|*-sukisu*|*-SukiSU*|*-bakasu*|*-BakaSU*|*-kernelsu*|*-susfs*)
      uname_leak="leaked"
      ;;
  esac

  lkm_file=""
  if [ -n "$kmi" ] && [ -f "$MODDIR/lkm/$kmi/omk_gki_hide.ko" ]; then
    lkm_file="$MODDIR/lkm/$kmi/omk_gki_hide.ko"
  elif [ -f "$MODDIR/lkm/omk_gki_hide.ko" ]; then
    lkm_file="$MODDIR/lkm/omk_gki_hide.ko"
  elif [ -f "$STATE_DIR/omk_gki_hide.ko" ]; then
    lkm_file="$STATE_DIR/omk_gki_hide.ko"
  fi

  lkm_vermagic=""
  lkm_ver_token=""
  lkm_kmi=""
  lkm_match="none"
  if [ -n "$lkm_file" ]; then
    lkm_vermagic=$(read_ko_vermagic "$lkm_file")
    lkm_ver_token=$(printf '%s' "$lkm_vermagic" | awk '{print $1}')
    lkm_kmi=$(parse_kmi "$lkm_ver_token")
    if [ -n "$kmi" ] && [ -n "$lkm_kmi" ]; then
      if [ "$kmi" = "$lkm_kmi" ]; then
        lkm_match="matched"
      else
        lkm_match="mismatch"
      fi
    elif [ -n "$lkm_ver_token" ] && [ "$lkm_ver_token" = "$uname_r" ]; then
      lkm_match="matched"
    else
      lkm_match="unverified"
    fi
  fi

  lkm_loaded=0
  if [ -r /proc/modules ] && awk '$1 == "omk_gki_hide" { f=1 } END { exit !f }' /proc/modules 2>/dev/null; then
    lkm_loaded=1
  fi

  if [ "$root_impl" = "KernelSU" ] || [ "$root_impl" = "SukiSU" ] || [ "$root_impl" = "BakaSU" ] || [ "$root_impl" = "unknown" ]; then
    if is_lkm_runtime; then
      root_mode="LKM"
    fi
  fi

  if [ "$root_mode" = "LKM" ]; then
    kernel_profile="lkm"
    gki_allowed=0
  elif [ "$is_gki" = "1" ]; then
    kernel_profile="gki"
    gki_allowed=1
  else
    kernel_profile="non_gki"
    gki_allowed=0
  fi

  _has_susfs_kernel=0
  [ "$gki_allowed" = "1" ] && [ "$susfs_kernel" = "1" ] && _has_susfs_kernel=1
  _has_susfs_cli=0
  [ "$_has_susfs_kernel" = "1" ] && { [ -n "$susfs_bin" ] || [ -n "$susfs_ksud" ]; } && _has_susfs_cli=1
  _has_lkm=0
  [ -n "$lkm_file" ] && [ "$lkm_match" != "mismatch" ] && _has_lkm=1

  if [ "$gki_allowed" = "0" ]; then
    if [ "$_has_lkm" = "1" ]; then
      driver_mode="lkm_only"
    elif [ "$kernel_profile" = "lkm" ]; then
      driver_mode="lkm_userspace"
    else
      driver_mode="userspace_only"
    fi
  elif [ "$_has_susfs_cli" = "1" ] && [ "$_has_lkm" = "1" ]; then
    driver_mode="dual_gki_lkm"
  elif [ "$_has_susfs_cli" = "1" ]; then
    driver_mode="gki_susfs"
  elif [ "$_has_susfs_kernel" = "1" ] && [ "$_has_lkm" = "1" ]; then
    driver_mode="gki_susfs_builtin_lkm"
  elif [ "$_has_susfs_kernel" = "1" ]; then
    driver_mode="gki_susfs_builtin"
  elif [ "$_has_lkm" = "1" ]; then
    driver_mode="lkm_only"
  else
    driver_mode="gki_userspace"
  fi
}

write_state() {
  {
    printf 'last_run=%s\n' "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)"
    printf 'is_gki=%s\n' "$is_gki"
    printf 'kernel_profile=%s\n' "$kernel_profile"
    printf 'gki_allowed=%s\n' "$gki_allowed"
    printf 'kmi=%s\n' "$kmi"
    printf 'uname_r=%s\n' "$uname_r"
    printf 'root_impl=%s\n' "$root_impl"
    printf 'root_mode=%s\n' "$root_mode"
    printf 'driver_mode=%s\n' "$driver_mode"
    printf 'susfs_kernel=%s\n' "$susfs_kernel"
    printf 'susfs_source=%s\n' "$susfs_source"
    printf 'susfs_bin=%s\n' "$susfs_bin"
    printf 'susfs_ksud=%s\n' "$susfs_ksud"
    printf 'susfs_ksud_type=%s\n' "$susfs_ksud_type"
    printf 'susfs_finasu_own=%s\n' "$susfs_finasu_own"
    printf 'susfs_sukisu_impl=%s\n' "$susfs_sukisu_impl"
    printf 'susfs_bin_stale=%s\n' "$susfs_bin_stale"
    printf 'susfs_ver=%s\n' "$susfs_ver"
    printf 'has_kpm=%s\n' "$has_kpm"
    printf 'cmdline_leak=%s\n' "$cmdline_leak"
    printf 'uname_leak=%s\n' "$uname_leak"
    printf 'lkm_file=%s\n' "$lkm_file"
    printf 'lkm_vermagic=%s\n' "$lkm_ver_token"
    printf 'lkm_kmi=%s\n' "$lkm_kmi"
    printf 'lkm_match=%s\n' "$lkm_match"
    printf 'lkm_loaded=%s\n' "$lkm_loaded"
    printf 'last_applied=%s\n' "${applied_summary:-none}"
  } >"$STATE_FILE" 2>/dev/null
  chmod 600 "$STATE_FILE" 2>/dev/null
}

print_all() {
  # Enforce LKM/non-GKI masking in reported config as well.
  if [ "$gki_allowed" = "0" ] || ! is_gki_allowed; then
    printf 'enabled=%s\n' "$opt_enabled"
    printf 'cmdline=0\n'
    printf 'maps=0\n'
    printf 'uname=0\n'
    printf 'paths=0\n'
    printf 'lkm=%s\n' "$opt_lkm"
  else
    printf 'enabled=%s\n' "$opt_enabled"
    printf 'cmdline=%s\n' "$opt_cmdline"
    printf 'maps=%s\n' "$opt_maps"
    printf 'uname=%s\n' "$opt_uname"
    printf 'paths=%s\n' "$opt_paths"
    printf 'lkm=%s\n' "$opt_lkm"
  fi
  printf 'uname_val=%s\n' "$opt_uname_val"
  [ -f "$STATE_FILE" ] && cat "$STATE_FILE" 2>/dev/null
}

if [ "$MODE" = "status" ]; then
  if [ ! -f "$STATE_FILE" ] \
    || ! grep -q '^gki_allowed=' "$STATE_FILE" 2>/dev/null \
    || ! grep -q '^susfs_kernel=' "$STATE_FILE" 2>/dev/null \
    || ! grep -q '^susfs_ksud=' "$STATE_FILE" 2>/dev/null \
    || ! grep -q '^susfs_ksud_type=' "$STATE_FILE" 2>/dev/null \
    || ! grep -q '^susfs_source=' "$STATE_FILE" 2>/dev/null; then
    detect_env
    write_state
  fi
  print_all
  exit 0
fi

# Apply requested OMK SUSFS rules live via SukiSU built-in `ksud susfs` subcommands.
# Does not mutate SukiSU Manager's persistent config or auto-start module.
apply_via_sukisu_ksud() {
  _s_applied=""

  if [ "$opt_cmdline" = "1" ]; then
    if [ "$cmdline_leak" = "leaked" ] || [ -n "$vb_hash" ]; then
      cl_tmp="$STATE_DIR/gki-cmdline.txt"
      clean_cl=""
      if [ -s /proc/bootconfig ]; then
        clean_cl=$(sanitize_bootconfig "$vb_hash")
      elif [ -r /proc/cmdline ]; then
        clean_cl=$(sanitize_cmdline "$(cat /proc/cmdline 2>/dev/null)" "$vb_hash")
      fi
      if [ -n "$clean_cl" ]; then
        printf '%s\n' "$clean_cl" >"$cl_tmp" 2>/dev/null
        chmod 600 "$cl_tmp" 2>/dev/null
        if "$susfs_ksud" susfs set-cmdline-or-bootconfig "$cl_tmp" >/dev/null 2>&1; then
          susfs_cmdline_ok=1
          _s_applied="${_s_applied}cmdline(sukisu),"
          log_msg "applied SukiSU SUSFS bootconfig/cmdline spoof"
        fi
      fi
    else
      log_msg "skipped SukiSU SUSFS cmdline spoof: already clean and no custom vb_hash"
    fi
  fi

  if [ "$opt_maps" = "1" ]; then
    _maps_ok=0
    for _m in \
      "$MODDIR/libs/arm64-v8a/libomk_engineer.so" \
      "$MODDIR/libs/arm64-v8a/inject" \
      "$MODDIR/zygisk/arm64-v8a.so" \
      "$MODDIR/libs/x86_64/libomk_engineer.so" \
      "$MODDIR/libs/x86_64/inject" \
      "$MODDIR/zygisk/x86_64.so"; do
      [ -e "$_m" ] || continue
      if "$susfs_ksud" susfs add-sus-map "$_m" >/dev/null 2>&1; then
        _maps_ok=1
      fi
    done
    [ "$_maps_ok" = "1" ] && { _s_applied="${_s_applied}maps(sukisu),"; log_msg "applied SukiSU SUSFS maps hide"; }
  fi

  if [ "$opt_uname" = "1" ]; then
    if [ "$opt_uname_val" = "auto" ] || [ -z "$opt_uname_val" ]; then
      target_rel=$(clean_uname_release "$uname_r")
    else
      target_rel="$opt_uname_val"
    fi
    if [ -n "$target_rel" ] && [ "$target_rel" != "$uname_r" ]; then
      if "$susfs_ksud" susfs set-uname "$target_rel" "${uname_v:-default}" >/dev/null 2>&1; then
        susfs_uname_ok=1
        _s_applied="${_s_applied}uname(sukisu),"
        log_msg "applied SukiSU SUSFS uname spoof: $target_rel"
      fi
    fi
  fi

  if [ "$opt_paths" = "1" ]; then
    _paths_ok=0
    for _p in /data/adb/omk; do
      [ -e "$_p" ] || continue
      if "$susfs_ksud" susfs add-sus-path "$_p" >/dev/null 2>&1; then
        _paths_ok=1
      fi
    done
    [ "$_paths_ok" = "1" ] && { _s_applied="${_s_applied}paths(sukisu),"; log_msg "applied SukiSU SUSFS VFS path hide (/data/adb/omk)"; }
  fi

  if [ -n "$_s_applied" ]; then
    applied="${applied}${_s_applied}"
    return 0
  fi
  return 1
}

# Apply requested OMK SUSFS rules live via BakaSU built-in `ksud susfs` snake_case subcommands.
# Does not mutate BakaSU Manager's persistent `/data/adb/ksu/.susfs.json` config.
apply_via_bakasu_ksud() {
  _b_applied=""

  if [ "$opt_cmdline" = "1" ]; then
    if [ "$cmdline_leak" = "leaked" ] || [ -n "$vb_hash" ]; then
      cl_tmp="$STATE_DIR/gki-cmdline.txt"
      clean_cl=""
      if [ -s /proc/bootconfig ]; then
        clean_cl=$(sanitize_bootconfig "$vb_hash")
      elif [ -r /proc/cmdline ]; then
        clean_cl=$(sanitize_cmdline "$(cat /proc/cmdline 2>/dev/null)" "$vb_hash")
      fi
      if [ -n "$clean_cl" ]; then
        printf '%s\n' "$clean_cl" >"$cl_tmp" 2>/dev/null
        chmod 600 "$cl_tmp" 2>/dev/null
        if "$susfs_ksud" susfs set_cmdline_or_bootconfig "$cl_tmp" >/dev/null 2>&1; then
          susfs_cmdline_ok=1
          _b_applied="${_b_applied}cmdline(bakasu),"
          log_msg "applied BakaSU SUSFS bootconfig/cmdline spoof"
        fi
      fi
    else
      log_msg "skipped BakaSU SUSFS cmdline spoof: already clean and no custom vb_hash"
    fi
  fi

  if [ "$opt_maps" = "1" ]; then
    _maps_ok=0
    for _m in \
      "$MODDIR/libs/arm64-v8a/libomk_engineer.so" \
      "$MODDIR/libs/arm64-v8a/inject" \
      "$MODDIR/zygisk/arm64-v8a.so" \
      "$MODDIR/libs/x86_64/libomk_engineer.so" \
      "$MODDIR/libs/x86_64/inject" \
      "$MODDIR/zygisk/x86_64.so"; do
      [ -e "$_m" ] || continue
      if "$susfs_ksud" susfs add_sus_map "$_m" >/dev/null 2>&1; then
        _maps_ok=1
      fi
    done
    [ "$_maps_ok" = "1" ] && { _b_applied="${_b_applied}maps(bakasu),"; log_msg "applied BakaSU SUSFS maps hide"; }
  fi

  if [ "$opt_uname" = "1" ]; then
    if [ "$opt_uname_val" = "auto" ] || [ -z "$opt_uname_val" ]; then
      target_rel=$(clean_uname_release "$uname_r")
    else
      target_rel="$opt_uname_val"
    fi
    if [ -n "$target_rel" ] && [ "$target_rel" != "$uname_r" ]; then
      if "$susfs_ksud" susfs set_uname "$target_rel" "${uname_v:-default}" >/dev/null 2>&1; then
        susfs_uname_ok=1
        _b_applied="${_b_applied}uname(bakasu),"
        log_msg "applied BakaSU SUSFS uname spoof: $target_rel"
      fi
    fi
  fi

  if [ "$opt_paths" = "1" ]; then
    _paths_ok=0
    for _p in /data/adb/omk; do
      [ -e "$_p" ] || continue
      if "$susfs_ksud" susfs add_sus_path "$_p" >/dev/null 2>&1; then
        _paths_ok=1
      fi
    done
    [ "$_paths_ok" = "1" ] && { _b_applied="${_b_applied}paths(bakasu),"; log_msg "applied BakaSU SUSFS VFS path hide (/data/adb/omk)"; }
  fi

  if [ -n "$_b_applied" ]; then
    applied="${applied}${_b_applied}"
    return 0
  fi
  return 1
}

# Merge requested OMK rules/settings into FinaSU's exported pretty-printed JSON config,
# validate via `ksud susfs preview`, import atomically, and apply live.
apply_via_finasu_ksud() {
  _f_exp="$STATE_DIR/finasu-susfs-exp.json.$$"
  _f_out="$STATE_DIR/finasu-susfs-new.json.$$"
  _f_maps="$STATE_DIR/finasu-susfs-maps.$$"
  _f_paths="$STATE_DIR/finasu-susfs-paths.$$"
  _f_cl="$STATE_DIR/finasu-susfs-cl.$$"
  rm -f "$_f_exp" "$_f_out" "$_f_maps" "$_f_paths" "$_f_cl" 2>/dev/null

  if ! "$susfs_ksud" susfs export >"$_f_exp" 2>/dev/null || [ ! -s "$_f_exp" ]; then
    rm -f "$_f_exp" 2>/dev/null
    log_msg "FinaSU ksud susfs export failed"
    return 1
  fi

  _want_any=0
  _f_applied=""

  : >"$_f_maps"
  if [ "$opt_maps" = "1" ]; then
    for _m in \
      "$MODDIR/libs/arm64-v8a/libomk_engineer.so" \
      "$MODDIR/libs/arm64-v8a/inject" \
      "$MODDIR/zygisk/arm64-v8a.so" \
      "$MODDIR/libs/x86_64/libomk_engineer.so" \
      "$MODDIR/libs/x86_64/inject" \
      "$MODDIR/zygisk/x86_64.so"; do
      [ -e "$_m" ] || continue
      printf '%s\n' "$_m" >>"$_f_maps"
      _want_any=1
    done
    [ -s "$_f_maps" ] && _f_applied="${_f_applied}maps(finasu),"
  fi

  : >"$_f_paths"
  if [ "$opt_paths" = "1" ]; then
    for _p in /data/adb/omk; do
      [ -e "$_p" ] || continue
      printf '%s\n' "$_p" >>"$_f_paths"
      _want_any=1
    done
    [ -s "$_f_paths" ] && _f_applied="${_f_applied}paths(finasu),"
  fi

  : >"$_f_cl"
  _f_want_cl=0
  if [ "$opt_cmdline" = "1" ]; then
    if [ "$cmdline_leak" = "leaked" ] || [ -n "$vb_hash" ]; then
      _clean_cl=""
      if [ -s /proc/bootconfig ]; then
        _clean_cl=$(sanitize_bootconfig "$vb_hash")
      elif [ -r /proc/cmdline ]; then
        _clean_cl=$(sanitize_cmdline "$(cat /proc/cmdline 2>/dev/null)" "$vb_hash")
      fi
      if [ -n "$_clean_cl" ]; then
        printf '%s' "$_clean_cl" >"$_f_cl"
        _f_want_cl=1
        _want_any=1
        _f_applied="${_f_applied}cmdline(finasu),"
      fi
    else
      log_msg "skipped FinaSU cmdline spoof: already clean and no custom vb_hash"
    fi
  fi

  _f_urel=""
  _f_uver=""
  if [ "$opt_uname" = "1" ]; then
    if [ "$opt_uname_val" = "auto" ] || [ -z "$opt_uname_val" ]; then
      _trel=$(clean_uname_release "$uname_r")
    else
      _trel="$opt_uname_val"
    fi
    if [ -n "$_trel" ] && [ "$_trel" != "$uname_r" ]; then
      _f_urel="$_trel"
      _f_uver="${uname_v:-#1 SMP PREEMPT}"
      _want_any=1
      _f_applied="${_f_applied}uname(finasu),"
    fi
  fi

  if [ "$_want_any" = "0" ]; then
    rm -f "$_f_exp" "$_f_out" "$_f_maps" "$_f_paths" "$_f_cl" 2>/dev/null
    return 0
  fi

  if ! awk \
    -v maps_file="$_f_maps" \
    -v paths_file="$_f_paths" \
    -v cl_file="$_f_cl" \
    -v want_cl="$_f_want_cl" \
    -v urel="$_f_urel" \
    -v uver="$_f_uver" '
    function jesc(s,   r) {
      r = s
      gsub(/\\/, "\\\\", r)
      gsub(/"/, "\\\"", r)
      gsub(/\t/, "\\t", r)
      gsub(/\r/, "", r)
      return r
    }
    BEGIN {
      nm = 0
      while ((getline line < maps_file) > 0) {
        if (line != "") maps[++nm] = line
      }
      close(maps_file)

      np = 0
      while ((getline line < paths_file) > 0) {
        if (line != "") paths[++np] = line
      }
      close(paths_file)

      cl_str = ""
      if (want_cl == 1) {
        first = 1
        while ((getline line < cl_file) > 0) {
          cl_str = (first ? jesc(line) : cl_str "\\n" jesc(line))
          first = 0
        }
        close(cl_file)
      }
      nl = 0
    }
    {
      lines[++nl] = $0
    }
    END {
      # Pass 1: inspect existing rules to avoid duplicates and count total rules.
      in_rules = 0; cur_kind = ""; cur_path = ""; rule_count = 0
      for (i = 1; i <= nl; i++) {
        l = lines[i]
        if (l ~ /^  "rules"[[:space:]]*:[[:space:]]*\[[[:space:]]*\]/) {
          in_rules = 0; continue
        }
        if (l ~ /^  "rules"[[:space:]]*:[[:space:]]*\[/) {
          in_rules = 1; cur_kind = ""; cur_path = ""; continue
        }
        if (in_rules && l ~ /^  \]/) {
          in_rules = 0; continue
        }
        if (in_rules) {
          if (l ~ /^    \{/) { cur_kind = ""; cur_path = ""; rule_count++ }
          else if (match(l, /"kind"[[:space:]]*:[[:space:]]*"[^"]+"/)) {
            cur_kind = substr(l, RSTART, RLENGTH)
            sub(/.*"kind"[[:space:]]*:[[:space:]]*"/, "", cur_kind)
            sub(/"$/, "", cur_kind)
          } else if (match(l, /"path"[[:space:]]*:[[:space:]]*"[^"]+"/)) {
            cur_path = substr(l, RSTART, RLENGTH)
            sub(/.*"path"[[:space:]]*:[[:space:]]*"/, "", cur_path)
            sub(/"$/, "", cur_path)
          } else if (l ~ /^    \}/) {
            if (cur_kind != "" && cur_path != "") have[cur_kind "|" cur_path] = 1
          }
        }
      }

      ne = 0
      for (i = 1; i <= nm; i++) {
        p = maps[i]
        if (!(("map|" p) in have) && (rule_count + ne) < 128) {
          have["map|" p] = 1
          new_rule[++ne] = "    {\n      \"kind\": \"map\",\n      \"path\": \"" jesc(p) "\"\n    }"
        }
      }
      for (i = 1; i <= np; i++) {
        p = paths[i]
        if (!(("path|" p) in have) && (rule_count + ne) < 128) {
          have["path|" p] = 1
          new_rule[++ne] = "    {\n      \"kind\": \"path\",\n      \"path\": \"" jesc(p) "\",\n      \"looping\": false\n    }"
        }
      }

      # Pass 2: emit merged pretty-printed JSON preserving all existing user settings/rules.
      in_settings = 0; in_rules = 0; skip_uname = 0
      out_n = 0
      for (i = 1; i <= nl; i++) {
        l = lines[i]
        if (skip_uname) {
          if (l ~ /^    \}/) {
            comma = (l ~ /,$/) ? "," : ""
            out[++out_n] = "    \"uname\": {"
            out[++out_n] = "      \"release\": \"" jesc(urel) "\","
            out[++out_n] = "      \"version\": \"" jesc(uver) "\""
            out[++out_n] = "    }" comma
            skip_uname = 0
          }
          continue
        }
        if (l ~ /^  "settings"[[:space:]]*:[[:space:]]*\{/) { in_settings = 1; out[++out_n] = l; continue }
        if (in_settings && l ~ /^  \}/) { in_settings = 0; out[++out_n] = l; continue }

        if (in_settings && want_cl == 1 && cl_str != "" && l ~ /^    "cmdline"[[:space:]]*:/) {
          comma = (l ~ /,$/) ? "," : ""
          out[++out_n] = "    \"cmdline\": \"" cl_str "\"" comma
          continue
        }
        if (in_settings && urel != "" && l ~ /^    "uname"[[:space:]]*:/) {
          if (l ~ /\{[[:space:]]*$/) {
            skip_uname = 1
          } else {
            comma = (l ~ /,$/) ? "," : ""
            out[++out_n] = "    \"uname\": {"
            out[++out_n] = "      \"release\": \"" jesc(urel) "\","
            out[++out_n] = "      \"version\": \"" jesc(uver) "\""
            out[++out_n] = "    }" comma
          }
          continue
        }

        if (ne > 0 && l ~ /^  "rules"[[:space:]]*:[[:space:]]*\[[[:space:]]*\]/) {
          comma = (l ~ /,$/) ? "," : ""
          out[++out_n] = "  \"rules\": ["
          for (k = 1; k <= ne; k++) {
            out[++out_n] = new_rule[k] (k < ne ? "," : "")
          }
          out[++out_n] = "  ]" comma
          continue
        }
        if (l ~ /^  "rules"[[:space:]]*:[[:space:]]*\[/) {
          in_rules = 1; out[++out_n] = l; continue
        }
        if (in_rules && l ~ /^  \]/) {
          in_rules = 0
          if (ne > 0) {
            if (out_n > 0 && out[out_n] !~ /,$/) out[out_n] = out[out_n] ","
            for (k = 1; k <= ne; k++) {
              out[++out_n] = new_rule[k] (k < ne ? "," : "")
            }
          }
          out[++out_n] = l
          continue
        }
        out[++out_n] = l
      }

      for (i = 1; i <= out_n; i++) print out[i]
    }
  ' "$_f_exp" >"$_f_out" 2>/dev/null; then
    rm -f "$_f_exp" "$_f_out" "$_f_maps" "$_f_paths" "$_f_cl" 2>/dev/null
    log_msg "FinaSU SUSFS JSON merge failed"
    return 1
  fi

  if ! "$susfs_ksud" susfs preview <"$_f_out" >/dev/null 2>&1; then
    rm -f "$_f_exp" "$_f_out" "$_f_maps" "$_f_paths" "$_f_cl" 2>/dev/null
    log_msg "FinaSU ksud susfs preview rejected merged config; existing config untouched"
    return 1
  fi

  if ! "$susfs_ksud" susfs import <"$_f_out" >/dev/null 2>&1; then
    rm -f "$_f_exp" "$_f_out" "$_f_maps" "$_f_paths" "$_f_cl" 2>/dev/null
    log_msg "FinaSU ksud susfs import failed"
    return 1
  fi

  if ! "$susfs_ksud" susfs apply >/dev/null 2>&1; then
    rm -f "$_f_exp" "$_f_out" "$_f_maps" "$_f_paths" "$_f_cl" 2>/dev/null
    log_msg "FinaSU ksud susfs apply failed"
    return 1
  fi

  rm -f "$_f_exp" "$_f_out" "$_f_maps" "$_f_paths" "$_f_cl" 2>/dev/null
  [ "$_f_want_cl" = "1" ] && susfs_cmdline_ok=1
  [ -n "$_f_urel" ] && susfs_uname_ok=1
  applied="${applied}${_f_applied}"
  log_msg "applied via FinaSU built-in ksud susfs: ${_f_applied}"
  return 0
}

detect_env
applied_summary=""
if [ "$MODE" != "apply" ] && [ -f "$STATE_FILE" ]; then
  applied_summary=$(sed -n 's/^last_applied=//p' "$STATE_FILE" 2>/dev/null | head -n 1 | tr -d '\r')
fi

if [ "$MODE" = "apply" ]; then
  # When invoked as "apply boot", honor opt_enabled; manual "apply" always runs.
  if [ "$2" = "boot" ] && [ "$opt_enabled" != "1" ]; then
    write_state
    exit 0
  fi

  applied=""
  vb_hash=$(read_vb_hash)
  susfs_cmdline_ok=0
  susfs_uname_ok=0

  # 1-4. SUSFS rules (GKI ONLY):
  #      - Prefer external ksu_susfs CLI when present;
  #      - Otherwise use SukiSU / BakaSU / FinaSU built-in `ksud susfs` control plane directly (no external SUSFS module needed!).
  if [ "$gki_allowed" = "1" ] && [ -z "$susfs_bin" ] && [ -n "$susfs_ksud" ]; then
    case "$susfs_ksud_type" in
      sukisu) apply_via_sukisu_ksud || true ;;
      bakasu) apply_via_bakasu_ksud || true ;;
      *)      apply_via_finasu_ksud || true ;;
    esac
  fi

  # 1. /proc/bootconfig or /proc/cmdline Verified Boot spoofing via ksu_susfs CLI (GKI ONLY).
  if [ "$gki_allowed" = "1" ] && [ "$opt_cmdline" = "1" ] && [ -n "$susfs_bin" ]; then
    if [ "$cmdline_leak" = "leaked" ] || [ -n "$vb_hash" ]; then
      cl_tmp="$STATE_DIR/gki-cmdline.txt"
      clean_cl=""
      if [ -s /proc/bootconfig ]; then
        clean_cl=$(sanitize_bootconfig "$vb_hash")
      elif [ -r /proc/cmdline ]; then
        clean_cl=$(sanitize_cmdline "$(cat /proc/cmdline 2>/dev/null)" "$vb_hash")
      fi
      if [ -n "$clean_cl" ]; then
        printf '%s\n' "$clean_cl" >"$cl_tmp" 2>/dev/null
        chmod 600 "$cl_tmp" 2>/dev/null
        if "$susfs_bin" set_cmdline_or_bootconfig "$cl_tmp" >/dev/null 2>&1; then
          susfs_cmdline_ok=1
          applied="${applied}cmdline(susfs),"
          log_msg "applied SUSFS bootconfig/cmdline spoof"
        fi
      fi
    else
      log_msg "skipped SUSFS cmdline spoof: already clean and no custom vb_hash"
    fi
  fi

  # 2. Hide OMK injection memory maps via SUSFS (GKI ONLY).
  if [ "$gki_allowed" = "1" ] && [ "$opt_maps" = "1" ] && [ -n "$susfs_bin" ]; then
    _maps_ok=0
    for _m in \
      "$MODDIR/libs/arm64-v8a/libomk_engineer.so" \
      "$MODDIR/libs/arm64-v8a/inject" \
      "$MODDIR/zygisk/arm64-v8a.so" \
      "$MODDIR/libs/x86_64/libomk_engineer.so" \
      "$MODDIR/libs/x86_64/inject" \
      "$MODDIR/zygisk/x86_64.so"; do
      [ -e "$_m" ] || continue
      if "$susfs_bin" add_sus_map "$_m" >/dev/null 2>&1; then
        _maps_ok=1
      fi
    done
    [ "$_maps_ok" = "1" ] && { applied="${applied}maps(susfs),"; log_msg "applied SUSFS maps hide"; }
  fi

  # 3. Clean uname -r spoofing via SUSFS (GKI ONLY).
  if [ "$gki_allowed" = "1" ] && [ "$opt_uname" = "1" ] && [ -n "$susfs_bin" ]; then
    if [ "$opt_uname_val" = "auto" ] || [ -z "$opt_uname_val" ]; then
      target_rel=$(clean_uname_release "$uname_r")
    else
      target_rel="$opt_uname_val"
    fi
    if [ -n "$target_rel" ] && [ "$target_rel" != "$uname_r" ]; then
      if "$susfs_bin" set_uname "$target_rel" "$uname_v" >/dev/null 2>&1; then
        susfs_uname_ok=1
        applied="${applied}uname(susfs),"
        log_msg "applied SUSFS uname spoof: $target_rel"
      fi
    fi
  fi

  # 4. Kernel VFS path hiding for root-only OMK state directory via SUSFS (GKI ONLY).
  if [ "$gki_allowed" = "1" ] && [ "$opt_paths" = "1" ] && [ -n "$susfs_bin" ]; then
    _paths_ok=0
    for _p in /data/adb/omk; do
      [ -e "$_p" ] || continue
      if "$susfs_bin" add_sus_path "$_p" >/dev/null 2>&1; then
        _paths_ok=1
      fi
    done
    [ "$_paths_ok" = "1" ] && { applied="${applied}paths(susfs),"; log_msg "applied SUSFS VFS path hide (/data/adb/omk)"; }
  fi

  # 5. LKM (.ko) loader:
  #    - In LKM mode (gki_allowed=0), LKM handles its own cmdline/uname directly.
  #    - In GKI mode (gki_allowed=1), LKM only complements items SUSFS did not apply.
  if [ "$opt_lkm" = "1" ] && [ -n "$lkm_file" ] && [ "$lkm_loaded" = "0" ]; then
    if [ "$lkm_match" = "mismatch" ]; then
      applied="${applied}lkm(kmi_mismatch),"
      log_msg "skipped LKM $lkm_file: target KMI ($lkm_kmi) != current KMI ($kmi)"
    else
      if [ "$gki_allowed" = "0" ]; then
        _lkm_cl=1
        _lkm_un=1
      else
        _lkm_cl=0
        _lkm_un=0
        [ "$opt_cmdline" = "1" ] && [ "$susfs_cmdline_ok" = "0" ] && _lkm_cl=1
        [ "$opt_uname" = "1" ] && [ "$susfs_uname_ok" = "0" ] && _lkm_un=1
      fi
      if [ "$_lkm_cl" = "0" ] && [ "$_lkm_un" = "0" ]; then
        if [ -n "$susfs_bin" ] || [ -n "$susfs_ksud" ]; then
          applied="${applied}lkm(standby),"
          log_msg "LKM standby: SUSFS already covered cmdline & uname (dual-mode)"
        fi
      else
        set -- "$lkm_file" "spoof_cmdline=$_lkm_cl" "spoof_uname=$_lkm_un"
        [ "$_lkm_cl" = "1" ] && [ -n "$vb_hash" ] && set -- "$@" "vb_hash=$vb_hash"
        if [ "$_lkm_un" = "1" ] && [ "$opt_uname_val" != "auto" ] && [ -n "$opt_uname_val" ]; then
          set -- "$@" "spoof_release=$opt_uname_val"
        fi
        if insmod "$@" >/dev/null 2>&1; then
          lkm_loaded=1
          applied="${applied}lkm,"
          log_msg "loaded LKM: $lkm_file (profile=$kernel_profile cmdline=$_lkm_cl uname=$_lkm_un)"
        else
          log_msg "failed to load LKM: $lkm_file"
        fi
      fi
    fi
  fi

  applied_summary=$(printf '%s' "$applied" | sed 's/,$//')
  if [ -z "$applied_summary" ]; then
    if [ "$gki_allowed" = "1" ] && [ "$susfs_kernel" = "1" ] && [ -z "$susfs_bin" ] && [ -z "$susfs_ksud" ] \
      && ([ "$opt_cmdline" = "1" ] || [ "$opt_maps" = "1" ] || [ "$opt_uname" = "1" ] || [ "$opt_paths" = "1" ]); then
      if [ "$susfs_finasu_own" = "external" ] || [ "$susfs_finasu_own" = "switching" ]; then
        applied_summary="susfs_finasu_external"
        log_msg "FinaSU SUSFS ownership is ${susfs_finasu_own} and no ksu_susfs CLI binary found"
      elif [ -n "$susfs_bin_stale" ]; then
        applied_summary="susfs_cli_incompatible"
        log_msg "SUSFS built into kernel ($susfs_ver via $susfs_source), but $susfs_bin_stale failed handshake"
      else
        applied_summary="susfs_builtin_no_cli"
        log_msg "SUSFS built into kernel ($susfs_ver via $susfs_source), but no ksu_susfs CLI binary found"
      fi
    else
      applied_summary="no_changes"
    fi
  fi
fi

write_state
print_all
exit 0
