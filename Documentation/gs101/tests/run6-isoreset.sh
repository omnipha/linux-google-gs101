#!/bin/sh
# SPDX-License-Identifier: GPL-2.0
# Documentation/gs101/tests/run6-isoreset.sh - issue #27 run 6: isolate the panel reset.
#
# Usage (as user with sudo -n, from the repo root, after a reboot into a clean slot_a):
#   Documentation/gs101/tests/run6-isoreset.sh noreset|noinit|delay120|pwrcycle|longpulse|presleep|blsfr|sfrorder [OUTDIR]
#
# Run 4 (bootloader panel kept: no reset, no init) was the only run with TE; run 5 (our
# reset + our init, all DCS in LP) killed it. Run 6 splits the two, one variant per boot
# (the display modules cannot be unloaded; rollback = reboot):
#   noreset (6a): panel init_lpm=1 tear_on_late=1 no_reset=1 - full init in LP, no reset.
#   noinit      : panel init_lpm=1 no_init=1 - reset in prepare, then no DCS at all.
#   delay120 (6b): panel handoff=0 init_lpm=1 tear_on_late=1 post_reset_ms=120 - run 5
#                 exactly (our reset + full LP init), but 120 ms instead of 10 ms between
#                 reset release and the first DCS.
# 6b (delay120) ran 11:13-11:18 (commit bddcc4381, cand27i): TE still 0 after the modeset.
# Minimal matrix, one boot each, cand27j panel (adds pwr_cycle_ms, reset_low_ms,
# pre_sleep_out_ms; defaults unchanged), all as run 5 (handoff=0 init_lpm=1 tear_on_late=1):
#   pwrcycle (6c):  pwr_cycle_ms=200 post_reset_ms=120 - vci/vddd off 200 ms before the reset.
#   longpulse (6d): reset_low_ms=50 post_reset_ms=120 - reset held low 50 ms instead of 5.
#   presleep (6e):  post_reset_ms=10 pre_sleep_out_ms=120 - the 120 ms moved to just
#                   before sleep out (PPS 10 ms after reset release, as run 5).
# 6c/6d/6e all returned 0 TE (commits f040f28a6, c43f54ccf, 8ee481835).
# cand27k-blsfr (panel unchanged vs cand27j, gs101-drm adds opt-in dsim_bl_sfr bitmask):
#   blsfr (6f):     handoff=0 init_lpm=0 tear_on_late=1 post_reset_ms=10 (HS, as run 3)
#                   with dsim_bl_sfr=0xf (align EOTP_EN, SFR_CTRL, UNDERRUN_CTRL,
#                   CMD_TE_CTRL0/1 to bootloader).
# cand27l-sfrorder (gs101-drm unchanged vs cand27j, panel adds opt-in dsc_en_first):
#   sfrorder (6g):  handoff=0 init_lpm=0 tear_on_late=1 post_reset_ms=10 dsc_en_first=1
#                   (HS, vanilla DSIM SFRs, send 0x9d 0x01 before PPS instead of after).
# cand27m-eedisable (gs101-drm unchanged vs cand27j, panel adds opt-in stock_ee_disable):
#   eedisable (7):  handoff=0 init_lpm=1 tear_on_late=1 post_reset_ms=10 stock_ee_disable=1
#                   (LP, vanilla DSIM SFRs, single variable vs run 5: stock early_exit_disable
#                   block 0xB9 0x00 + 0xBD sub-pages before 0xBD 0x21 / 0x60 / 0xF7).
# cand27n-tearnoparam (gs101-drm unchanged vs cand27j, panel adds opt-in tear_on_noparam):
#   tearnoparam (7b): handoff=0 init_lpm=1 tear_on_late=1 post_reset_ms=10 tear_on_noparam=1
#                     (LP, vanilla DSIM SFRs, stock_ee_disable=0, dsc_en_first=0, single
#                     variable vs run 5: 1-byte DCS SET_TEAR_ON 0x05 {0x35} matching stock
#                     s6e3hc3 line 694 instead of 0x15 {0x35, 0x00}).
# 6a (noreset) ran 10:52-10:57 with the cand27h panel 04a8d096... (commit 7b1855727): TE
# survived our init, a later reset killed it. Its stage 2 (LP sleep out after reset_probe)
# was blocked by DSIM CMD_LOCK once TE stopped, so noinit's dcs_probe stage would be
# blocked the same way: noinit is kept but superseded by delay120, which resets and inits
# in prepare() before the DECON starts (no CMD_LOCK possible yet).
# Since cand27i the panel defaults are handoff=1 init_lpm=1 tear_on_late=1; every variant
# passes its parameters explicitly.
# Both with gs101-drm dsim_dbg=1 te_func=2 dsim_regsnap=1 (as run 5), TE_PROBE=1 (3 s gpiomon
# gpp0-3 before the first module load and after the modeset) and run6-steps.sh as the
# post-modeset stage. Checks the clean state (no display modules, kernel #39+, CmaTotal
# 98304 kB, active slot _a, slot_b bootable), verifies the staged cand27i module hashes,
# arms wdt-harness.py and starts live-tedefer-run.sh detached. Results land in OUTDIR.
set -eu
V=${1:-}
DRM_ARGS='dsim_dbg=1 te_func=2 dsim_regsnap=1'
case "$V" in
noreset) PARGS='init_lpm=1 tear_on_late=1 no_reset=1' ;;
noinit) PARGS='handoff=0 init_lpm=1 no_init=1' ;;
delay120) PARGS='handoff=0 init_lpm=1 tear_on_late=1 post_reset_ms=120' ;;
pwrcycle) PARGS='handoff=0 init_lpm=1 tear_on_late=1 pwr_cycle_ms=200 post_reset_ms=120' ;;
longpulse) PARGS='handoff=0 init_lpm=1 tear_on_late=1 reset_low_ms=50 post_reset_ms=120' ;;
presleep) PARGS='handoff=0 init_lpm=1 tear_on_late=1 post_reset_ms=10 pre_sleep_out_ms=120' ;;
blsfr)
	PARGS='handoff=0 init_lpm=0 tear_on_late=1 post_reset_ms=10'
	DRM_ARGS='dsim_dbg=1 te_func=2 dsim_regsnap=1 dsim_bl_sfr=0xf' ;;
