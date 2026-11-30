#!/usr/bin/env bash
# Documentation/gs101/tests/flash-cand26.sh
# Endimage flash script for Candidate 26 (Issue #10 final leg).
# Target:
#   - boot_a: cand26 boot.img (4c172f54ef5280c3bd63337613fd909f6695ab1d2c777f9913e658f05ca3fcf9)
#   - vendor_boot_a: cand26 vendor_boot.img (1d3f3a7e2fa2759d656651673b2ea0c84d0f92c53ff9d3a2e4766d19f0424c9d)
# Rollback reference:
#   - boot_a: cand14 boot.img (84323d06a8df3b2cdcc9e05ccba802951e123d4cf2bc28ba781358f69020de36)
#   - vendor_boot_a: cand18 vendor_boot.img (8a6840fbbc2035862a46123f5b25539d1085903a16d38a8904bb2966142ac818)
# Modes:
#   --check / -c / --dry-run : Fully offline validation of SHA gates, unit guards, and command sequence.
#   (default)                : Live flashing with 90s post-reboot SSH health check.
# Safety Invariants:
#   - Zero writes to bootloader, vbmeta, efs, persist, modem, or super partitions.
#   - Cryptographic SHA256 pre-flash gate on both target and rollback artifacts.
#   - Active guard against concurrent flashers (cand14-rollback.service).
#   - Single flash cycle; operator authorized for test device.
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MB010_ROOT="/home/gregor/phone-second-life-data/mb010"

CHECK_MODE=0
for arg in "$@"; do
    if [ "$arg" = "--check" ] || [ "$arg" = "-c" ] || [ "$arg" = "--dry-run" ]; then
        CHECK_MODE=1
    fi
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

BOOT_IMG="${BOOT_IMG:-${MB010_ROOT}/cand-images/cand26-boot.img}"
VENDOR_BOOT_IMG="${VENDOR_BOOT_IMG:-${MB010_ROOT}/cand-images/cand26-vendor_boot.img}"
ROLLBACK_BOOT="${ROLLBACK_BOOT:-${MB010_ROOT}/cand-images/cand14-boot-rollback.img}"
ROLLBACK_VENDOR="${ROLLBACK_VENDOR:-${MB010_ROOT}/cand-images/cand18-vendor_boot-rollback.img}"

KNOWN_HOSTS_FILE="${KNOWN_HOSTS_FILE:-${MB010_ROOT}/deploy-harden/ssh/known_hosts}"
SSH_HELPER="${SSH_HELPER:-${MB010_ROOT}/flash-scripts/sshc.sh}"

TARGET_IP="${TARGET_IP:-172.16.42.1}"
TARGET_USER="${TARGET_USER:-user}"

EXPECT_CAND26_BOOT="4c172f54ef5280c3bd63337613fd909f6695ab1d2c777f9913e658f05ca3fcf9"
EXPECT_CAND26_VENDOR="1d3f3a7e2fa2759d656651673b2ea0c84d0f92c53ff9d3a2e4766d19f0424c9d"
EXPECT_ROLLBACK_BOOT="84323d06a8df3b2cdcc9e05ccba802951e123d4cf2bc28ba781358f69020de36"
EXPECT_ROLLBACK_VENDOR="8a6840fbbc2035862a46123f5b25539d1085903a16d38a8904bb2966142ac818"

exec > >(tee -a "$LOG") 2>&1

echo "=== FLASH cand26 start at $(date -Iseconds) (check_mode=${CHECK_MODE}) ==="

# Check unit status guard: cand14-rollback.service must NOT be active
if systemctl --user is-active cand14-rollback.service >/dev/null 2>&1; then
    echo "FATAL: cand14-rollback.service is active! Multiple flash writers forbidden."
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 3, "target": "boot_a+vendor_boot_a", "error": "cand14-rollback.service active"}
EOF
    exit 3
fi

# 1. SHA256 Gate: Target cand26 boot.img
ACT_BOOT=$(sha256sum "$BOOT_IMG" 2>/dev/null | awk '{print $1}')
if [ "$ACT_BOOT" != "$EXPECT_CAND26_BOOT" ]; then
    echo "FATAL: cand26 boot.img hash mismatch: '$ACT_BOOT' != '$EXPECT_CAND26_BOOT'"
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 1, "target": "boot_a+vendor_boot_a", "error": "cand26 boot sha256 mismatch", "actual_hash": "$ACT_BOOT"}
EOF
    exit 1
fi

# 2. SHA256 Gate: Target cand26 vendor_boot.img
ACT_VENDOR=$(sha256sum "$VENDOR_BOOT_IMG" 2>/dev/null | awk '{print $1}')
if [ "$ACT_VENDOR" != "$EXPECT_CAND26_VENDOR" ]; then
    echo "FATAL: cand26 vendor_boot.img hash mismatch: '$ACT_VENDOR' != '$EXPECT_CAND26_VENDOR'"
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 1, "target": "boot_a+vendor_boot_a", "error": "cand26 vendor sha256 mismatch", "actual_hash": "$ACT_VENDOR"}
EOF
    exit 1
