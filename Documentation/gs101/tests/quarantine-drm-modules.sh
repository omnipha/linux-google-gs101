#!/usr/bin/env bash
# Documentation/gs101/tests/quarantine-drm-modules.sh
# #27 boot-safety gate: move gs101_drm, panel_samsung_s6e3hc3 and
# phy_gs101_mipi_dsim out of the depmod search path so no alias, no module name
# and no dependency edge can resolve to them at boot. They stay on disk in
#   /usr/local/lib/gs101-drm-staging/<kver>/
# (outside /lib/modules/<kver>: kmod depmod indexes the whole tree below it, a
# subdirectory there is NOT enough) and can only be loaded by an explicit
# `insmod <path>` (live bring-up step).
#
# Usage: sudo quarantine-drm-modules.sh [--check] [KVER]
#   --check   print what would happen and verify the current state, change nothing
set -euo pipefail

CHECK=0
if [ "${1:-}" = "--check" ]; then CHECK=1; shift; fi
KVER="${1:-7.3.0-rc6-gs101}"
MODROOT="${MODROOT:-/lib/modules/${KVER}}"
STAGE="${STAGE:-/usr/local/lib/gs101-drm-staging/${KVER}}"
OLD_STAGE="${MODROOT}/gs101-drm-staging"
MODS=(
  "kernel/drivers/gpu/drm/gs101/gs101-drm"
  "kernel/drivers/gpu/drm/panel/panel-samsung-s6e3hc3"
  "kernel/drivers/phy/samsung/phy-gs101-mipi-dsim"
)
NAMES=(gs101_drm panel_samsung_s6e3hc3 phy_gs101_mipi_dsim)

[ -d "$MODROOT" ] || { echo "FATAL: $MODROOT missing" >&2; exit 1; }

if [ "$CHECK" = 0 ]; then
  mkdir -p "$STAGE"
  if [ -d "$OLD_STAGE" ]; then
    echo "move leftovers $OLD_STAGE/* -> $STAGE/"
    mv -f "$OLD_STAGE"/* "$STAGE/" && rmdir "$OLD_STAGE"
  fi
  for m in "${MODS[@]}"; do
    for ext in ko.zst ko; do
      src="${MODROOT}/${m}.${ext}"
      if [ -f "$src" ]; then
        echo "move $src -> $STAGE/"
        mv -f "$src" "$STAGE/"
      fi
    done
  done
  depmod -a "$KVER"
fi

rc=0
for n in "${NAMES[@]}"; do
  if grep -q -E "(^|/)${n//_/[-_]}\.ko" "${MODROOT}/modules.dep" 2>/dev/null; then
    echo "FAIL: $n still present in modules.dep"; rc=1
  fi
  if grep -q -E "[[:space:]]${n}\$" "${MODROOT}/modules.alias" 2>/dev/null; then
    echo "FAIL: $n still has an alias entry"; rc=1
  fi
done
ls -l "$STAGE" 2>/dev/null || echo "NOTE: $STAGE does not exist yet (run without --check)"
[ "$rc" = 0 ] && echo "OK: none of ${NAMES[*]} is resolvable by modprobe/udev"
exit "$rc"
