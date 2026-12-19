#!/bin/sh
# Documentation/gs101/tests/live-tedefer-run.sh - guarded display module sequence for the
# issue #27 te_defer test (DSI DCS -110 during panel init).
#
# Usage (root): [PANEL_KO=path] [PANEL_ARGS=".."] [DRM_ARGS=".."] live-tedefer-run.sh OUTDIR GS101_DRM_KO
#
# PANEL_KO replaces the staging panel module (its SHA-256 is then only recorded);
# PANEL_ARGS / DRM_ARGS are module parameters (DRM_ARGS default: dsim_dbg=1).
# TE_PROBE=1 runs te-pin-probe.sh (TE line level/edges) before the first module load
# (bootloader-initialised panel) and after the modeset, into OUTDIR/te-probe.txt.
# POST_MODESET=script runs "script OUTDIR" after that, before the backlight test.
#
# Requires wdt-harness.py ARMED in OUTDIR. Loads, one guarded live-insmod-step.sh each:
#   phy-gs101-mipi-dsim (staging) -> panel-samsung-s6e3hc3 (staging) -> drm_dma_helper
#   (cand27b) -> GS101_DRM_KO with DRM_ARGS (150 s modeset settle).
# Then records IRQs, DRM state and a DEADLINE-guarded backlight write test. It never
# rmmods anything: rmmod of a gs101_drm with a stuck commit froze the SoC on 2026-12-19
# 07:07; rollback is a reboot (the modules are quarantined and never load at boot).
set -u
OUT=$1; DRM=$2
HERE=$(dirname "$(readlink -f "$0")")
STEP="$HERE/live-insmod-step.sh"
STG=/usr/local/lib/gs101-drm-staging/7.3.0-rc6-gs101
DMA=/home/user/cand27b-images/drm_dma_helper.ko
L="$OUT/run.log"
say() { echo "$(date +%H:%M:%S) $*" >>"$L"; sync "$L" 2>/dev/null || sync; }
irqs() { grep -iE 'dsi|decon|dpp' /proc/interrupts | tr -s ' '; }

[ -f "$OUT/ARMED" ] || { echo "harness not armed in $OUT" >&2; exit 2; }
if grep -qE '^(gs101_drm|panel_samsung_s6e3hc3|phy_gs101_mipi_dsim|drm_dma_helper) ' /proc/modules; then
	say "ABORT: display modules already loaded"; exit 3
fi

# expected SHA-256 (issue27-live-module-test-20261219.md section 2)
check() { # file expected
	h=$(sha256sum "$1" | cut -d' ' -f1)
	say "sha256 $1 $h"
	[ "$h" = "$2" ] || { say "ABORT: sha256 mismatch for $1"; exit 4; }
}
zstd -dqf "$STG/phy-gs101-mipi-dsim.ko.zst" -o "$OUT/phy-gs101-mipi-dsim.ko"
if [ -n "${PANEL_KO:-}" ]; then
	cp "$PANEL_KO" "$OUT/panel-samsung-s6e3hc3.ko"
else
	zstd -dqf "$STG/panel-samsung-s6e3hc3.ko.zst" -o "$OUT/panel-samsung-s6e3hc3.ko"
fi
cp "$DMA" "$OUT/drm_dma_helper.ko"
cp "$DRM" "$OUT/gs101-drm.ko"
check "$OUT/phy-gs101-mipi-dsim.ko" 82f8edf5475acd37891660f4dd0e3af5a40ab2192cd0d65b8ec9f4b154981b97
if [ -n "${PANEL_KO:-}" ]; then
	say "panel (built) $(sha256sum "$OUT/panel-samsung-s6e3hc3.ko" | cut -d' ' -f1) args='${PANEL_ARGS:-}'"
else
	check "$OUT/panel-samsung-s6e3hc3.ko" 6149aef8c4e6d18cd32f812a2c61474ccdeea26de997d77247687d70d6922931
fi
check "$OUT/drm_dma_helper.ko" b411c46d6e5f0cdb0ed575faf820ba2ab6b7869f91926ad670ee960ead311f20
say "gs101-drm.ko $(sha256sum "$OUT/gs101-drm.ko" | cut -d' ' -f1) $(modinfo -F vermagic "$OUT/gs101-drm.ko")"