fi

# 3. SHA256 Gate: Rollback cand14 boot.img
ACT_ROLLBACK_BOOT=$(sha256sum "$ROLLBACK_BOOT" 2>/dev/null | awk '{print $1}')
if [ "$ACT_ROLLBACK_BOOT" != "$EXPECT_ROLLBACK_BOOT" ]; then
    echo "FATAL: rollback cand14 boot.img hash mismatch: '$ACT_ROLLBACK_BOOT' != '$EXPECT_ROLLBACK_BOOT'"
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 1, "target": "boot_a+vendor_boot_a", "error": "cand14 rollback boot sha256 mismatch", "actual_hash": "$ACT_ROLLBACK_BOOT"}
EOF
    exit 1
fi

# 4. SHA256 Gate: Rollback cand18 vendor_boot.img
ACT_ROLLBACK_VENDOR=$(sha256sum "$ROLLBACK_VENDOR" 2>/dev/null | awk '{print $1}')
if [ "$ACT_ROLLBACK_VENDOR" != "$EXPECT_ROLLBACK_VENDOR" ]; then
    echo "FATAL: rollback cand18 vendor_boot.img hash mismatch: '$ACT_ROLLBACK_VENDOR' != '$EXPECT_ROLLBACK_VENDOR'"
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 1, "target": "boot_a+vendor_boot_a", "error": "cand18 rollback vendor sha256 mismatch", "actual_hash": "$ACT_ROLLBACK_VENDOR"}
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
    echo "  fastboot flash vendor_boot_a $VENDOR_BOOT_IMG"
    echo "  fastboot reboot"
    echo "  (wait up to 90s for SSH at ${TARGET_USER}@${TARGET_IP})"
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 0, "mode": "check_only", "status": "gates_and_sequence_verified"}
EOF
    echo "=== FLASH cand26 check complete rc=0 at $(date -Iseconds) ==="
    exit 0
fi

echo "--- checking SSH connectivity to reboot to bootloader ---"
SSH_OPTS="-i $HOME/.ssh/id_ed25519 -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=2"
if ssh $SSH_OPTS "${TARGET_USER}@${TARGET_IP}" 'echo ONLINE' >/dev/null 2>&1; then
    echo "SSH reachable: requesting reboot to bootloader..."
    if [ -x "${SSH_HELPER}" ]; then
        "${SSH_HELPER}" 'sudo reboot bootloader' || true
    else
        ssh $SSH_OPTS "${TARGET_USER}@${TARGET_IP}" 'sudo reboot bootloader' || true
    fi
else
    echo "SSH not reachable (device may already be in fastboot mode), skipping reboot command."
fi

echo "Waiting for fastboot device (single shot, max 30s)..."
DEV=""
for i in $(seq 1 30); do
    DEV=$(fastboot devices 2>/dev/null | head -n1 || true)
    if [ -n "$DEV" ]; then
        echo "Found fastboot device: $DEV"
        break
    fi
    sleep 1
done

if [ -z "$DEV" ]; then
    echo "ERROR: fastboot device not found after 30s!"
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 2, "target": "boot_a+vendor_boot_a", "error": "fastboot device timeout"}
EOF
    exit 2
fi

echo "--- set_active a ---"
fastboot set_active a || true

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

echo "--- reboot ---"
fastboot reboot || true

echo "--- post-flash 90s SSH availability verification ---"
SSH_RETURN=0
for i in $(seq 1 18); do
    if ssh $SSH_OPTS "${TARGET_USER}@${TARGET_IP}" 'echo ONLINE' >/dev/null 2>&1; then
        SSH_RETURN=1
        echo "Target returned online via SSH at iteration $i (~$((i*5))s)."
        break
    fi
    sleep 5
done

if [ $SSH_RETURN -ne 1 ]; then
    echo "WARNING: Target did not return online via SSH within 90s!"
    echo "------------------------------------------------------------------"
    echo "MANUAL ROLLBACK REFERENCE:"
    echo "  fastboot flash boot_a \"${ROLLBACK_BOOT}\""
    echo "  fastboot flash vendor_boot_a \"${ROLLBACK_VENDOR}\""
    echo "  fastboot reboot"
    echo "------------------------------------------------------------------"
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 4, "target": "boot_a+vendor_boot_a", "status": "flashed_rebooted_ssh_timeout", "rollback_boot": "$ROLLBACK_BOOT", "rollback_vendor": "$ROLLBACK_VENDOR"}
EOF
    exit 4
fi

cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 0, "target": "boot_a+vendor_boot_a", "cand26_boot_hash": "$ACT_BOOT", "cand26_vendor_hash": "$ACT_VENDOR", "device": "$DEV", "status": "flashed_rebooted_ssh_verified"}
EOF

echo "=== FLASH cand26 complete flash_rc=0 at $(date -Iseconds) ==="
exit 0
