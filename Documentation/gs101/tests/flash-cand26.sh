#!/usr/bin/env bash
# Documentation/gs101/tests/flash-cand26.sh
# Endimage flash script for Candidate 26 normal pair (Issue #10 / STEER 89).
# Target (ONLY boot_a + vendor_boot_a, or boot_a only with --boot-only):
#   - boot_a:        cand26/boot.img        (4c172f54ef5280c3bd63337613fd909f6695ab1d2c777f9913e658f05ca3fcf9)
#   - vendor_boot_a: cand26/vendor_boot.img (1d3f3a7e2fa2759d656651673b2ea0c84d0f92c53ff9d3a2e4766d19f0424c9d)
# Rollback reference:
#   - boot_a:        cand14-boot-rollback.img        (84323d06a8df3b2cdcc9e05ccba802951e123d4cf2bc28ba781358f69020de36)
#   - vendor_boot_a: cand18-vendor_boot-rollback.img (8a6840fbbc2035862a46123f5b25539d1085903a16d38a8904bb2966142ac818)
# Modes:
#   --check / -c / --dry-run : Fully offline validation of SHA256 gates, unit guards, and command sequence.
#   --boot-only              : Flash only boot_a (when vendor_boot_a 1d3f3a7e... was already flashed), then reboot.
#   (default)                : Live single-shot fastboot flash (requires owner physical fastboot entry; NEVER auto-reboots via SSH).
# Safety Invariants:
#   - Zero writes to bootloader, vbmeta, AVB, efs, persist, modem, or super partitions; no relock.
#   - Cryptographic SHA256 pre-flash gate on both target and rollback artifacts before any fastboot I/O.
#   - Active guard against concurrent flashers (cand14-rollback.service, gs101-vendor-normal-watch.service).
#   - Single-shot fastboot poll (max 60s), no automated retry loops.
set -u

MB010_ROOT="/home/gregor/phone-second-life-data/mb010"

CHECK_MODE=0
BOOT_ONLY=0
for arg in "$@"; do
    case "$arg" in
        --check|-c|--dry-run) CHECK_MODE=1 ;;
        --boot-only) BOOT_ONLY=1 ;;
    esac
done

EVIDENCE_DIR="${EVIDENCE_DIR:-${RESULT_DIR:-${MB010_ROOT}/flash-scripts}}"
if [ ! -d "${EVIDENCE_DIR}" ] && [ -d "/tmp/opencode/gs101/evidence" ]; then
    EVIDENCE_DIR="/tmp/opencode/gs101/evidence"
fi
RESULT_DIR="${RESULT_DIR:-${EVIDENCE_DIR}}"
mkdir -p "${RESULT_DIR}"

TS=$(date +%Y%m%d-%H%M%S)
LOG="${RESULT_DIR}/flash-cand26-${TS}.log"
RESULT_JSON="${RESULT_DIR}/flash-cand26-${TS}.json"

BOOT_IMG="${BOOT_IMG:-${MB010_ROOT}/cand-images/cand26/boot.img}"
VENDOR_BOOT_IMG="${VENDOR_BOOT_IMG:-${MB010_ROOT}/cand-images/cand26/vendor_boot.img}"
ROLLBACK_BOOT="${ROLLBACK_BOOT:-${MB010_ROOT}/cand-images/cand14-boot-rollback.img}"
ROLLBACK_VENDOR="${ROLLBACK_VENDOR:-${MB010_ROOT}/cand-images/cand18-vendor_boot-rollback.img}"

TARGET_IP="${TARGET_IP:-172.16.42.1}"
TARGET_USER="${TARGET_USER:-user}"
FASTBOOT_POLL_MAX="${FASTBOOT_POLL_MAX:-60}"
SSH_WAIT_ITERS="${SSH_WAIT_ITERS:-40}"   # 40 * 15s = 10 min max

EXPECT_CAND26_BOOT="4c172f54ef5280c3bd63337613fd909f6695ab1d2c777f9913e658f05ca3fcf9"
EXPECT_CAND26_VENDOR="1d3f3a7e2fa2759d656651673b2ea0c84d0f92c53ff9d3a2e4766d19f0424c9d"
EXPECT_ROLLBACK_BOOT="84323d06a8df3b2cdcc9e05ccba802951e123d4cf2bc28ba781358f69020de36"
EXPECT_ROLLBACK_VENDOR="8a6840fbbc2035862a46123f5b25539d1085903a16d38a8904bb2966142ac818"

TARGET_DESC="boot_a+vendor_boot_a"
if [ "$BOOT_ONLY" -eq 1 ]; then
    TARGET_DESC="boot_a"
fi

exec > >(tee -a "$LOG") 2>&1

