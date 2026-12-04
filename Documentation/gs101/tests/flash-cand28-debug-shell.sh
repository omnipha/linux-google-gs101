#!/usr/bin/env bash
# Documentation/gs101/tests/flash-cand28-debug-shell.sh
# Guarded flash script for cand28-debug-shell (Issue #15).
# Identical kernel (#17), DTB (cand23/cand26), and vendor_cmdline (`pmos.debug-shell`)
# as cand26-debug-shell, updating ONLY vendor_boot_a ramdisk initramfs scripts so
# pmos_continue_boot cleanly unmounts /sysroot and skips fsck keywait if /tmp/continue_boot exists.
#
# Target (ONLY boot_a + vendor_boot_a):
#   - boot_a:        cand28-debug-shell/boot.img        (4c172f54ef5280c3bd63337613fd909f6695ab1d2c777f9913e658f05ca3fcf9)
#   - vendor_boot_a: cand28-debug-shell/vendor_boot.img (ea14e7dd6f93ee5892b8ffb3b22e691ddf3db97969ee61172382027999b026b4)
# Rollback reference:
#   - boot_a:        cand14-boot-rollback.img           (84323d06a8df3b2cdcc9e05ccba802951e123d4cf2bc28ba781358f69020de36)
#   - vendor_boot_a: cand18-vendor_boot-rollback.img    (8a6840fbbc2035862a46123f5b25539d1085903a16d38a8904bb2966142ac818)
#
# Safety Invariants:
#   - NEVER runs fastboot set_active, erase, oem lock/unlock, or writes any partition other than boot_a and vendor_boot_a.
#   - Enforces fastboot getvar product=raven and serialno SHA256 identity gate before any flash.
#   - Strictly SHA256-gated on target and rollback artifacts before any fastboot I/O.
#   - Aborts (rc=3) if cand14-rollback.service is active.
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
LOG="${RESULT_DIR}/flash-cand28-debug-shell-${TS}.log"
RESULT_JSON="${RESULT_DIR}/flash-cand28-debug-shell-${TS}.json"

CAND28_DIR="${CAND28_DIR:-${MB010_ROOT}/cand-images/cand28-debug-shell}"
BOOT_IMG="${BOOT_IMG:-${CAND28_DIR}/boot.img}"
VENDOR_BOOT_IMG="${VENDOR_BOOT_IMG:-${CAND28_DIR}/vendor_boot.img}"
ROLLBACK_BOOT="${ROLLBACK_BOOT:-${MB010_ROOT}/cand-images/cand14-boot-rollback.img}"
ROLLBACK_VENDOR="${ROLLBACK_VENDOR:-${MB010_ROOT}/cand-images/cand18-vendor_boot-rollback.img}"

EXPECT_BOOT="4c172f54ef5280c3bd63337613fd909f6695ab1d2c777f9913e658f05ca3fcf9"
EXPECT_VENDOR="ea14e7dd6f93ee5892b8ffb3b22e691ddf3db97969ee61172382027999b026b4"
EXPECT_ROLLBACK_BOOT="84323d06a8df3b2cdcc9e05ccba802951e123d4cf2bc28ba781358f69020de36"
EXPECT_ROLLBACK_VENDOR="8a6840fbbc2035862a46123f5b25539d1085903a16d38a8904bb2966142ac818"
EXPECT_PRODUCT="raven"
EXPECT_SERIAL_SHA256="8e9a5ee954b6824e99f551ff1d0283c1be7e0974f97ead2a6d21652356695020"

TARGET_IP="${TARGET_IP:-172.16.42.1}"

exec > >(tee -a "$LOG") 2>&1

echo "=== FLASH cand28-debug-shell start at $(date -Iseconds) (check_mode=${CHECK_MODE}) ==="

if systemctl --user is-active cand14-rollback.service >/dev/null 2>&1; then
    echo "FATAL: cand14-rollback.service is active! Multiple flash writers forbidden."
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 3, "target": "boot_a+vendor_boot_a", "error": "cand14-rollback.service active"}
EOF
    exit 3
fi

