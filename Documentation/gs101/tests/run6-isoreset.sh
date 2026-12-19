#!/bin/sh
# SPDX-License-Identifier: GPL-2.0
# Documentation/gs101/tests/run6-isoreset.sh - issue #27 run 6: isolate the panel reset.
#
# Usage (as user with sudo -n, from the repo root, after a reboot into a clean slot_a):
#   Documentation/gs101/tests/run6-isoreset.sh noreset|noinit [OUTDIR]
#
# Run 4 (bootloader panel kept: no reset, no init) was the only run with TE; run 5 (our
# reset + our init, all DCS in LP) killed it. Run 6 splits the two, one variant per boot
# (the display modules cannot be unloaded; rollback = reboot):
#   noreset (6a): panel init_lpm=1 tear_on_late=1 no_reset=1 - full init in LP, no reset.
#   noinit  (6b): panel init_lpm=1 no_init=1 - reset in prepare, then no DCS at all.
# Both with gs101-drm dsim_dbg=1 te_func=2 dsim_regsnap=1 (as run 5), TE_PROBE=1 (3 s gpiomon
# gpp0-3 before the first module load and after the modeset) and run6-steps.sh as the
# post-modeset stage. Checks the clean state (no display modules, kernel #39+, CmaTotal
# 98304 kB, active slot _a, slot_b bootable), verifies the staged cand27h module hashes,
# arms wdt-harness.py and starts live-tedefer-run.sh detached. Results land in OUTDIR.
set -eu
V=${1:-}
case "$V" in
noreset) PARGS='init_lpm=1 tear_on_late=1 no_reset=1' ;;
noinit) PARGS='init_lpm=1 no_init=1' ;;
*) echo "usage: $0 noreset|noinit [OUTDIR]" >&2; exit 1 ;;
esac
OUT=${2:-/home/user/wdt-proof/live-slota-run6-$V-20261219}
STG=/home/user/cand27h-isoreset
DRM_SHA=38edc4ef4928b98bb494b6302042fb5e01ea47b46ebf0a770cbb642525f86a2b
PANEL_SHA=04a8d096eff5f333f2749fd9825fe633e6350833bc0ca2807c2bc6b163a098e7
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
sudo -n sh -c "TE_PROBE=1 PANEL_KO=$STG/panel-samsung-s6e3hc3.ko PANEL_ARGS='$PARGS' \
	POST_MODESET=$PWD/Documentation/gs101/tests/run6-steps.sh \
	DRM_ARGS='dsim_dbg=1 te_func=2 dsim_regsnap=1' setsid nohup Documentation/gs101/tests/live-tedefer-run.sh \
	$OUT $STG/gs101-drm.ko >$OUT/run.out 2>&1 </dev/null &"
echo "run 6 ($V) launched: $OUT (wait for RUN-DONE, ~6 min)"
