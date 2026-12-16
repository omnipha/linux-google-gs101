#!/usr/bin/env bash
# Documentation/gs101/tests/build-cand31-final-boot.sh
# Builds cand31-final boot.img + vendor_boot.img for raven (mb010):
#   - Keeps pmos.debug-shell in vendor_cmdline with exact 60s auto-continue
#     (permanent rescue path per Documentation/gs101/boot-rescue-decision.md)
#   - Patches vendor_ramdisk00 init_functions.sh so ext* e2fsck falls back to
#     non-interactive `e2fsck -y` and never blocks on `while ! iskey KEY_LEFTSHIFT KEY_VOLUMEUP`
#   - Embeds freshly built arch/arm64/boot/Image.lz4 and gs101-raven.dtb (dual-FDT region)
#   - Leaves cand30-debug-shell rescue artifacts completely untouched
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
MB010_ROOT="${MB010_ROOT:-/home/gregor/phone-second-life-data/mb010}"
BASE_VENDOR_BOOT="${BASE_VENDOR_BOOT:-${MB010_ROOT}/cand-images/cand30-debug-shell/vendor_boot.img}"
OUT_DIR="${OUT_DIR:-${MB010_ROOT}/cand-images/cand31-final}"
KERNEL_IMG="${KERNEL_IMG:-${REPO_ROOT}/arch/arm64/boot/Image.lz4}"
DTB_IMG="${DTB_IMG:-${REPO_ROOT}/arch/arm64/boot/dts/exynos/google/gs101-raven.dtb}"

for f in "$BASE_VENDOR_BOOT" "$KERNEL_IMG" "$DTB_IMG"; do
    [ -f "$f" ] || { echo "FATAL: missing input: $f" >&2; exit 1; }
done

TMP=$(mktemp -d /tmp/gs101-build-cand31-XXXXXX)
cleanup() {
    sudo rm -rf "$TMP" 2>/dev/null || rm -rf "$TMP" 2>/dev/null || true
}
trap cleanup EXIT

mkdir -p "$OUT_DIR" "$TMP/unpack"

# 1. Unpack baseline vendor_boot to extract vendor_ramdisk00 + base cmdline (preserving pmos.debug-shell)
unpack_bootimg --boot_img "$BASE_VENDOR_BOOT" --out "$TMP/unpack" > "$TMP/unpack/info.txt"
DIRECT_CMDLINE=$(sed -n 's/^vendor command line args: //p' "$TMP/unpack/info.txt")
if ! echo "$DIRECT_CMDLINE" | grep -qw "pmos\.debug-shell"; then
    DIRECT_CMDLINE="${DIRECT_CMDLINE} pmos.debug-shell"
fi

# 2. Extract, patch init_functions.sh, inject BT defer modprobe config, and repack vendor_ramdisk00 under sudo to preserve dev nodes/0:0 perms
BT_DEFER_SRC="${REPO_ROOT}/Documentation/gs101/rootfs/etc/modprobe.d/99-gs101-bt-defer.conf"
BT_AUTOLOAD_SRC="${REPO_ROOT}/Documentation/gs101/rootfs/etc/modules-load.d/bluetooth.conf"
[ -f "$BT_DEFER_SRC" ] || { echo "FATAL: missing $BT_DEFER_SRC" >&2; exit 1; }
[ -f "$BT_AUTOLOAD_SRC" ] || { echo "FATAL: missing $BT_AUTOLOAD_SRC" >&2; exit 1; }
sudo bash -s "$TMP/unpack/vendor_ramdisk00" "$TMP/ramdisk.cpio.lz4" "$BT_DEFER_SRC" "$BT_AUTOLOAD_SRC" <<'ROOT_INITRD'
set -euo pipefail
IN_RAMDISK="$1"
OUT_RAMDISK="$2"
BT_DEFER_SRC="$3"
BT_AUTOLOAD_SRC="$4"
WORK=$(dirname "$OUT_RAMDISK")/rootfs
mkdir -p "$WORK"
lz4 -dc "$IN_RAMDISK" | (cd "$WORK" && if cpio --help 2>&1 | grep -q no-absolute-filenames; then cpio -idm --no-absolute-filenames --quiet; else cpio -idmu; fi)
install -D -o 0 -g 0 -m 0644 "$BT_DEFER_SRC" "$WORK/etc/modprobe.d/99-gs101-bt-defer.conf"
install -D -o 0 -g 0 -m 0644 "$BT_AUTOLOAD_SRC" "$WORK/etc/modules-load.d/bluetooth.conf"

