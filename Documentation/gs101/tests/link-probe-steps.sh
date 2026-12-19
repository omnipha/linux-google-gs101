#!/bin/sh
# SPDX-License-Identifier: GPL-2.0
# Documentation/gs101/tests/link-probe-steps.sh - issue #27 run 4: DCS -> TE matrix.
#
# Usage (root): link-probe-steps.sh OUTDIR
#
# Needs panel-samsung-s6e3hc3 loaded with link_probe=1 (bootloader panel state kept, no
# reset/init) and the modeset done, and wdt-harness.py ARMED in OUTDIR. Injects single DCS
# short writes through the panel's dcs_probe parameter and counts TE edges on gpp0-3
# (gpiomon, 2 s) after each one, into OUTDIR/link-probe.txt. Sleep in (0x10) and tear off
# (0x34) stop TE on a panel that receives the packet; sleep out (0x11) / tear on (0x35)
# bring it back. HS steps run first; tear on comes last because 0x35 raised CMD_LOCK in
# runs 1-3 and later writes may then time out. Every write is bounded by OUTDIR/DEADLINE.
set -u
OUT=$1
P=/sys/module/panel_samsung_s6e3hc3/parameters
PIN=/sys/kernel/debug/pinctrl/10840000.pinctrl-samsung-pinctrl/pins
R="$OUT/link-probe.txt"
log() { echo "$(date +%H:%M:%S) $*" >>"$R"; sync "$R" 2>/dev/null || sync; }
te() { # tag
	timeout 2 gpiomon -c gpiochip0 3 >"$OUT/gpiomon.tmp" 2>&1
	log "te[$1] gpp0-3 2 s: $(grep -c -E 'rising|falling' "$OUT/gpiomon.tmp") edges; $(grep 'gpp0-3)' "$PIN" | tr -s ' ')"
	rm -f "$OUT/gpiomon.tmp"
}
step() { # value tag settle_ms
	echo $(( $(date +%s) + 60 )) >"$OUT/DEADLINE"; sync
	echo "<5>link-probe: dcs_probe $1 ($2)" >/dev/kmsg
	echo "$1" >"$P/dcs_probe" 2>>"$R"; rc=$?
	log "dcs_probe $1 ($2) rc=$rc last='$(cat "$P/dcs_probe")'"
	sleep "$3"
	te "$2"
	echo 0 >"$OUT/DEADLINE"; sync
}

[ -f "$OUT/ARMED" ] || { echo "harness not armed in $OUT" >&2; exit 2; }
[ "$(cat "$P/link_probe" 2>/dev/null)" = Y ] || { echo "panel not loaded with link_probe=1" >&2; exit 3; }
n0=$(dmesg | wc -l)
log "=== link-probe start"
te baseline
step 0x10 sleep_in_hs 0.2
step 0x11 sleep_out_hs 0.2
te sleep_out_hs+2s
step 0x110 sleep_in_lp 0.2
step 0x111 sleep_out_lp 0.2
te sleep_out_lp+2s
step 0x34 tear_off_hs 0.1
step 0x134 tear_off_lp 0.1
step 0x35 tear_on_hs 0.1
step 0x135 tear_on_lp 0.1
log "=== link-probe done"
dmesg | tail -n +$((n0 + 1)) >"$OUT/dmesg-delta-link-probe.txt"; sync
