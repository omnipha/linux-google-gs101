#!/bin/sh
# Documentation/gs101/tests/live-insmod-step.sh - one guarded module load (issue #27).
#
# Usage (root): [INSMOD_ARGS="p=v ..."] live-insmod-step.sh OUTDIR MODULE(.ko|.ko.zst) [SETTLE_S=90] [DEADLINE_S=240]
#
# INSMOD_ARGS (optional) is passed to insmod as module parameters, e.g. dsim_dbg=1.
#
# Requires wdt-harness.py to be ARMED in OUTDIR. Sets OUTDIR/DEADLINE so that a load or
# probe that hangs with the scheduler still alive also ends in a hardware reset, runs
# insmod, waits SETTLE_S for asynchronous/deferred probe, records dmesg delta, lsmod,
# backlight/drm/phy sysfs, then clears the deadline. Every log write is fsynced.
set -u
OUT=$1; MOD=$2; SETTLE=${3:-90}; DL=${4:-240}
[ -f "$OUT/ARMED" ] || { echo "harness not armed in $OUT" >&2; exit 2; }
name=$(basename "$MOD"); name=${name%.zst}; name=${name%.ko}
L="$OUT/step-$name.log"
say() { echo "$(date +%H:%M:%S) $*" >>"$L"; sync "$L" 2>/dev/null || sync; }

case "$MOD" in
  *.zst) KO="$OUT/$name.ko"; zstd -dqf "$MOD" -o "$KO" ;;
  *) KO=$MOD ;;
esac
say "module $MOD sha256 $(sha256sum "$KO" | cut -d' ' -f1)"
n0=$(dmesg | wc -l)
echo $(( $(date +%s) + DL )) >"$OUT/DEADLINE"; sync
ARGS=${INSMOD_ARGS:-}
say "deadline +${DL}s armed; insmod $KO $ARGS"
echo "<5>live-insmod-step: insmod $name $ARGS" >/dev/kmsg
# shellcheck disable=SC2086 # ARGS is a list of module parameters
insmod "$KO" $ARGS >>"$L" 2>&1; rc=$?
say "insmod rc=$rc"
i=0
while [ $i -lt "$SETTLE" ]; do sleep 5; i=$((i+5)); say "alive +${i}s"; done
dmesg | tail -n +$((n0+1)) >"$OUT/dmesg-delta-$name.txt"; sync
say "dmesg delta lines: $(wc -l <"$OUT/dmesg-delta-$name.txt")"
say "bad markers: $(grep -ciE 'oops|panic|BUG:|WARNING:|Call trace|timed out|-110|Unknown symbol|disagrees|cfi' "$OUT/dmesg-delta-$name.txt")"
{ echo "--- lsmod"; lsmod | grep -E 'gs101|s6e3hc3|dsim|drm_dma'
  echo "--- backlight"; for b in /sys/class/backlight/*; do [ -e "$b" ] && echo "$b brightness=$(cat $b/brightness) max=$(cat $b/max_brightness) bl_power=$(cat $b/bl_power 2>/dev/null)"; done
  echo "--- drm"; ls /sys/class/drm 2>&1
  for c in /sys/class/drm/card*-*; do [ -e "$c/status" ] && echo "$c status=$(cat $c/status) enabled=$(cat $c/enabled 2>/dev/null)"; done
  echo "--- phy"; ls /sys/class/phy 2>&1
  echo "--- deferred"; cat /sys/kernel/debug/devices_deferred 2>/dev/null
} >>"$L" 2>&1
echo 0 >"$OUT/DEADLINE"; sync
say "deadline cleared; step done rc=$rc"
exit $rc
