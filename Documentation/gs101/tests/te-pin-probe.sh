#!/bin/sh
# SPDX-License-Identifier: GPL-2.0
# #27: probe the panel TE line on gs101 (raven: gpp0-3 = disp_te_pri, gpp0-4 = disp_te_sec).
#
# Usage (root): te-pin-probe.sh OUTFILE [TAG]
#
# Records the pin mux/level from pinctrl debugfs, samples DAT 1000 times per pin, then
# counts edges with gpiomon (libgpiod v2) for 3 s per pin. Note: gpiomon requests the
# line as an input/EINT and leaves the pin at CON=0 (input) afterwards; the DSIM driver
# re-selects its pinctrl state on the next power on. Read-only otherwise.
set -u
OUT=$1; TAG=${2:-probe}
P=/sys/kernel/debug/pinctrl/10840000.pinctrl-samsung-pinctrl
{
	echo "=== te-pin-probe [$TAG] $(date +%H:%M:%S)"
	grep -E 'gpp0-[34]\)' "$P/pins" "$P/pinmux-pins"
	for pin in 3 4; do
		echo "--- gpp0-$pin DAT samples x1000"
		i=0
		while [ $i -lt 1000 ]; do grep "gpp0-$pin)" "$P/pins"; i=$((i + 1)); done |
			sed 's/.*DAT(\(0x[0-9a-f]*\)).*/DAT=\1/' | sort | uniq -c
	done
	for pin in 3 4; do
		timeout 3 gpiomon -c gpiochip0 "$pin" >"$OUT.gpiomon$pin" 2>&1
		echo "--- gpiomon gpp0-$pin 3 s: $(grep -c -E 'rising|falling' "$OUT.gpiomon$pin") edges"
		head -4 "$OUT.gpiomon$pin"
		rm -f "$OUT.gpiomon$pin"
	done
	grep -E 'gpp0-[34]\)' "$P/pins"
} >>"$OUT" 2>&1
sync