CONCURRENT_FLASH=$(ps -eo pid=,ppid=,args= | awk -v self="$$" -v parent="$PPID" '
    $1 == self || $1 == parent || $2 == self { next }
    /bash -c|awk |grep / { next }
    /(flash-cand|cand14-rollback|rearm-cand14|rollback-cand14|[[:space:]\/]fastboot([[:space:]]|$))/ { print }
' || true)
if [ -n "$CONCURRENT_FLASH" ]; then
    echo "FATAL: Concurrent flash/cand process detected! Aborting."
    echo "$CONCURRENT_FLASH"
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 3, "target": "boot_a+vendor_boot_a", "error": "concurrent flash process active"}
EOF
    exit 3
fi

ACT_BOOT=$(sha256sum "$BOOT_IMG" 2>/dev/null | awk '{print $1}')
if [ "$ACT_BOOT" != "$EXPECT_BOOT" ]; then
    echo "FATAL: boot.img hash mismatch: '$ACT_BOOT' != '$EXPECT_BOOT'"
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 1, "target": "boot_a+vendor_boot_a", "error": "boot sha256 mismatch", "actual_hash": "$ACT_BOOT"}
EOF
    exit 1
fi

ACT_VENDOR=$(sha256sum "$VENDOR_BOOT_IMG" 2>/dev/null | awk '{print $1}')
if [ "$ACT_VENDOR" != "$EXPECT_VENDOR" ]; then
    echo "FATAL: vendor_boot.img hash mismatch: '$ACT_VENDOR' != '$EXPECT_VENDOR'"
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 1, "target": "boot_a+vendor_boot_a", "error": "vendor_boot sha256 mismatch", "actual_hash": "$ACT_VENDOR"}
EOF
    exit 1
fi

if ! (cd "$CAND28_DIR" && sha256sum -c SHA256SUMS); then
    echo "FATAL: cand28-debug-shell/SHA256SUMS verification failed!"
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 1, "target": "boot_a+vendor_boot_a", "error": "SHA256SUMS check failed"}
EOF
    exit 1
fi

ACT_ROLLBACK_BOOT=$(sha256sum "$ROLLBACK_BOOT" 2>/dev/null | awk '{print $1}')
if [ "$ACT_ROLLBACK_BOOT" != "$EXPECT_ROLLBACK_BOOT" ]; then
    echo "FATAL: rollback cand14 boot.img hash mismatch: '$ACT_ROLLBACK_BOOT' != '$EXPECT_ROLLBACK_BOOT'"
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 1, "target": "boot_a+vendor_boot_a", "error": "rollback boot sha256 mismatch", "actual_hash": "$ACT_ROLLBACK_BOOT"}
EOF
    exit 1
fi

ACT_ROLLBACK_VENDOR=$(sha256sum "$ROLLBACK_VENDOR" 2>/dev/null | awk '{print $1}')
if [ "$ACT_ROLLBACK_VENDOR" != "$EXPECT_ROLLBACK_VENDOR" ]; then
    echo "FATAL: rollback cand18 vendor_boot.img hash mismatch: '$ACT_ROLLBACK_VENDOR' != '$EXPECT_ROLLBACK_VENDOR'"
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 1, "target": "boot_a+vendor_boot_a", "error": "rollback vendor_boot sha256 mismatch", "actual_hash": "$ACT_ROLLBACK_VENDOR"}
EOF
    exit 1
fi

if ! (cd "${MB010_ROOT}/cand-images" && tac SHA256SUMS | awk '!seen[$2]++' | grep -E '  (cand14-boot-rollback\.img|cand18-vendor_boot-rollback\.img|cand28-debug-shell/(boot|vendor_boot)\.img)$' | sha256sum -c -); then
    echo "FATAL: Depot SHA256SUMS verification failed!"
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 1, "target": "boot_a+vendor_boot_a", "error": "depot SHA256SUMS check failed"}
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
    echo "Identity gates (live mode): product=${EXPECT_PRODUCT}, serialno sha256=${EXPECT_SERIAL_SHA256}"
    echo "Target flash commands that would be executed (no set_active, no erase):"
    echo "  fastboot getvar product / serialno / current-slot / unlocked / slot-successful:a / slot-unbootable:a"
    echo "  fastboot flash boot_a $BOOT_IMG"
    echo "  fastboot flash vendor_boot_a $VENDOR_BOOT_IMG"
    echo "  fastboot getvar current-slot / slot-successful:a / slot-unbootable:a"
    echo "  fastboot reboot"
    echo "  (wait up to 60s for initramfs debug-shell TCP/23 at ${TARGET_IP}:23)"
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 0, "mode": "check_only", "target": "boot_a+vendor_boot_a", "status": "gates_and_sequence_verified"}
EOF
    echo "=== FLASH cand28-debug-shell check complete rc=0 at $(date -Iseconds) ==="
    exit 0
