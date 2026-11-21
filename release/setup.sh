#!/bin/sh
# GhostLock + KernelSU driver for the HUAWEI P50 Pro (JAD-AL00).
#
# One bundle covers every supported firmware: setup.sh reads the running
# kernel, looks it up in the manifest, and runs that firmware's exploit.
#   - verified firmwares run directly
#   - known-but-untested firmwares ask for confirmation first
#   - anything else is refused
#
# Runs either on the phone (a root-capable shell) or on the PC (adb
# attached). The flow is the same either way: stage a fresh run directory,
# launch the chain detached (never piped), watch for the KernelSU module,
# then run the rendered loader (ksud stages, manager crowning) and retry on
# failure with a brand-new run directory.
#
# Bundle layout (same directory as this script):
#   exploits/<ver>/exploit   per-firmware exploit binaries
#   manifest                 "<uname -r>|<firmware>|<verified|untested>"
#   kernelsu.ko  ksud  mkappid  kmsg_dumper.sh  ksu_loader.tmpl
#
# NOTE: keep this file POSIX-clean - on the device it runs under Android's
# sh, not bash.

HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)

ATTEMPTS=3
RD_ROOT=/data/local/tmp
PKG=me.weishu.kernelsu
# Chain flags. --no-rt is mandatory: with RT scheduling the reap/trigger
# ordering that parks the carrier breaks and the ghost write never lands.
CHAIN_ARGS="--ksu-bypass --ksu-selinux-off --ksu-trust-module --no-rt"

# ---- environment detection -------------------------------------------------
MODE=unknown
if command -v getprop >/dev/null 2>&1 && [ -e /system/bin/sh ]; then
  MODE=device
elif command -v adb >/dev/null 2>&1; then
  MODE=pc
  SERIAL="${1:-}"
  if [ -n "$SERIAL" ]; then ADB="adb -s $SERIAL"; else ADB="adb"; fi
else
  echo "no getprop (not on the device) and no adb (not on a PC) - cannot run"
  exit 1
fi

dev() {  # run a command on the device (single string; adb re-splits it)
  if [ "$MODE" = pc ]; then $ADB shell "$*"; else sh -c "$*"; fi
}

put() {  # put <local> <device-path>
  if [ "$MODE" = pc ]; then $ADB push "$1" "$2" >/dev/null 2>&1 || return 1
  else cp "$1" "$2" || return 1; fi
}

wait_booted() {
  i=0
  while [ $i -lt 60 ]; do
    if [ "$MODE" = pc ]; then
      st=$($ADB get-state 2>/dev/null | tr -d '\r')
      [ "$st" = device ] && return 0
    else
      [ "$(getprop sys.boot_completed 2>/dev/null)" = 1 ] && return 0
    fi
    i=$((i + 1))
    sleep 5
  done
  return 1
}

dev_uptime() {
  U=$(dev "cut -d. -f1 /proc/uptime" 2>/dev/null | tr -d '\r')
  case "$U" in ''|*[!0-9]*) echo 0 ;; *) echo "$U" ;; esac
}

# Reboot with every method the two states allow. After a failed chain the
# system is often degraded: su and PowerManager are dead, setprop is denied,
# so fall back to the kernel-domain cmd watcher and then to the host adb.
reboot_device() {
  U0=$(dev_uptime)
  echo "--- rebooting (uptime $U0)"
  dev "su -c reboot" >/dev/null 2>&1
  dev "printf 'reboot\n' > $RD_ROOT/gl_cmd" >/dev/null 2>&1
  dev "svc power reboot" >/dev/null 2>&1
  dev "setprop sys.powerctl reboot" >/dev/null 2>&1
  [ "$MODE" = pc ] && $ADB reboot >/dev/null 2>&1
  i=0
  while [ $i -lt 48 ]; do
    sleep 5
    i=$((i + 1))
    U=$(dev_uptime)
    if [ "$U" -gt 0 ] && [ "$U" -lt "$U0" ]; then
      echo "--- rebooted (uptime $U)"
      return 0
    fi
  done
  echo "!!! REBOOT FAILED - hold power ~10s by hand"
  return 1
}

# ---- preflight -------------------------------------------------------------
[ -f "$HERE/manifest" ] || { echo "missing manifest next to setup.sh"; exit 1; }

wait_booted || { echo "device never reported boot_completed"; exit 1; }

K=$(dev "uname -r" | tr -d '\r')
[ -n "$K" ] || { echo "cannot read uname -r - refusing (manifest grep would match everything)"; exit 1; }