{ echo "--- irqs before"; irqs; grep -E 'Cma(Total|Free)' /proc/meminfo; } >>"$L"

if [ "${TE_PROBE:-0}" = 1 ]; then
	"$HERE/te-pin-probe.sh" "$OUT/te-probe.txt" before-modules
	say "te-probe before-modules: $(grep -E 'gpiomon' "$OUT/te-probe.txt" | tr '\n' ' ')"
fi

"$STEP" "$OUT" "$OUT/phy-gs101-mipi-dsim.ko" 20 120 || { say "phy step rc=$?"; exit 5; }
INSMOD_ARGS="${PANEL_ARGS:-}" "$STEP" "$OUT" "$OUT/panel-samsung-s6e3hc3.ko" 20 120 || { say "panel step rc=$?"; exit 5; }
"$STEP" "$OUT" "$OUT/drm_dma_helper.ko" 15 120 || { say "dma step rc=$?"; exit 5; }
INSMOD_ARGS="${DRM_ARGS:-dsim_dbg=1}" "$STEP" "$OUT" "$OUT/gs101-drm.ko" 150 300 || { say "gs101-drm step rc=$?"; exit 5; }

D="$OUT/dmesg-delta-gs101-drm.txt"
{
	echo "--- irqs after modeset"; irqs
	echo "--- summary"
	echo "dsi_-110: $(grep -c 'failed: -110' "$D")"
	echo "ph_timeout: $(grep -c 'ph timeout' "$D")"
	echo "vblank_timeouts: $(grep -c 'vblank wait timed out' "$D")"
	echo "flip_done_timeouts: $(grep -c 'flip_done timed out' "$D")"
	echo "--- te/flush lines"; grep -E 'te\[|dump\[|flush:|rx |rd_diag' "$D"
	echo "--- drm state"
	for s in /sys/kernel/debug/dri/*/state; do
		n=$(dirname "$s")/name
		grep -q gs101 "$n" 2>/dev/null && { echo "$s"; grep -E 'crtc\[|enable=|active=|plane\[|fb=|connector\[|crtc=' "$s"; }
	done
	echo "--- backlight"
	for b in /sys/class/backlight/*; do echo "$b brightness=$(cat "$b/brightness") actual=$(cat "$b/actual_brightness") max=$(cat "$b/max_brightness")"; done
} >>"$L" 2>&1
sync

if [ "${TE_PROBE:-0}" = 1 ]; then
	"$HERE/te-pin-probe.sh" "$OUT/te-probe.txt" after-modeset
	say "te-probe after-modeset: $(grep -E 'gpiomon' "$OUT/te-probe.txt" | tail -n 2 | tr '\n' ' ')"
fi

# optional extra stage after the modeset (e.g. link-probe-steps.sh), given OUTDIR
if [ -n "${POST_MODESET:-}" ]; then
	say "post-modeset hook $POST_MODESET"
	"$POST_MODESET" "$OUT"; say "post-modeset hook rc=$?"
fi

# backlight write test, guarded by a deadline (a DCS write can hang the DSI host)
BL=$(ls -d /sys/class/backlight/* 2>/dev/null | head -n1)
if [ -n "$BL" ]; then
	echo $(( $(date +%s) + 120 )) >"$OUT/DEADLINE"; sync
	n0=$(dmesg | wc -l)
	echo "<5>bl-test: start" >/dev/kmsg
	for v in 200 2047 600 1023; do
		echo "$v" >"$BL/brightness"; rc=$?
		say "bl write $v rc=$rc brightness=$(cat "$BL/brightness") actual=$(cat "$BL/actual_brightness")"
		sleep 5
	done
	dmesg | tail -n +$((n0+1)) >"$OUT/dmesg-delta-backlight.txt"; sync
	say "bl dmesg delta lines: $(wc -l <"$OUT/dmesg-delta-backlight.txt"), -110: $(grep -c -- '-110' "$OUT/dmesg-delta-backlight.txt")"
	echo 0 >"$OUT/DEADLINE"; sync
fi
{ echo "--- irqs end"; irqs; } >>"$L"
say "run done (modules left loaded; rollback = reboot)"
touch "$OUT/RUN-DONE"; sync
