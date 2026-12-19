#!/bin/sh
# SPDX-License-Identifier: GPL-2.0
# Documentation/gs101/tests/run6-steps.sh - issue #27 run 6 post-modeset stage (isolate the reset).
#
# Usage (root, as POST_MODESET of live-tedefer-run.sh): run6-steps.sh OUTDIR
#
# Needs panel-samsung-s6e3hc3 loaded with no_reset=1 or no_init=1, the modeset done and
# wdt-harness.py ARMED in OUTDIR. Counts TE edges on gpp0-3 (gpiomon, 3 s) and injects
# single LP DCS short writes / a panel reset through the panel's dcs_probe / reset_probe
# parameters, into OUTDIR/run6-steps.txt. Every write is bounded by OUTDIR/DEADLINE.
#
#  no_init=1 (reset done in prepare, no DCS sent): TE = 0 is expected after a reset (sleep
#    in, tear off). Then LP sleep out (0x111) + LP tear on (0x135): TE back = the panel
#    survives our reset and responds; still 0 = the panel does not come back from our reset.
#  no_reset=1 (our full init on the bootloader panel): baseline TE decides. If TE is alive,
#    stage 2 isolates the reset on this working panel: reset_probe=1, TE (expect 0), LP
#    sleep out + tear on, TE. If TE is dead, stage 2 is skipped (nothing to isolate; the
#    init content is then the killer) and only an LP tear on is tried.
#  otherwise (e.g. run 6b delay120): only the baseline TE count.
set -u
OUT=$1
P=/sys/module/panel_samsung_s6e3hc3/parameters
PIN=/sys/kernel/debug/pinctrl/10840000.pinctrl-samsung-pinctrl/pins
R="$OUT/run6-steps.txt"
log() { echo "$(date +%H:%M:%S) $*" >>"$R"; sync "$R" 2>/dev/null || sync; }
EDGES=0
te() { # tag
	timeout 3 gpiomon -c gpiochip0 3 >"$OUT/gpiomon.tmp" 2>&1
	EDGES=$(grep -c -E 'rising|falling' "$OUT/gpiomon.tmp")
	log "te[$1] gpp0-3 3 s: $EDGES edges; $(grep 'gpp0-3)' "$PIN" | tr -s ' ')"
	rm -f "$OUT/gpiomon.tmp"
}
w() { # param value tag settle_s
	echo $(( $(date +%s) + 60 )) >"$OUT/DEADLINE"; sync
	echo "<5>run6: $1=$2 ($3)" >/dev/kmsg
	echo "$2" >"$P/$1" 2>>"$R"; rc=$?
	log "$1 $2 ($3) rc=$rc last='$(cat "$P/dcs_probe")'"
	sleep "$4"
	echo 0 >"$OUT/DEADLINE"; sync
}

[ -f "$OUT/ARMED" ] || { echo "harness not armed in $OUT" >&2; exit 2; }
NR=$(cat "$P/no_reset" 2>/dev/null); NI=$(cat "$P/no_init" 2>/dev/null)
n0=$(dmesg | wc -l)
log "=== run6-steps start no_reset=$NR no_init=$NI reset_gpio: $(grep 'gpp24-1)' "$PIN" | tr -s ' ')"
te baseline
if [ "$NI" = Y ]; then
	w dcs_probe 0x111 sleep_out_lp 0.2
	te sleep_out_lp
	te sleep_out_lp+3s
	w dcs_probe 0x135 tear_on_lp 0.1
	te tear_on_lp
	w dcs_probe 0x129 display_on_lp 0.1
	te display_on_lp
elif [ "$NR" = Y ]; then
	if [ "$EDGES" -gt 0 ]; then
		log "TE alive after no_reset init: stage 2 (reset on the working panel)"
		w reset_probe 1 reset 0.1
		te after_reset
		w dcs_probe 0x111 sleep_out_lp 0.2
		te sleep_out_lp
		w dcs_probe 0x135 tear_on_lp 0.1
		te tear_on_lp
		te tear_on_lp+3s
	else
		log "TE dead after no_reset init: stage 2 skipped; one LP tear on"
		w dcs_probe 0x135 tear_on_lp 0.1
		te tear_on_lp
	fi
else
	log "normal prepare (handoff=$(cat "$P/handoff") post_reset_ms=$(cat "$P/post_reset_ms")): baseline TE only"
fi
log "reset_gpio end: $(grep 'gpp24-1)' "$PIN" | tr -s ' ')"
log "=== run6-steps done"
dmesg | tail -n +$((n0 + 1)) >"$OUT/dmesg-delta-run6-steps.txt"; sync
