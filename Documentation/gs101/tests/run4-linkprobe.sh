#!/bin/sh
# SPDX-License-Identifier: GPL-2.0
# Documentation/gs101/tests/run4-linkprobe.sh - issue #27 run 4: DCS -> TE link probe on the bootloader panel.
#
# Usage (as user with sudo -n, from the repo root, after a reboot into a clean slot_a):
#   Documentation/gs101/tests/run4-linkprobe.sh [OUTDIR]
#
# Checks the clean state (no display modules, kernel #39+, CmaTotal 98304 kB, active slot _a,
# slot_b bootable), verifies the staged cand27f module hashes, arms wdt-harness.py and starts
# live-tedefer-run.sh detached with TE_PROBE=1, panel link_probe=1 (no reset, no init),
# dsim_dbg=1 te_func=2 and POST_MODESET=link-probe-steps.sh (DCS -> TE matrix). Returns once
# the run is launched; results land in OUTDIR (run.log, te-probe.txt, link-probe.txt).
set -eu
OUT=${1:-/home/user/wdt-proof/live-slota-linkprobe-20261219}
STG=/home/user/cand27f-linkprobe
DRM_SHA=ad773a0e37ca050c45f5ef9142ef5649ce9502cc5ab012b8b8522f7388d07d04
PANEL_SHA=911ee5f48a2770a6e5b9c72cc1922b326671d46e7b2b5c20578ff78b197ce36a
cd "$(dirname "$(readlink -f "$0")")/../../.."

die() { echo "ABORT: $*" >&2; exit 1; }
grep -qE '^(gs101_drm|panel_samsung_s6e3hc3|phy_gs101_mipi_dsim|drm_dma_helper) ' /proc/modules &&
	die "display modules loaded (reboot first)"
b=$(uname -v | sed -n 's/^#\([0-9]*\).*/\1/p')
[ "${b:-0}" -ge 39 ] || die "kernel build #$b < #39"
grep -qE '^CmaTotal: +98304 kB' /proc/meminfo || die "CmaTotal != 98304 kB"
st=$(sudo -n gs101-bootctrl status)
echo "$st" | grep -qx 'active_slot=_a' || die "active slot not _a"
echo "$st" | grep -qE '^slot_b: .*unbootable=0' || die "slot_b not bootable"
[ "$(sha256sum "$STG/gs101-drm.ko" | cut -d' ' -f1)" = "$DRM_SHA" ] || die "gs101-drm.ko sha256"
[ "$(sha256sum "$STG/panel-samsung-s6e3hc3.ko" | cut -d' ' -f1)" = "$PANEL_SHA" ] || die "panel sha256"
pgrep -f wdt-harness.py >/dev/null && die "a wdt-harness.py is already running"
[ -e "$OUT" ] && die "$OUT exists"

echo "$st"; uname -v; uptime
sudo -n mkdir -m 700 "$OUT"
sudo -n sh -c "setsid nohup python3 Documentation/gs101/tests/wdt-harness.py $OUT --timeout 120 >$OUT.out 2>&1 </dev/null &"
i=0
while ! sudo -n test -f "$OUT/ARMED"; do
	i=$((i + 1)); [ $i -le 30 ] || die "harness did not arm"; sleep 1
done
echo "harness armed"
sudo -n sh -c "TE_PROBE=1 PANEL_KO=$STG/panel-samsung-s6e3hc3.ko PANEL_ARGS='link_probe=1' POST_MODESET=$PWD/Documentation/gs101/tests/link-probe-steps.sh \
	DRM_ARGS='dsim_dbg=1 te_func=2' setsid nohup Documentation/gs101/tests/live-tedefer-run.sh \
	$OUT $STG/gs101-drm.ko >$OUT/run.out 2>&1 </dev/null &"
echo "run 4 launched: $OUT (wait for RUN-DONE, ~6 min)"