sfrorder) PARGS='handoff=0 init_lpm=0 tear_on_late=1 post_reset_ms=10 dsc_en_first=1' ;;
eedisable) PARGS='handoff=0 init_lpm=1 tear_on_late=1 post_reset_ms=10 stock_ee_disable=1' ;;
tearnoparam) PARGS='handoff=0 init_lpm=1 tear_on_late=1 post_reset_ms=10 tear_on_noparam=1' ;;
*) echo "usage: $0 noreset|noinit|delay120|pwrcycle|longpulse|presleep|blsfr|sfrorder|eedisable|tearnoparam [OUTDIR]" >&2; exit 1 ;;
esac
OUT=${2:-/home/user/wdt-proof/live-slota-run6-$V-20261219}
STG=/home/user/cand27i-postreset
PANEL_SHA=eb64c6c778776f292ef620e9f82f2ce3b5de5c184d4122ecfdfb95096f1c830d
DRM_SHA=38edc4ef4928b98bb494b6302042fb5e01ea47b46ebf0a770cbb642525f86a2b
case "$V" in
pwrcycle|longpulse|presleep)
	STG=/home/user/cand27j-matrix
	PANEL_SHA=21fab3484f48c75884c7ebd5489eff27463dafb69ac9745c4be3fda36b2228f2 ;;
blsfr)
	STG=/home/user/cand27k-blsfr
	PANEL_SHA=21fab3484f48c75884c7ebd5489eff27463dafb69ac9745c4be3fda36b2228f2
	DRM_SHA=930330d88c7900f2afb91c1eafda7da44db13b7fd160411cc7e2eef3a9140369 ;;
sfrorder)
	STG=/home/user/cand27l-sfrorder
	PANEL_SHA=435f47da455d07f5e99a0b12f2281f655d7dfde5d96649e4f46f941c678e94d1 ;;
eedisable)
	STG=/home/user/cand27m-eedisable
	PANEL_SHA=821c2b768326e42c5daf78f3af99be195879073be9f61e8031788a137ee0c74c ;;
tearnoparam)
	STG=/home/user/cand27n-tearnoparam
	PANEL_SHA=a95bafb9c82e8a76271c1d21a9728bfd837624b60653d824f0262bc56a9c22c5 ;;
esac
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
	DRM_ARGS='$DRM_ARGS' setsid nohup Documentation/gs101/tests/live-tedefer-run.sh \
	$OUT $STG/gs101-drm.ko >$OUT/run.out 2>&1 </dev/null &"
echo "run 6 ($V) launched: $OUT (wait for RUN-DONE, ~6 min)"