echo "=== FLASH cand26 start at $(date -Iseconds) (check_mode=${CHECK_MODE}, boot_only=${BOOT_ONLY}) ==="

# Active concurrency guard: cand14-rollback.service must NOT be active
if systemctl --user is-active cand14-rollback.service >/dev/null 2>&1; then
    echo "FATAL: cand14-rollback.service is active! Multiple flash writers forbidden."
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 3, "target": "${TARGET_DESC}", "error": "cand14-rollback.service active"}
EOF
    exit 3
fi

# Foreign watcher guard: never invoke fastboot concurrently with gs101-vendor-normal-watch.service
if systemctl --user is-active gs101-vendor-normal-watch.service >/dev/null 2>&1; then
    if [ "$CHECK_MODE" -eq 1 ]; then
        echo "NOTE: foreign watcher gs101-vendor-normal-watch.service is currently active (check_mode only, zero device I/O)."
    else
        echo "FATAL: foreign watcher gs101-vendor-normal-watch.service is active! Refusing concurrent fastboot I/O."
        cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 3, "target": "${TARGET_DESC}", "error": "gs101-vendor-normal-watch.service active"}
EOF
        exit 3
    fi
fi

# 1. SHA256 Gate: Target cand26 boot.img
ACT_BOOT=$(sha256sum "$BOOT_IMG" 2>/dev/null | awk '{print $1}')
if [ "$ACT_BOOT" != "$EXPECT_CAND26_BOOT" ]; then
    echo "FATAL: cand26 boot.img hash mismatch: '$ACT_BOOT' != '$EXPECT_CAND26_BOOT'"
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 1, "target": "${TARGET_DESC}", "error": "cand26 boot sha256 mismatch", "actual_hash": "$ACT_BOOT"}
EOF
    exit 1
fi

# 2. SHA256 Gate: Target cand26 vendor_boot.img
ACT_VENDOR=$(sha256sum "$VENDOR_BOOT_IMG" 2>/dev/null | awk '{print $1}')
if [ "$ACT_VENDOR" != "$EXPECT_CAND26_VENDOR" ]; then
    echo "FATAL: cand26 vendor_boot.img hash mismatch: '$ACT_VENDOR' != '$EXPECT_CAND26_VENDOR'"
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 1, "target": "${TARGET_DESC}", "error": "cand26 vendor sha256 mismatch", "actual_hash": "$ACT_VENDOR"}
EOF
    exit 1
fi

# 3. SHA256 Gate: Rollback cand14 boot.img
ACT_ROLLBACK_BOOT=$(sha256sum "$ROLLBACK_BOOT" 2>/dev/null | awk '{print $1}')
if [ "$ACT_ROLLBACK_BOOT" != "$EXPECT_ROLLBACK_BOOT" ]; then
    echo "FATAL: rollback cand14 boot.img hash mismatch: '$ACT_ROLLBACK_BOOT' != '$EXPECT_ROLLBACK_BOOT'"
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 1, "target": "${TARGET_DESC}", "error": "cand14 rollback boot sha256 mismatch", "actual_hash": "$ACT_ROLLBACK_BOOT"}
EOF
    exit 1
fi

# 4. SHA256 Gate: Rollback cand18 vendor_boot.img
ACT_ROLLBACK_VENDOR=$(sha256sum "$ROLLBACK_VENDOR" 2>/dev/null | awk '{print $1}')
if [ "$ACT_ROLLBACK_VENDOR" != "$EXPECT_ROLLBACK_VENDOR" ]; then
    echo "FATAL: rollback cand18 vendor_boot.img hash mismatch: '$ACT_ROLLBACK_VENDOR' != '$EXPECT_ROLLBACK_VENDOR'"
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 1, "target": "${TARGET_DESC}", "error": "cand18 rollback vendor sha256 mismatch", "actual_hash": "$ACT_ROLLBACK_VENDOR"}
EOF
    exit 1
fi

echo "--- hashes verified ---"
echo "cand26 boot:      $ACT_BOOT  $BOOT_IMG"
echo "cand26 vendor:    $ACT_VENDOR  $VENDOR_BOOT_IMG"
echo "rollback boot:    $ACT_ROLLBACK_BOOT  $ROLLBACK_BOOT"
echo "rollback vendor:  $ACT_ROLLBACK_VENDOR  $ROLLBACK_VENDOR"