python3 - "$WORK/init_functions.sh" "$WORK/init_functions_2nd.sh" "$WORK/init_2nd.sh" <<'PY'
import sys

def patch_once(path, replacements):
    with open(path, "r", encoding="utf-8") as f:
        src = f.read()
    for name, old, new in replacements:
        assert old in src, f"Expected block '{name}' not found in {path}"
        src = src.replace(old, new, 1)
    with open(path, "w", encoding="utf-8") as f:
        f.write(src)

f_init = sys.argv[1]
f_init_2nd_fn = sys.argv[2]
f_init_2nd = sys.argv[3]

with open(f_init, "r", encoding="utf-8") as f:
    assert "debug_wait_start )) -ge 60" in f.read(), "Expected 60s debug_shell auto-continue not found"

patch_once(f_init, [
    ("mount_subpartitions settle",
     """\t\t\t\tif [ -z "$SUBPARTITION_LOOP" ]; then
\t\t\t\t\techo "WARNING: failed to create loop device for $partition"
\t\t\t\t\tSUBPARTITION_DEV=""
\t\t\t\t\tcontinue
\t\t\t\tfi
\t\t\t\t# Ensure that this was the *correct* subpartition""",
     """\t\t\t\tif [ -z "$SUBPARTITION_LOOP" ]; then
\t\t\t\t\techo "WARNING: failed to create loop device for $partition"
\t\t\t\t\tSUBPARTITION_DEV=""
\t\t\t\t\tcontinue
\t\t\t\tfi
\t\t\t\tcommand -v udevadm >/dev/null 2>&1 && udevadm settle --timeout=2 >/dev/null 2>&1 || true
\t\t\t\tfor _part_wait in 1 2 3 4 5 6 7 8 9 10; do
\t\t\t\t\t[ -b "${SUBPARTITION_LOOP}p2" ] || [ -b "${SUBPARTITION_LOOP}p1" ] && break
\t\t\t\t\tsleep 0.1
\t\t\t\tdone
\t\t\t\t# Ensure that this was the *correct* subpartition"""),
    ("ext* e2fsck -f -y",
     """\t\text*)
\t\t\techo "Auto-repair and check 'ext' filesystem ($partition)"
\t\t\te2fsck -p "$partition"
\t\t\tif [ $? -ge 4 ]; then
\t\t\t\tstatus="fail"
\t\t\tfi
\t\t\t;;""",
     """\t\text*)
\t\t\techo "Auto-repair and check 'ext' filesystem ($partition)"
\t\t\te2fsck -p "$partition"
\t\t\tlocal rc=$?
\t\t\tif [ "$rc" -ge 4 ]; then
\t\t\t\techo "WARNING: e2fsck -p returned $rc for $partition; running non-interactive e2fsck -f -y"
\t\t\t\te2fsck -f -y "$partition"
\t\t\t\trc=$?
\t\t\t\tif [ "$rc" -ge 4 ]; then
\t\t\t\t\tstatus="fail"
\t\t\t\tfi
\t\t\tfi
\t\t\t;;"""),
    ("iskey wait removal",
     """\t\telse
\t\t\tsplash_set_warning "Filesystem needs manual repair (fsck) ($partition)\\nhttps://postmarketos.org/troubleshooting\\n\\nBoot anyways by pressing Volume-Up or Left-Shift..."
\t\t\twhile ! iskey KEY_LEFTSHIFT KEY_VOLUMEUP ; do
\t\t\t\t:
\t\t\tdone
\t\tfi""",
     """\t\telse
\t\t\techo "WARNING: check_filesystem($partition) non-fatal error; continuing unattended boot"
\t\tfi"""),
    ("debug_shell getty cleanup",
     """\tsplash_set_message "Loading"

\tpkill -f buffyboard || true""",
     """\tsplash_set_message "Loading"

\tpkill -f 'getty.*pmos_getty' 2>/dev/null || true
\tpkill -f 'pmos_getty' 2>/dev/null || true
\tpkill -f buffyboard || true"""),
    ("check_keys guard",
     """check_keys() {
\t{
\t\t# If the user is pressing either the left control key or the volume down
\t\t# key then drop to a debug shell.
\t\tif iskey KEY_LEFTCTRL KEY_VOLUMEDOWN; then
\t\t\tbeebzzr -b 2 -d 100 &
\t\t\tdebug_shell
\t\t# If instead they're pressing left shift or volume up, then fail boot
\t\t# and dump logs
\t\telif iskey KEY_LEFTSHIFT KEY_VOLUMEUP; then
\t\t\tfail_halt_boot
\t\tfi

\t\ttouch /tmp/debug_shell_exited
\t} &""",
     """check_keys() {
\tif [ -e /tmp/continue_boot ]; then
\t\ttouch /tmp/debug_shell_exited
\t\treturn
\tfi
\t{
\t\t# If the user is pressing either the left control key or the volume down
\t\t# key before continue_boot, drop to the 60s auto-continue debug shell.
\t\t# Never invoke fail_halt_boot from volume-up bounce after hard reset.
\t\tif iskey KEY_LEFTCTRL KEY_VOLUMEDOWN; then
\t\t\tbeebzzr -b 2 -d 100 &
\t\t\tdebug_shell
\t\tfi

\t\ttouch /tmp/debug_shell_exited
\t} &"""),
    ("fail_halt_boot self-recover",
     """fail_halt_boot() {
\tbeebzzr -b 3 -d 250 &
\texport_logs
\tdebug_shell
\techo "Looping forever"
\twhile true; do
\t\tsleep 1
\tdone
}""",
     """fail_halt_boot() {
\tbeebzzr -b 3 -d 250 &
\texport_logs
\trm -f /tmp/continue_boot
\tdebug_shell
\techo "$LOG_PREFIX fail_halt_boot: self-recovering via reboot after 60s debug shell"
\tsync
\treboot -f
}"""),
])

