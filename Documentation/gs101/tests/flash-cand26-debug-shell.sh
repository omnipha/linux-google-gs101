#!/usr/bin/env bash
# Documentation/gs101/tests/flash-cand26-debug-shell.sh
# Diagnostic & recovery flash script for cand26-debug-shell (STEER 85).
# Identical kernel (#17), DTB (cand23/cand26), and vendor_ramdisk00 (e8198d3b...)
# as cand26, with a single cmdline token added: `pmos.debug-shell`.
#
# Target (ONLY boot_a + vendor_boot_a):
#   - boot_a:        cand26-debug-shell/boot.img        (4c172f54ef5280c3bd63337613fd909f6695ab1d2c777f9913e658f05ca3fcf9)
#   - vendor_boot_a: cand26-debug-shell/vendor_boot.img (c0fca4c2ca3df4059c1f864387979222850dbbcb9037ed810f0768e097dc2996)
# Rollback reference:
#   - boot_a:        cand14-boot-rollback.img           (84323d06a8df3b2cdcc9e05ccba802951e123d4cf2bc28ba781358f69020de36)
#   - vendor_boot_a: cand18-vendor_boot-rollback.img    (8a6840fbbc2035862a46123f5b25539d1085903a16d38a8904bb2966142ac818)
#
# Modes:
#   --check / -c / --dry-run : Fully offline validation of SHA256 gates, unit guard, and command sequence.
#   (default)                : Live single-shot fastboot flash (requires operator-authorized fastboot window).
#
# Safety Invariants:
#   - NEVER writes bootloader, modem, efs, persist, vbmeta, AVB, super, or relock/unlock.
#   - Strictly SHA256-gated on target and rollback artifacts before any fastboot I/O.
#   - Aborts (rc=3) if cand14-rollback.service is active (no concurrent flashers).
#   - Single-shot fastboot poll (max 30s); no automated retry loops.
set -u

MB010_ROOT="/home/gregor/phone-second-life-data/mb010"

CHECK_MODE=0
for arg in "$@"; do
    if [ "$arg" = "--check" ] || [ "$arg" = "-c" ] || [ "$arg" = "--dry-run" ]; then
        CHECK_MODE=1
    fi
done

RESULT_DIR="${RESULT_DIR:-${MB010_ROOT}/flash-scripts}"
mkdir -p "${RESULT_DIR}"

TS=$(date +%Y%m%d-%H%M%S)
LOG="${RESULT_DIR}/flash-cand26-debug-shell-${TS}.log"
RESULT_JSON="${RESULT_DIR}/flash-cand26-debug-shell-${TS}.json"

BOOT_IMG="${BOOT_IMG:-${MB010_ROOT}/cand-images/cand26-debug-shell/boot.img}"
VENDOR_BOOT_IMG="${VENDOR_BOOT_IMG:-${MB010_ROOT}/cand-images/cand26-debug-shell/vendor_boot.img}"
ROLLBACK_BOOT="${ROLLBACK_BOOT:-${MB010_ROOT}/cand-images/cand14-boot-rollback.img}"
ROLLBACK_VENDOR="${ROLLBACK_VENDOR:-${MB010_ROOT}/cand-images/cand18-vendor_boot-rollback.img}"

EXPECT_BOOT="4c172f54ef5280c3bd63337613fd909f6695ab1d2c777f9913e658f05ca3fcf9"
EXPECT_VENDOR="c0fca4c2ca3df4059c1f864387979222850dbbcb9037ed810f0768e097dc2996"
EXPECT_ROLLBACK_BOOT="84323d06a8df3b2cdcc9e05ccba802951e123d4cf2bc28ba781358f69020de36"
EXPECT_ROLLBACK_VENDOR="8a6840fbbc2035862a46123f5b25539d1085903a16d38a8904bb2966142ac818"

TARGET_IP="${TARGET_IP:-172.16.42.1}"

exec > >(tee -a "$LOG") 2>&1

echo "=== FLASH cand26-debug-shell start at $(date -Iseconds) (check_mode=${CHECK_MODE}) ==="

# Active concurrency guard against supervisor rollback unit
if systemctl --user is-active cand14-rollback.service >/dev/null 2>&1; then
    echo "FATAL: cand14-rollback.service is active! Multiple flash writers forbidden."
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 3, "target": "boot_a+vendor_boot_a", "error": "cand14-rollback.service active"}
EOF
    exit 3
fi

# 1. SHA256 Gate: cand26-debug-shell boot.img
ACT_BOOT=$(sha256sum "$BOOT_IMG" 2>/dev/null | awk '{print $1}')
if [ "$ACT_BOOT" != "$EXPECT_BOOT" ]; then
    echo "FATAL: boot.img hash mismatch: '$ACT_BOOT' != '$EXPECT_BOOT'"
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 1, "target": "boot_a+vendor_boot_a", "error": "boot sha256 mismatch", "actual_hash": "$ACT_BOOT"}
EOF
    exit 1
fi

# 2. SHA256 Gate: cand26-debug-shell vendor_boot.img
ACT_VENDOR=$(sha256sum "$VENDOR_BOOT_IMG" 2>/dev/null | awk '{print $1}')
if [ "$ACT_VENDOR" != "$EXPECT_VENDOR" ]; then
    echo "FATAL: vendor_boot.img hash mismatch: '$ACT_VENDOR' != '$EXPECT_VENDOR'"
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 1, "target": "boot_a+vendor_boot_a", "error": "vendor_boot sha256 mismatch", "actual_hash": "$ACT_VENDOR"}
EOF
    exit 1