if [ "$CHECK_MODE" -eq 1 ]; then
    echo "--- CHECK MODE ONLY: Zero device I/O performed ---"
    echo "Target flash commands that would be executed:"
    echo "  fastboot set_active a"
    echo "  fastboot flash boot_a $BOOT_IMG"
    if [ "$BOOT_ONLY" -eq 0 ]; then
        echo "  fastboot flash vendor_boot_a $VENDOR_BOOT_IMG"
    else
        echo "  (vendor_boot_a skipped via --boot-only: already verified as $EXPECT_CAND26_VENDOR)"
    fi
    echo "  fastboot reboot"
    echo "  (single-shot fastboot poll max ${FASTBOOT_POLL_MAX}s; post-reboot SSH wait max $((SSH_WAIT_ITERS * 15))s at ${TARGET_USER}@${TARGET_IP})"
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 0, "mode": "check_only", "target": "${TARGET_DESC}", "status": "gates_and_sequence_verified"}
EOF
    echo "=== FLASH cand26 check complete rc=0 at $(date -Iseconds) ==="
    exit 0
fi

# NEVER reboot into fastboot via SSH; owner physical fastboot entry is mandatory.
echo "Polling for fastboot device (single shot, max ${FASTBOOT_POLL_MAX}s)..."
DEV=""
for i in $(seq 1 "$FASTBOOT_POLL_MAX"); do
    DEV=$(timeout 10 fastboot devices 2>/dev/null | head -n1 || true)
    if [ -n "$DEV" ]; then
        echo "Found fastboot device at poll ${i}s."
        break
    fi
    sleep 1
done

if [ -z "$DEV" ]; then
    echo "ERROR: fastboot device not found within ${FASTBOOT_POLL_MAX}s!"
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 2, "target": "${TARGET_DESC}", "error": "fastboot device timeout"}
EOF
    exit 2
fi

echo "--- set_active a ---"
if ! fastboot set_active a; then
    echo "ERROR: fastboot set_active a failed!"
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 5, "target": "${TARGET_DESC}", "error": "set_active a failed"}
EOF
    exit 5
fi

echo "--- flash boot_a = cand26 ---"
fastboot flash boot_a "$BOOT_IMG"
RC_BOOT=$?
if [ $RC_BOOT -ne 0 ]; then
    echo "ERROR: fastboot flash boot_a failed with code $RC_BOOT"
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": $RC_BOOT, "target": "boot_a", "error": "flash boot_a failed"}
EOF
    exit $RC_BOOT
fi

if [ "$BOOT_ONLY" -eq 0 ]; then
    echo "--- flash vendor_boot_a = cand26 ---"
    fastboot flash vendor_boot_a "$VENDOR_BOOT_IMG"
    RC_VENDOR=$?
    if [ $RC_VENDOR -ne 0 ]; then
        echo "ERROR: fastboot flash vendor_boot_a failed with code $RC_VENDOR"
        cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": $RC_VENDOR, "target": "vendor_boot_a", "error": "flash vendor_boot_a failed"}
EOF
        exit $RC_VENDOR
    fi
else
    echo "--- skipping vendor_boot_a (--boot-only; foreign watcher already flashed $EXPECT_CAND26_VENDOR) ---"
fi

echo "--- reboot ---"
fastboot reboot || true

echo "--- post-flash SSH availability verification (max $((SSH_WAIT_ITERS * 15))s, poll 15s) ---"
SSH_OPTS="-o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=5"
SSH_RETURN=0
for i in $(seq 1 "$SSH_WAIT_ITERS"); do
    if timeout 15 ssh $SSH_OPTS "${TARGET_USER}@${TARGET_IP}" 'echo ONLINE' >/dev/null 2>&1; then
        SSH_RETURN=1
        echo "Target returned online via SSH at iteration $i (~$((i*15))s)."
        break
    fi
    sleep 15
done

if [ $SSH_RETURN -ne 1 ]; then
    echo "WARNING: Target did not return online via SSH within $((SSH_WAIT_ITERS * 15))s!"
    echo "------------------------------------------------------------------"
    echo "MANUAL ROLLBACK REFERENCE:"
    echo "  fastboot set_active a"
    echo "  fastboot flash boot_a \"${ROLLBACK_BOOT}\""
    echo "  fastboot flash vendor_boot_a \"${ROLLBACK_VENDOR}\""
    echo "  fastboot reboot"
    echo "------------------------------------------------------------------"
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 4, "target": "${TARGET_DESC}", "status": "flashed_rebooted_ssh_timeout", "rollback_boot": "$ROLLBACK_BOOT", "rollback_vendor": "$ROLLBACK_VENDOR"}
EOF
    exit 4
fi

cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 0, "target": "${TARGET_DESC}", "cand26_boot_hash": "$ACT_BOOT", "cand26_vendor_hash": "$ACT_VENDOR", "status": "flashed_rebooted_ssh_verified"}
EOF

echo "=== FLASH cand26 complete flash_rc=0 at $(date -Iseconds) ==="
exit 0
