#!/usr/bin/env bash
# Documentation/gs101/tests/flash-cand32-thermal.sh
# Guarded cand32-thermal end-image flash script for raven (mb010):
#   - boot_a:        cand32-thermal/boot.img
#   - vendor_boot_a: cand32-thermal/vendor_boot.img (pmos.debug-shell 60s auto-continue + auto e2fsck -y)
#   - userdata:      endimage-cand32-thermal-4k.img (4K GPT pmOS_boot + pmOS_root + gs101-thermal-log.service)
#
# Usage:
#   flash-cand32-thermal.sh [--check] [--watch SECONDS] [--interval SECONDS] [--no-userdata]
# Safety invariants:
#   - NEVER runs fastboot set_active, erase, oem lock/unlock, or writes any
#     protected partition (bootloader, radio, modem, efs, persist, vbmeta*, dtbo*, super).
#   - Enforces product=raven and serialno SHA256 identity gate before any flash.
set -u

MB010_ROOT="/home/gregor/phone-second-life-data/mb010"
CHECK_MODE=0
WATCH_MAX=0
WATCH_INTERVAL=5
FLASH_USERDATA=1

while [ $# -gt 0 ]; do
    case "$1" in
        --check|-c|--dry-run) CHECK_MODE=1; shift ;;
        --watch|-w) WATCH_MAX="${2:-0}"; shift 2 ;;
        --interval|-i) WATCH_INTERVAL="${2:-5}"; shift 2 ;;
        --no-userdata) FLASH_USERDATA=0; shift ;;
        *) shift ;;
    esac
done

RESULT_DIR="${RESULT_DIR:-${MB010_ROOT}/flash-scripts}"
mkdir -p "${RESULT_DIR}"
TS=$(date +%Y%m%d-%H%M%S)
LOG="${RESULT_DIR}/flash-cand32-thermal-${TS}.log"
RESULT_JSON="${RESULT_DIR}/flash-cand32-thermal-${TS}.json"

CAND_DIR="${CAND_DIR:-${MB010_ROOT}/cand-images/cand32-thermal}"
BOOT_IMG="${BOOT_IMG:-${CAND_DIR}/boot.img}"
VENDOR_BOOT_IMG="${VENDOR_BOOT_IMG:-${CAND_DIR}/vendor_boot.img}"
USERDATA_IMG="${USERDATA_IMG:-${MB010_ROOT}/image-snapshots/endimage-cand32-thermal-4k.img}"
CHECKSUM_FILE="${CHECKSUM_FILE:-${CAND_DIR}/SHA256SUMS}"

EXPECT_PRODUCT="raven"
EXPECT_SERIAL_SHA256="8e9a5ee954b6824e99f551ff1d0283c1be7e0974f97ead2a6d21652356695020"
TARGET_IP="${TARGET_IP:-172.16.42.1}"

exec > >(tee -a "$LOG") 2>&1

echo "=== FLASH cand32-thermal start at $(date -Iseconds) (check_mode=${CHECK_MODE}, flash_userdata=${FLASH_USERDATA}) ==="