MATCH=$(grep -F "$K|" "$HERE/manifest" | head -1)
if [ -z "$MATCH" ]; then
  echo "unsupported kernel: $K"
  echo "known kernels:"
  cut -d'|' -f1 "$HERE/manifest" | sed 's/^/  /'
  exit 1
fi
VER=$(printf '%s' "$MATCH" | cut -d'|' -f2)
STATUS=$(printf '%s' "$MATCH" | cut -d'|' -f3)
# Columns 4 and 5 are optional so that older bundles/manifests still work:
#   <kernel>|<firmware>|<verified|untested>|<module>|<min uptime>
# Each firmware can ship its own module (HM3 needs a different .ko than HM4)
# and its own fire threshold (HM3 proved reliable from 200 s, HM4 needs 560 s).
MOD=$(printf '%s' "$MATCH" | cut -d'|' -f4)
[ -n "$MOD" ] || MOD=kernelsu.ko
MINUP=$(printf '%s' "$MATCH" | cut -d'|' -f5)
case "$MINUP" in ''|*[!0-9]*) MINUP=360 ;; esac
# KS_MINUP overrides the manifest threshold (e.g. KS_MINUP=560 to wait for a
# fully idle system). 360 s is the shipped default on every firmware.
case "$KS_MINUP" in
  ''|*[!0-9]*) ;;
  *) MINUP=$KS_MINUP ;;
esac
echo "kernel:   $K"
echo "firmware: $VER ($STATUS)"
echo "module:   $MOD"
echo "min uptime: ${MINUP}s"

if [ "$STATUS" != "verified" ]; then
  printf 'This firmware is known but untested. Continue? [y/N] '
  read -r ans
  case "$ans" in
    y|Y|yes|YES) ;;
    *) echo "aborted"; exit 1 ;;
  esac
fi

EXP="$HERE/exploits/$VER/exploit"
[ -f "$EXP" ] || { echo "missing exploit for $VER: $EXP"; exit 1; }

if dev "grep -q kernelsu /proc/modules"; then
  echo "REFUSE: kernelsu is already loaded this boot - reboot first"
  exit 2
fi

UP=$(dev "cut -d. -f1 /proc/uptime" | tr -d '\r')
case "$UP" in
  ''|*[!0-9]*) echo "cannot read uptime"; exit 1 ;;
esac
# 200 s is the old floor (boot storm only). Since 4.2.0.211 a plant that is
# interrupted between setsockopt and the trigger leaves a garbage wait_lock,
# and the PI walk then spins that CPU with IRQs off forever. Those interrupts
# are far rarer once the boot work has drained, so wait for a quiet system.
if [ "$UP" -lt "$MINUP" ]; then
  echo "REFUSE: uptime ${UP}s < ${MINUP}s (system still busy) - retry later"
  exit 3
fi

# The manager polls the driver while the chain runs; stop it first, it is
# relaunched by the loader once the module is Live and enforcing is back.
dev "am force-stop $PKG" >/dev/null 2>&1

