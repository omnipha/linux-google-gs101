#!/usr/bin/env bash
# Documentation/gs101/tests/build-cand27b-boot.sh
# Builds boot.img + vendor_boot.img for the #27 slot_a retry ("cand27b").
#
# Unlike build-cand31-final-boot.sh this does NOT re-apply the init_functions
# patches (they are already present in the known-good vendor_boot_b ramdisk).
# It only:
#   - takes the ramdisk + cmdline of a known-good vendor_boot dump (BASE_VENDOR_BOOT,
#     normally the backup of vendor_boot_b),
#   - adds etc/modprobe.d/99-gs101-drm-defer.conf (blacklist + install /bin/false),
#   - optionally appends EXTRA_CMDLINE (e.g. hardware watchdog arming),
#   - embeds the freshly built Image.lz4 and gs101-raven.dtb (dual FDT region),
#   - verifies pmos.debug-shell + 60 s auto-continue + no pmos_hold_boot.
# No device access. Writes only OUT_DIR.
#
# Env: BASE_VENDOR_BOOT (required), KERNEL_IMG, DTB_IMG, OUT_DIR, EXTRA_CMDLINE
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
BASE_VENDOR_BOOT="${BASE_VENDOR_BOOT:?set BASE_VENDOR_BOOT to a known-good vendor_boot image}"
BUILD_DIR="${BUILD_DIR:-/home/user/gs101-build-cand27b}"
KERNEL_IMG="${KERNEL_IMG:-${BUILD_DIR}/arch/arm64/boot/Image.lz4}"
DTB_IMG="${DTB_IMG:-${BUILD_DIR}/arch/arm64/boot/dts/exynos/google/gs101-raven.dtb}"
OUT_DIR="${OUT_DIR:-/home/user/cand27b-images}"
EXTRA_CMDLINE="${EXTRA_CMDLINE:-}"
DRM_DEFER_SRC="${REPO_ROOT}/Documentation/gs101/rootfs/etc/modprobe.d/99-gs101-drm-defer.conf"

for f in "$BASE_VENDOR_BOOT" "$KERNEL_IMG" "$DTB_IMG" "$DRM_DEFER_SRC"; do
    [ -f "$f" ] || { echo "FATAL: missing input: $f" >&2; exit 1; }
done

TMP=$(mktemp -d /home/user/.cand27b-build-XXXXXX)
cleanup() { sudo rm -rf "$TMP" 2>/dev/null || rm -rf "$TMP" 2>/dev/null || true; }
trap cleanup EXIT
mkdir -p "$OUT_DIR" "$TMP/unpack"

unpack_bootimg --boot_img "$BASE_VENDOR_BOOT" --out "$TMP/unpack" > "$TMP/unpack/info.txt"
CMDLINE=$(sed -n 's/^vendor command line args: //p' "$TMP/unpack/info.txt")
echo "$CMDLINE" | grep -qw 'pmos\.debug-shell' || CMDLINE="${CMDLINE} pmos.debug-shell"
if echo "$CMDLINE" | grep -qw 'pmos_hold_boot'; then
    echo "FATAL: base cmdline contains pmos_hold_boot" >&2; exit 1
fi
[ -n "$EXTRA_CMDLINE" ] && CMDLINE="${CMDLINE} ${EXTRA_CMDLINE}"

sudo bash -s "$TMP/unpack/vendor_ramdisk00" "$TMP/ramdisk.cpio.lz4" "$DRM_DEFER_SRC" <<'ROOT_INITRD'
set -euo pipefail
IN="$1"; OUT="$2"; CONF="$3"
WORK="$(dirname "$OUT")/rootfs"
mkdir -p "$WORK"
lz4 -dc "$IN" | (cd "$WORK" && cpio -idm --quiet)
install -D -o 0 -g 0 -m 0644 "$CONF" "$WORK/etc/modprobe.d/99-gs101-drm-defer.conf"
(cd "$WORK" && find . | sort | cpio -o -H newc --owner=0:0 --quiet) | lz4 -l -9 -c > "$OUT"
chown "${SUDO_UID:-0}:${SUDO_GID:-0}" "$OUT"
chmod 0644 "$OUT"
ROOT_INITRD

python3 - "$DTB_IMG" "$TMP/dtb_region.dtb" <<'PY'
import sys
d = open(sys.argv[1], "rb").read()
d += b"\x00" * ((-len(d)) & 3)
open(sys.argv[2], "wb").write(d + d)
PY
: > "$TMP/empty-ramdisk"

mkbootimg --header_version 4 --kernel "$KERNEL_IMG" --ramdisk "$TMP/empty-ramdisk" \
    --cmdline '' --out "$OUT_DIR/boot.img"
mkbootimg --header_version 4 --pagesize 0x00000800 --base 0x10000000 \
    --kernel_offset 0x00008000 --ramdisk_offset 0x01000000 --tags_offset 0x00000100 \
    --dtb_offset 0x01f00000 --dtb "$TMP/dtb_region.dtb" \
    --vendor_cmdline "$CMDLINE" --ramdisk_type platform --ramdisk_name "" \
    --vendor_ramdisk_fragment "$TMP/ramdisk.cpio.lz4" --vendor_boot "$OUT_DIR/vendor_boot.img"
chmod 0644 "$OUT_DIR/boot.img" "$OUT_DIR/vendor_boot.img"

# Verify
mkdir -p "$TMP/v" "$TMP/vrd"
unpack_bootimg --boot_img "$OUT_DIR/vendor_boot.img" --out "$TMP/v" > "$TMP/v/info.txt"
VC=$(sed -n 's/^vendor command line args: //p' "$TMP/v/info.txt")
echo "$VC" | grep -qw 'pmos\.debug-shell' || { echo "FATAL: pmos.debug-shell missing" >&2; exit 1; }
echo "$VC" | grep -qw 'pmos_hold_boot' && { echo "FATAL: pmos_hold_boot present" >&2; exit 1; }
lz4 -dc "$TMP/v/vendor_ramdisk00" | (cd "$TMP/vrd" && cpio -idm --quiet 2>/dev/null || true)
grep -q 'debug_wait_start )) -ge 60' "$TMP/vrd/init_functions.sh" || { echo "FATAL: 60 s auto-continue missing" >&2; exit 1; }
grep -q '^install gs101_drm /bin/false$' "$TMP/vrd/etc/modprobe.d/99-gs101-drm-defer.conf" || { echo "FATAL: drm install-block missing" >&2; exit 1; }
grep -q 'while ! iskey' "$TMP/vrd/init_functions.sh" && { echo "FATAL: iskey loop present" >&2; exit 1; }
grep -q 'Looping forever' "$TMP/vrd/init_functions.sh" && { echo "FATAL: fail_halt_boot loop present" >&2; exit 1; }
cmp "$TMP/v/dtb" <(cat "$TMP/dtb_region.dtb") || { echo "FATAL: dtb region mismatch" >&2; exit 1; }

(cd "$OUT_DIR" && sha256sum boot.img vendor_boot.img > SHA256SUMS && cat SHA256SUMS)
echo "vendor_cmdline: $VC"