CONCURRENT_FLASH=$(ps -eo pid=,ppid=,args= | awk -v self="$$" -v parent="$PPID" '
    $1 == self || $1 == parent || $2 == self { next }
    /bash -c|awk |grep / { next }
    /(flash-cand|cand14-rollback|rearm-cand14|rollback-cand14|[[:space:]\/]fastboot([[:space:]]|$))/ { print }
' || true)
if [ -n "$CONCURRENT_FLASH" ]; then
    echo "FATAL: Concurrent flash process detected:"
    echo "$CONCURRENT_FLASH"
    exit 3
fi

[ -f "$BOOT_IMG" ] || { echo "FATAL: missing $BOOT_IMG"; exit 1; }
[ -f "$VENDOR_BOOT_IMG" ] || { echo "FATAL: missing $VENDOR_BOOT_IMG"; exit 1; }
if [ "$FLASH_USERDATA" -eq 1 ]; then
    [ -f "$USERDATA_IMG" ] || { echo "FATAL: missing $USERDATA_IMG"; exit 1; }
fi
[ -f "$CHECKSUM_FILE" ] || { echo "FATAL: missing $CHECKSUM_FILE"; exit 1; }

ACT_BOOT=$(sha256sum "$BOOT_IMG" | awk '{print $1}')
ACT_VENDOR=$(sha256sum "$VENDOR_BOOT_IMG" | awk '{print $1}')
EXPECT_BOOT=$(awk '$2=="boot.img"{print $1}' "$CHECKSUM_FILE")
EXPECT_VENDOR=$(awk '$2=="vendor_boot.img"{print $1}' "$CHECKSUM_FILE")

[ -n "$EXPECT_BOOT" ] && [ "$ACT_BOOT" = "$EXPECT_BOOT" ] || { echo "FATAL: boot.img sha256 mismatch ($ACT_BOOT vs ${EXPECT_BOOT:-unset})"; exit 1; }
[ -n "$EXPECT_VENDOR" ] && [ "$ACT_VENDOR" = "$EXPECT_VENDOR" ] || { echo "FATAL: vendor_boot.img sha256 mismatch ($ACT_VENDOR vs ${EXPECT_VENDOR:-unset})"; exit 1; }

echo "target boot_a:        $ACT_BOOT  $BOOT_IMG"
echo "target vendor_boot_a: $ACT_VENDOR  $VENDOR_BOOT_IMG"
if [ "$FLASH_USERDATA" -eq 1 ]; then
    ACT_USERDATA=$(sha256sum "$USERDATA_IMG" | awk '{print $1}')
    EXPECT_USERDATA=$(awk '$2=="endimage-cand32-thermal-4k.img"{print $1}' "$CHECKSUM_FILE")
    [ -n "$EXPECT_USERDATA" ] && [ "$ACT_USERDATA" = "$EXPECT_USERDATA" ] || { echo "FATAL: userdata sha256 mismatch ($ACT_USERDATA vs ${EXPECT_USERDATA:-unset})"; exit 1; }
    echo "target userdata:      $ACT_USERDATA  $USERDATA_IMG"
fi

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

DEV=""
elapsed=0
while [ "$elapsed" -le "$WATCH_MAX" ]; do
    USB_18D1=$(lsusb 2>/dev/null | grep -i '18d1:' || true)
    DEV=$(fastboot devices 2>/dev/null | awk '/fastboot$/ {print $1; exit}')
    if [ -n "$DEV" ]; then
        echo "Found fastboot device at +${elapsed}s: $DEV ($USB_18D1)"
        break
    fi
    ADB_DEV=$(adb devices 2>/dev/null | awk '$2=="device" {print $1; exit}')
    if [ -n "$ADB_DEV" ]; then
        echo "ADB device $ADB_DEV detected at +${elapsed}s; rebooting into bootloader..."
        adb -s "$ADB_DEV" reboot bootloader || true
    elif [ "$WATCH_MAX" -gt 0 ] && [ -n "$USB_18D1" ]; then
        if nc -z -w 2 "$TARGET_IP" 22 >/dev/null 2>&1; then
            echo "SSH open on ${TARGET_IP} at +${elapsed}s; issuing reboot bootloader..."
            ssh -o ConnectTimeout=3 -o BatchMode=yes "user@${TARGET_IP}" 'echo warm | sudo tee /sys/kernel/reboot/mode >/dev/null 2>&1; sync && sudo systemctl reboot --reboot-argument=bootloader' || true
        elif nc -z -w 2 "$TARGET_IP" 23 >/dev/null 2>&1; then
            echo "Debug shell open on ${TARGET_IP}:23 at +${elapsed}s; issuing reboot bootloader..."
            printf "reboot bootloader\n" | nc -w 3 "$TARGET_IP" 23 || true
        fi
    fi
    [ "$elapsed" -eq "$WATCH_MAX" ] && break
    sleep "$WATCH_INTERVAL"
    elapsed=$((elapsed + WATCH_INTERVAL))
done

if [ -z "$DEV" ]; then
    echo "ERROR: No fastboot device present."
    exit 2
fi

PROD=$(get_fastboot_var product)
SER=$(get_fastboot_var serialno)
SLOT=$(get_fastboot_var current-slot)
UNLOCKED=$(get_fastboot_var unlocked)
SER_SHA=$(printf '%s' "$SER" | sha256sum | awk '{print $1}')
echo "Identity gate: product=${PROD:-none} serial_sha256=${SER_SHA:-none} current-slot=${SLOT:-none} unlocked=${UNLOCKED:-none}"

if [ "$PROD" != "$EXPECT_PRODUCT" ] || [ "$SER_SHA" != "$EXPECT_SERIAL_SHA256" ]; then
    echo "FATAL: Identity mismatch! Refusing to flash."
    exit 1
fi
if [ "$SLOT" != "a" ]; then
    echo "FATAL: current-slot='$SLOT' (expected 'a'); refusing without manual check."
    exit 1
fi

TARGET_DESC="boot_a+vendor_boot_a"
set -e
fastboot flash boot_a "$BOOT_IMG"
fastboot flash vendor_boot_a "$VENDOR_BOOT_IMG"
if [ "$FLASH_USERDATA" -eq 1 ]; then
    fastboot flash userdata "$USERDATA_IMG"
    TARGET_DESC="boot_a+vendor_boot_a+userdata"
fi
fastboot reboot
cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 0, "mode": "flashed", "target": "$TARGET_DESC", "serial_sha256": "$SER_SHA", "boot_sha256": "$ACT_BOOT", "vendor_boot_sha256": "$ACT_VENDOR"}
EOF
echo "=== FLASH cand32-thermal complete at $(date -Iseconds) ==="