# ---- attempts --------------------------------------------------------------
n=0
while [ $n -lt $ATTEMPTS ]; do
  n=$((n + 1))
  STAMP=$(date +%Y%m%d_%H%M%S)
  RD=$RD_ROOT/ksu_run_$STAMP
  echo "--- attempt $n/$ATTEMPTS  rd=$RD"

  # A failed attempt reboots the device; the chain refuses to run during the
  # boot storm (ghost slots come out dirty and the trigger never lands).
  i=0
  while [ $i -lt 60 ]; do
    UP=$(dev "cut -d. -f1 /proc/uptime" 2>/dev/null | tr -d '\r')
    case "$UP" in ''|*[!0-9]*) UP=0 ;; esac
    [ "$UP" -ge "$MINUP" ] && break
    i=$((i + 1))
    sleep 5
  done

  dev "mkdir -p $RD"
  ok=1
  put "$EXP" "$RD/exploit" || ok=0
  [ $ok -eq 1 ] && { put "$HERE/$MOD" "$RD/kernelsu.ko" || ok=0; }
  for f in ksud mkappid kmsg_dumper.sh; do
    [ $ok -eq 1 ] || break
    put "$HERE/$f" "$RD/$f" || ok=0
  done
  [ $ok -eq 1 ] || { echo "staging failed"; continue; }

  # capture the real UUID before any ghost write touches the ctl_table
  dev "printf '%s 0\n' \"\$(cat /proc/sys/kernel/random/boot_id)\" > $RD/gl.slot"

  sed -e "s|@RUNDIR@|$RD|g" \
      -e "s|@KO@|$RD/kernelsu.ko|g" \
      -e "s|@KS@|$RD/ksud|g" \
      -e "s|@MK@|$RD/mkappid|g" \
      -e "s|@PKG@|$PKG|g" \
      -e "s|@FREEZE_HISECD@|1|g" \
      -e "s|@STAGES@|1|g" \
      "$HERE/ksu_loader.tmpl" > "$HERE/ksu_loader.sh"
  put "$HERE/ksu_loader.sh" "$RD/ksu_loader.sh" || { echo "staging loader failed"; continue; }
  rm -f "$HERE/ksu_loader.sh"

  dev "chmod 755 $RD/exploit $RD/ksud $RD/mkappid $RD/kernelsu.ko $RD/kmsg_dumper.sh $RD/ksu_loader.sh"

  # 80GT-style CPU rotation: a garbage wait_lock permanently spins the core
  # the walk runs on, so retries are pinned to another core (core 0 is left
  # to the parent). The exploit honours GHOST_CPU at startup.
  PIN=""
  if [ $n -gt 1 ]; then
    C=$((n - 1))
    if dev "[ -d /sys/devices/system/cpu/cpu$C ]"; then PIN="env GHOST_CPU=$C"; fi
  fi
  dev "cd $RD && nohup ./kmsg_dumper.sh $RD > $RD/dmw.out 2>&1 &"
  dev "cd $RD && nohup $PIN ./exploit --ksu $RD/kernelsu.ko $CHAIN_ARGS > $RD/gl.log 2>&1 &"
  echo "chain launched"

  # ---- watch for the module ---------------------------------------------
  live=0
  i=0
  while [ $i -lt 60 ]; do
    i=$((i + 1))
    sleep 5
    if ! dev "true" >/dev/null 2>&1; then
      # adb dropped: either a reboot (chain oops) or a transient hiccup
      sleep 10
      if wait_booted; then
        if dev "grep -q kernelsu /proc/modules"; then
          live=1
          break
        fi
        echo "device rebooted - attempt $n lost"
        break
      fi
      continue
    fi
    if dev "grep -q 'kernelsu.*Live' /proc/modules"; then
      live=1
      break
    fi
  done

  if [ $live -eq 0 ]; then
    echo "FAIL: module never reached Live"
    dev "tail -15 $RD/gl.log" 2>/dev/null
    reboot_device || exit 5
    continue
  fi

  dev "grep -i kernelsu /proc/modules"
  echo "--- running loader ---"
  dev "sh $RD/ksu_loader.sh"

  LRC=$(dev "cat $RD/loader.done" 2>/dev/null | tr -d '\r')
  ENF=$(dev "getenforce" 2>/dev/null | tr -d '\r')
  echo "loader rc=$LRC getenforce=$ENF"
  if [ "$ENF" = "Enforcing" ] && [ "$LRC" = "0" ]; then
    echo "=== SUCCESS (firmware $VER, attempt $n)"
    # 80GT post-load watch: an earlier 4.2 build died minutes after Live, so
    # keep probing before declaring victory (WATCH_SEC=0 disables it).
    WATCH_SEC=${WATCH_SEC:-360}
    echo "--- post-load watch ${WATCH_SEC}s"
    w=0
    while [ $w -lt $WATCH_SEC ]; do
      sleep 5
      w=$((w + 5))
      if ! dev "true" >/dev/null 2>&1; then
        echo "!!! DEVICE LOST after ${w}s - hold power ~10s, then rerun"
        exit 6
      fi
      M=$(dev "grep -c 'kernelsu.*Live' /proc/modules" 2>/dev/null | tr -d '\r')
      if [ "$M" = "0" ]; then
        echo "!!! module gone after ${w}s"
        exit 7
      fi
    done
    echo "--- watch clean ${WATCH_SEC}s"
    break
  fi
  echo "FAIL: loader rc=$LRC enforcing=$ENF"
  break   # the module is loaded; a retry needs a reboot, not another chain
done

# ---- post-run --------------------------------------------------------------
if [ "$(dev "grep -c kernelsu /proc/modules" | tr -d '\r')" != "0" ]; then
  # keep the current run directory, drop stale ones (best effort: the ghost
  # write can poison inodes, rm may fail and that is fine)
  for d in $RD_ROOT/ksu_run_*; do
    [ "$d" = "$RD" ] && continue
    dev "rm -rf $d" >/dev/null 2>&1
  done
  echo "done. manager should show WORKING (jailbreak mode)."
else
  echo "nothing loaded - device left clean, reboot and try again."
  exit 4
fi