fi

# 3. SHA256 Gate: Rollback cand14 boot.img
ACT_ROLLBACK_BOOT=$(sha256sum "$ROLLBACK_BOOT" 2>/dev/null | awk '{print $1}')
if [ "$ACT_ROLLBACK_BOOT" != "$EXPECT_ROLLBACK_BOOT" ]; then
    echo "FATAL: rollback cand14 boot.img hash mismatch: '$ACT_ROLLBACK_BOOT' != '$EXPECT_ROLLBACK_BOOT'"
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 1, "target": "boot_a+vendor_boot_a", "error": "rollback boot sha256 mismatch", "actual_hash": "$ACT_ROLLBACK_BOOT"}
EOF
    exit 1
fi

# 4. SHA256 Gate: Rollback cand18 vendor_boot.img
ACT_ROLLBACK_VENDOR=$(sha256sum "$ROLLBACK_VENDOR" 2>/dev/null | awk '{print $1}')
if [ "$ACT_ROLLBACK_VENDOR" != "$EXPECT_ROLLBACK_VENDOR" ]; then
    echo "FATAL: rollback cand18 vendor_boot.img hash mismatch: '$ACT_ROLLBACK_VENDOR' != '$EXPECT_ROLLBACK_VENDOR'"
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 1, "target": "boot_a+vendor_boot_a", "error": "rollback vendor_boot sha256 mismatch", "actual_hash": "$ACT_ROLLBACK_VENDOR"}
EOF
    exit 1
fi

echo "--- hashes verified ---"
echo "target boot:      $ACT_BOOT  $BOOT_IMG"
echo "target vendor:    $ACT_VENDOR  $VENDOR_BOOT_IMG"
echo "rollback boot:    $ACT_ROLLBACK_BOOT  $ROLLBACK_BOOT"
echo "rollback vendor:  $ACT_ROLLBACK_VENDOR  $ROLLBACK_VENDOR"

if [ "$CHECK_MODE" -eq 1 ]; then
    echo "--- CHECK MODE ONLY: Zero device I/O performed ---"
    echo "Target flash commands that would be executed:"
    echo "  fastboot set_active a"
    echo "  fastboot flash boot_a $BOOT_IMG"
    echo "  fastboot flash vendor_boot_a $VENDOR_BOOT_IMG"
    echo "  fastboot reboot"
    echo "  (wait up to 60s for initramfs debug-shell TCP/23 at ${TARGET_IP}:23 or /dev/ttyACM0)"
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 0, "mode": "check_only", "target": "boot_a+vendor_boot_a", "status": "gates_and_sequence_verified"}
EOF
    echo "=== FLASH cand26-debug-shell check complete rc=0 at $(date -Iseconds) ==="
    exit 0
fi

echo "Polling for fastboot device (single shot, max 30s)..."
DEV=""
for i in $(seq 1 30); do
    DEV=$(fastboot devices 2>/dev/null | head -n1 || true)
    if [ -n "$DEV" ]; then
        echo "Found fastboot device."
        break
    fi
    sleep 1
done

if [ -z "$DEV" ]; then
    echo "FATAL: No fastboot device detected within 30s."
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 2, "target": "boot_a+vendor_boot_a", "error": "no fastboot device"}
EOF
    exit 2
fi

echo "--- set_active a ---"
fastboot set_active a || true

echo "--- flash boot_a = cand26-debug-shell ---"
if ! fastboot flash boot_a "$BOOT_IMG"; then
    echo "FATAL: fastboot flash boot_a failed!"
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 5, "target": "boot_a+vendor_boot_a", "error": "flash boot_a failed"}
EOF
    exit 5
fi

echo "--- flash vendor_boot_a = cand26-debug-shell ---"
if ! fastboot flash vendor_boot_a "$VENDOR_BOOT_IMG"; then
    echo "FATAL: fastboot flash vendor_boot_a failed!"
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 6, "target": "boot_a+vendor_boot_a", "error": "flash vendor_boot_a failed"}
EOF
    exit 6
fi

echo "--- reboot ---"
fastboot reboot || true

echo "--- post-flash 60s debug-shell availability check (${TARGET_IP}:23) ---"
READY=0
for i in $(seq 1 30); do
    if nc -z -w 2 "$TARGET_IP" 23 >/dev/null 2>&1; then
        READY=1
        echo "PASS: initramfs debug-shell TCP/23 reachable at ${TARGET_IP}:23."
        break
    fi
    sleep 2
done

if [ "$READY" -eq 1 ]; then
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 0, "target": "boot_a+vendor_boot_a", "status": "debug_shell_tcp23_ready"}
EOF
    echo "=== FLASH cand26-debug-shell complete rc=0 at $(date -Iseconds) ==="
    exit 0
fi

echo "WARNING: TCP/23 did not open within 60s; check /dev/ttyACM0 and host dmesg."
echo "MANUAL ROLLBACK REFERENCE:"
echo "  fastboot set_active a"
echo "  fastboot flash boot_a \"$ROLLBACK_BOOT\""
echo "  fastboot flash vendor_boot_a \"$ROLLBACK_VENDOR\""
echo "  fastboot reboot"
cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 4, "target": "boot_a+vendor_boot_a", "status": "flashed_rebooted_debug_shell_timeout"}
EOF
exit 4
