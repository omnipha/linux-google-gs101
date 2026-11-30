#!/usr/bin/env bash
# Documentation/gs101/tests/rollback-cand14-cand18.sh
# Emergency rollback script: restores known-baseline cand14 boot_a + cand18 vendor_boot_a.
# Target:
#   - boot_a: cand14 boot.img (84323d06a8df3b2cdcc9e05ccba802951e123d4cf2bc28ba781358f69020de36)
#   - vendor_boot_a: cand18 vendor_boot.img (8a6840fbbc2035862a46123f5b25539d1085903a16d38a8904bb2966142ac818)
# Safety:
#   - Only boot_a + vendor_boot_a writes
#   - Cryptographic pre-flash SHA256 check
#   - Waits up to 30s for fastboot device
set -u

MB010_ROOT="/home/gregor/phone-second-life-data/mb010"
ROLLBACK_BOOT="${ROLLBACK_BOOT:-${MB010_ROOT}/cand-images/cand14-boot-rollback.img}"
ROLLBACK_VENDOR="${ROLLBACK_VENDOR:-${MB010_ROOT}/cand-images/cand18-vendor_boot-rollback.img}"

EXPECT_BOOT="84323d06a8df3b2cdcc9e05ccba802951e123d4cf2bc28ba781358f69020de36"
EXPECT_VENDOR="8a6840fbbc2035862a46123f5b25539d1085903a16d38a8904bb2966142ac818"

echo "=== CAND14/CAND18 ROLLBACK START at $(date -Iseconds) ==="

ACT_BOOT=$(sha256sum "$ROLLBACK_BOOT" 2>/dev/null | awk '{print $1}')
if [ "$ACT_BOOT" != "$EXPECT_BOOT" ]; then
    echo "FATAL: rollback cand14 boot.img hash mismatch: '$ACT_BOOT' != '$EXPECT_BOOT'"
    exit 1
fi

ACT_VENDOR=$(sha256sum "$ROLLBACK_VENDOR" 2>/dev/null | awk '{print $1}')
if [ "$ACT_VENDOR" != "$EXPECT_VENDOR" ]; then
    echo "FATAL: rollback cand18 vendor_boot.img hash mismatch: '$ACT_VENDOR' != '$EXPECT_VENDOR'"
    exit 1
fi

echo "Rollback hashes verified OK:"
echo "  boot_a:        $ACT_BOOT  $ROLLBACK_BOOT"
echo "  vendor_boot_a: $ACT_VENDOR  $ROLLBACK_VENDOR"

if [ "${1:-}" = "--check" ] || [ "${1:-}" = "-c" ] || [ "${1:-}" = "--dry-run" ]; then
    echo "Check mode: verification successful, zero device I/O."
    exit 0
fi

echo "Polling for fastboot device (single shot, max 30s)..."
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
    echo "No fastboot device found after 30s."
    exit 2
fi

echo "--- set_active a ---"
fastboot set_active a || true

echo "--- flash boot_a = cand14 ---"
fastboot flash boot_a "$ROLLBACK_BOOT"

echo "--- flash vendor_boot_a = cand18 ---"
fastboot flash vendor_boot_a "$ROLLBACK_VENDOR"

echo "--- reboot ---"
fastboot reboot || true

echo "=== Rollback complete at $(date -Iseconds) ==="
exit 0
