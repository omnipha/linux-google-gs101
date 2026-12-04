#!/usr/bin/env bash
# Documentation/gs101/tests/flash-cand29-all.sh
# Guarded full end-image flash script for raven (mb010):
#   - boot_a:        cand29-debug-shell/boot.img
#   - vendor_boot_a: cand29-debug-shell/vendor_boot.img (60s auto-continue debug-shell)
#   - userdata:      endimage-live-20261202-4k-fixed.img (4K GPT pmOS_boot + pmOS_root)
#
# Usage:
#   flash-cand29-all.sh [--check] [--watch SECONDS]
# Safety invariants:
#   - NEVER runs fastboot set_active, erase, oem lock/unlock, or writes any
#     protected partition (bootloader, radio, modem, efs, persist, vbmeta*, dtbo*, super).
#   - Enforces product=raven and serialno SHA256 identity gate before any flash.
set -u

MB010_ROOT="/home/gregor/phone-second-life-data/mb010"
CHECK_MODE=0
WATCH_MAX=15

while [ $# -gt 0 ]; do
    case "$1" in
        --check|-c|--dry-run) CHECK_MODE=1; shift ;;
        --watch|-w) WATCH_MAX="${2:-300}"; shift 2 ;;
        *) shift ;;
    esac
done

RESULT_DIR="${RESULT_DIR:-${MB010_ROOT}/flash-scripts}"
mkdir -p "${RESULT_DIR}"
TS=$(date +%Y%m%d-%H%M%S)
LOG="${RESULT_DIR}/flash-cand29-all-${TS}.log"
RESULT_JSON="${RESULT_DIR}/flash-cand29-all-${TS}.json"

CAND29_DIR="${CAND29_DIR:-${MB010_ROOT}/cand-images/cand29-debug-shell}"
BOOT_IMG="${BOOT_IMG:-${CAND29_DIR}/boot.img}"
VENDOR_BOOT_IMG="${VENDOR_BOOT_IMG:-${CAND29_DIR}/vendor_boot.img}"
USERDATA_IMG="${USERDATA_IMG:-${MB010_ROOT}/image-snapshots/endimage-live-20261202-4k-fixed.img}"

EXPECT_BOOT="4b30883c50cbb86b06fb86ef33af00fd9368bc9b1ea8e096e3167c09a1096907"
EXPECT_VENDOR="0cfd8c04888411b85e912e63409d4b8cbfc0174263b543c118719c987e0b5828"
EXPECT_USERDATA="cda67bf46ebfb853cc23c2039e9d5a3c88461763f965070aec755369b05686b5"
EXPECT_PRODUCT="raven"
EXPECT_SERIAL_SHA256="8e9a5ee954b6824e99f551ff1d0283c1be7e0974f97ead2a6d21652356695020"
TARGET_IP="${TARGET_IP:-172.16.42.1}"

exec > >(tee -a "$LOG") 2>&1

echo "=== FLASH cand29-all start at $(date -Iseconds) (check_mode=${CHECK_MODE}, watch_max=${WATCH_MAX}s) ==="

if systemctl --user is-active cand14-rollback.service >/dev/null 2>&1; then
    echo "FATAL: cand14-rollback.service active."
    exit 3
fi

CONCURRENT_FLASH=$(ps -eo pid=,ppid=,args= | awk -v self="$$" -v parent="$PPID" '
    $1 == self || $1 == parent || $2 == self { next }
    /bash -c|awk |grep / { next }
    /(flash-cand|cand14-rollback|rearm-cand14|rollback-cand14|[[:space:]\/]fastboot([[:space:]]|$))/ { print }
' || true)
if [ -n "$CONCURRENT_FLASH" ]; then
    echo "FATAL: Concurrent flash/cand process detected:"
    echo "$CONCURRENT_FLASH"
    exit 3
fi

ACT_BOOT=$(sha256sum "$BOOT_IMG" 2>/dev/null | awk '{print $1}')
ACT_VENDOR=$(sha256sum "$VENDOR_BOOT_IMG" 2>/dev/null | awk '{print $1}')
ACT_USERDATA=$(sha256sum "$USERDATA_IMG" 2>/dev/null | awk '{print $1}')

[ "$ACT_BOOT" = "$EXPECT_BOOT" ] || { echo "FATAL: boot sha256 mismatch: $ACT_BOOT"; exit 1; }
[ "$ACT_VENDOR" = "$EXPECT_VENDOR" ] || { echo "FATAL: vendor_boot sha256 mismatch: $ACT_VENDOR"; exit 1; }
[ "$ACT_USERDATA" = "$EXPECT_USERDATA" ] || { echo "FATAL: userdata sha256 mismatch: $ACT_USERDATA"; exit 1; }

echo "target boot_a:        $ACT_BOOT  $BOOT_IMG"
echo "target vendor_boot_a: $ACT_VENDOR  $VENDOR_BOOT_IMG"
echo "target userdata:      $ACT_USERDATA  $USERDATA_IMG"

if [ "$CHECK_MODE" -eq 1 ]; then
    echo "--- CHECK MODE ONLY: Zero device I/O performed ---"
    cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 0, "mode": "check_only", "target": "boot_a+vendor_boot_a+userdata"}
EOF
    exit 0
fi

get_fastboot_var() {
    fastboot getvar "$1" 2>&1 | awk -F': ' -v k="$1" '$0 ~ "^"k":" {print $2; exit}' | tr -d '\r'
}

echo "Polling for fastboot device (max ${WATCH_MAX}s)..."
DEV=""
elapsed=0
while [ "$elapsed" -le "$WATCH_MAX" ]; do
    DEV=$(fastboot devices 2>/dev/null | head -n1 || true)
    if [ -n "$DEV" ]; then
        echo "Found fastboot device at +${elapsed}s."
        break
    fi
    sleep 2
    elapsed=$((elapsed + 2))
done

[ -n "$DEV" ] || { echo "FATAL: No fastboot device within ${WATCH_MAX}s."; exit 2; }

ACT_PRODUCT=$(get_fastboot_var product)
ACT_SERIAL=$(get_fastboot_var serialno)
ACT_SERIAL_SHA256=$(printf '%s' "$ACT_SERIAL" | sha256sum | awk '{print $1}')
echo "product: ${ACT_PRODUCT} (expected: ${EXPECT_PRODUCT})"
echo "serialno sha256: ${ACT_SERIAL_SHA256}"

if [ "$ACT_PRODUCT" != "$EXPECT_PRODUCT" ] || [ "$ACT_SERIAL_SHA256" != "$EXPECT_SERIAL_SHA256" ]; then
    echo "FATAL: Identity gate failed!"
    exit 7
fi

fastboot flash boot_a "$BOOT_IMG" || exit 5
fastboot flash vendor_boot_a "$VENDOR_BOOT_IMG" || exit 6
fastboot flash userdata "$USERDATA_IMG" || exit 8

fastboot reboot || true

echo "Waiting up to 150s for SSH at ${TARGET_IP}:22 (60s auto-continue + boot)..."
for i in $(seq 1 75); do
    if ssh -o ConnectTimeout=2 -o BatchMode=yes "user@${TARGET_IP}" 'true' >/dev/null 2>&1; then
        echo "PASS: SSH up after $((i * 2))s!"
        cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 0, "target": "boot_a+vendor_boot_a+userdata", "status": "ssh_up"}
EOF
        exit 0
    fi
    sleep 2
done

echo "WARNING: SSH did not open within 150s."
exit 4