patch_once(f_init_2nd_fn, [
    ("resize2fs non-fatal",
     '\t\t\tresize2fs "$partition"',
     '\t\t\tresize2fs "$partition" || echo "WARNING: resize2fs($partition) returned $? (continuing)"'),
])

patch_once(f_init_2nd, [
    ("always fsck pmOS_boot before fstab mount",
     """# Mount boot partition into sysroot if needed since some
# old installations don't have a proper /etc/fstab file. See #2800
if [ -z "$(cat /sysroot/etc/fstab | grep -v "#" | tr -d '[:space:]')" ]; then""",
     """# Always fsck pmOS_boot before switch_root (fstab pass 0 skips systemd fsck)
if [ -z "$PMOS_BOOT" ]; then
\twait_boot_partition
fi
find_boot_partition _pmos_boot_dev
if [ -n "$_pmos_boot_dev" ] && [ "$_pmos_boot_dev" != "/sysroot/boot" ] && ! mountpoint -q /boot 2>/dev/null; then
\tcheck_filesystem "$_pmos_boot_dev"
fi

# Mount boot partition into sysroot if needed since some
# old installations don't have a proper /etc/fstab file. See #2800
if [ -z "$(cat /sysroot/etc/fstab | grep -v "#" | tr -d '[:space:]')" ]; then"""),
    ("save pmOS_init.log before switch_root",
     """# shellcheck disable=SC2093
exec switch_root /sysroot "$init\"""",
     """if [ -f /pmOS_init.log ] && [ -d /sysroot/var/log ]; then
\tcp /pmOS_init.log /sysroot/var/log/pmOS_init.log 2>/dev/null || true
\tsync
fi

# shellcheck disable=SC2093
exec switch_root /sysroot "$init\""""),
])
PY

(cd "$WORK" && if cpio --help 2>&1 | grep -q no-absolute-filenames; then find . -print0 | LC_ALL=C sort -z | cpio --null -o -H newc --quiet; else find . | LC_ALL=C sort | cpio -o -H newc; fi) | lz4 -l -9 -c > "$OUT_RAMDISK"
chmod 0644 "$OUT_RAMDISK"
ROOT_INITRD

# 3. Build dual-FDT 4-byte-aligned dtb_region.dtb
python3 - "$DTB_IMG" "$TMP/dtb_region.dtb" <<'PY'
import sys
with open(sys.argv[1], "rb") as f:
    d = f.read()
pad = (-len(d)) & 3
d += b"\x00" * pad
with open(sys.argv[2], "wb") as f:
    f.write(d + d)
PY

: > "$TMP/empty-ramdisk"

# 4. Pack boot.img and vendor_boot.img (v4, exact raven offsets/pagesize)
mkbootimg \
    --header_version 4 \
    --kernel "$KERNEL_IMG" \
    --ramdisk "$TMP/empty-ramdisk" \
    --cmdline '' \
    --out "$OUT_DIR/boot.img"