fi

get_fastboot_var() {
    fastboot getvar "$1" 2>&1 | awk -F': ' -v k="$1" '$0 ~ "^"k":" {print $2; exit}' | tr -d '\r'
}

echo "Checking for fastboot device (single shot, max 15s)..."
DEV=""
for _ in $(seq 1 15); do
    DEV=$(fastboot devices 2>/dev/null | head -n1 || true)
    if [ -n "$DEV" ]; then
        echo "Found fastboot device."
        break
    fi
    sleep 1
done

if [ -z "$DEV" ]; then
    echo "FATAL: No fastboot device detected within 15s."
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 2, "target": "boot_a+vendor_boot_a", "error": "no fastboot device"}
EOF
    exit 2
fi

ACT_PRODUCT=$(get_fastboot_var product)
ACT_SERIAL=$(get_fastboot_var serialno)
ACT_SERIAL_SHA256=$(printf '%s' "$ACT_SERIAL" | sha256sum | awk '{print $1}')

echo "--- identity gate & before-flash getvar ---"
echo "product: ${ACT_PRODUCT} (expected: ${EXPECT_PRODUCT})"
echo "serialno sha256: ${ACT_SERIAL_SHA256} (expected: ${EXPECT_SERIAL_SHA256})"
for v in current-slot unlocked slot-successful:a slot-unbootable:a max-download-size; do
    echo "before $v: $(get_fastboot_var "$v")"
done

if [ "$ACT_PRODUCT" != "$EXPECT_PRODUCT" ] || [ "$ACT_SERIAL_SHA256" != "$EXPECT_SERIAL_SHA256" ]; then
    echo "FATAL: Fastboot identity gate failed! Aborting without writing any partition."
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 7, "target": "boot_a+vendor_boot_a", "error": "identity gate failed", "product": "$ACT_PRODUCT"}
EOF
    exit 7
fi

echo "--- flash boot_a = cand28-debug-shell ---"
if ! fastboot flash boot_a "$BOOT_IMG"; then
    echo "FATAL: fastboot flash boot_a failed!"
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 5, "target": "boot_a+vendor_boot_a", "error": "flash boot_a failed"}
EOF
    exit 5
fi

echo "--- flash vendor_boot_a = cand28-debug-shell ---"
if ! fastboot flash vendor_boot_a "$VENDOR_BOOT_IMG"; then
    echo "FATAL: fastboot flash vendor_boot_a failed!"
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 6, "target": "boot_a+vendor_boot_a", "error": "flash vendor_boot_a failed"}
EOF
    exit 6
fi

echo "--- after-flash getvar ---"
for v in product current-slot unlocked slot-successful:a slot-unbootable:a; do
    echo "after $v: $(get_fastboot_var "$v")"
done

echo "--- reboot ---"
fastboot reboot || true

echo "--- post-flash 60s debug-shell/SSH availability check (${TARGET_IP}:23,22) ---"
READY=0
READY_PROTO=""
for _ in $(seq 1 30); do
    if nc -z -w 2 "$TARGET_IP" 23 >/dev/null 2>&1; then
        READY=1
        READY_PROTO="tcp23"
        echo "PASS: initramfs debug-shell TCP/23 reachable at ${TARGET_IP}:23."
        break
    fi
    if nc -z -w 2 "$TARGET_IP" 22 >/dev/null 2>&1; then
        READY=1
        READY_PROTO="ssh22"
        echo "PASS: SSH TCP/22 reachable at ${TARGET_IP}:22."
        break
    fi
    sleep 2
done

if [ "$READY" -eq 1 ]; then
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 0, "target": "boot_a+vendor_boot_a", "status": "post_flash_${READY_PROTO}_ready"}
EOF
    echo "=== FLASH cand28-debug-shell complete rc=0 (${READY_PROTO}) at $(date -Iseconds) ==="
    exit 0
fi

echo "WARNING: TCP/23 did not open within 60s; check /dev/ttyACM* and host dmesg."
cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 4, "target": "boot_a+vendor_boot_a", "status": "flashed_rebooted_debug_shell_timeout"}
EOF
exit 4