mkbootimg \
    --header_version 4 \
    --pagesize 0x00000800 \
    --base 0x10000000 \
    --kernel_offset 0x00008000 \
    --ramdisk_offset 0x01000000 \
    --tags_offset 0x00000100 \
    --dtb_offset 0x01f00000 \
    --dtb "$TMP/dtb_region.dtb" \
    --vendor_cmdline "$DIRECT_CMDLINE" \
    --ramdisk_type platform \
    --ramdisk_name "" \
    --vendor_ramdisk_fragment "$TMP/ramdisk.cpio.lz4" \
    --vendor_boot "$OUT_DIR/vendor_boot.img"

chown 1000:1000 "$OUT_DIR/boot.img" "$OUT_DIR/vendor_boot.img" 2>/dev/null || true
chmod 0644 "$OUT_DIR/boot.img" "$OUT_DIR/vendor_boot.img"

# 5. Verify output vendor_boot cmdline and patched ramdisk
mkdir -p "$TMP/verify_vb" "$TMP/verify_rd"
unpack_bootimg --boot_img "$OUT_DIR/vendor_boot.img" --out "$TMP/verify_vb" > "$TMP/verify_vb/info.txt"
VERIFY_CMD=$(sed -n 's/^vendor command line args: //p' "$TMP/verify_vb/info.txt")
if ! echo "$VERIFY_CMD" | grep -qw "pmos\.debug-shell"; then
    echo "FATAL: pmos.debug-shell missing from cand31-final vendor_boot.img" >&2
    exit 1
fi
lz4 -dc "$TMP/verify_vb/vendor_ramdisk00" | (cd "$TMP/verify_rd" && if cpio --help 2>&1 | grep -q no-absolute-filenames; then cpio -idm --no-absolute-filenames --quiet '*init_functions.sh' '*init_functions_2nd.sh' '*init_2nd.sh' 'etc/modprobe.d/99-gs101-bt-defer.conf' 'etc/modules-load.d/bluetooth.conf'; else cpio -idmu '*init_functions.sh' '*init_functions_2nd.sh' '*init_2nd.sh' 'etc/modprobe.d/99-gs101-bt-defer.conf' 'etc/modules-load.d/bluetooth.conf'; fi)
INIT_F=$(find "$TMP/verify_rd" -name init_functions.sh | head -n1)
INIT_2ND=$(find "$TMP/verify_rd" -name init_2nd.sh | head -n1)
[ -f "$INIT_F" ] || { echo "FATAL: init_functions.sh missing in verified ramdisk" >&2; exit 1; }
[ -f "$INIT_2ND" ] || { echo "FATAL: init_2nd.sh missing in verified ramdisk" >&2; exit 1; }
grep -q '^blacklist hci_uart$' "$TMP/verify_rd/etc/modprobe.d/99-gs101-bt-defer.conf" || {
    echo "FATAL: etc/modprobe.d/99-gs101-bt-defer.conf missing blacklist hci_uart in verified ramdisk" >&2
    exit 1
}
if grep -qE '^[[:space:]]*hci_uart([[:space:]]|$)' "$TMP/verify_rd/etc/modules-load.d/bluetooth.conf" 2>/dev/null; then
    echo "FATAL: etc/modules-load.d/bluetooth.conf still autoloads hci_uart in verified ramdisk" >&2
    exit 1
fi
if grep -q "while ! iskey" "$INIT_F"; then
    echo "FATAL: interactive iskey loop still present in vendor_ramdisk00 init_functions.sh" >&2
    exit 1
fi
if grep -q "Looping forever" "$INIT_F"; then
    echo "FATAL: fail_halt_boot infinite loop still present in vendor_ramdisk00 init_functions.sh" >&2
    exit 1
fi
if ! grep -q 'e2fsck -f -y "\$partition"' "$INIT_F"; then
    echo "FATAL: auto e2fsck -f -y fallback missing in vendor_ramdisk00 init_functions.sh" >&2
    exit 1
fi
if ! grep -q 'debug_wait_start )) -ge 60' "$INIT_F"; then
    echo "FATAL: 60s debug_shell auto-continue missing in vendor_ramdisk00 init_functions.sh" >&2
    exit 1
fi
if ! grep -q 'check_filesystem "\$_pmos_boot_dev"' "$INIT_2ND"; then
    echo "FATAL: pre-mount pmOS_boot check_filesystem missing in vendor_ramdisk00 init_2nd.sh" >&2
    exit 1
fi

(cd "$OUT_DIR" && sha256sum boot.img vendor_boot.img > SHA256SUMS)
echo "Built cand31-final images (with 60s auto-continue pmos.debug-shell) in $OUT_DIR"
cat "$OUT_DIR/SHA256SUMS"
echo "vendor_cmdline: $VERIFY_CMD"
