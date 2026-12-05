#!/usr/bin/env bash
# Documentation/gs101/tests/flash-cand30-all.sh
# Guarded full end-image flash & 18d1 watchdog script for raven (mb010):
#   - boot_a:        cand30-debug-shell/boot.img
#   - vendor_boot_a: cand30-debug-shell/vendor_boot.img (60s auto-continue debug-shell)
#   - userdata:      endimage-cand30-4k.img (4K GPT pmOS_boot + pmOS_root)
#
# Usage:
#   flash-cand30-all.sh [--check] [--watch SECONDS] [--interval SECONDS] [--no-userdata]
# Safety invariants:
#   - NEVER runs fastboot set_active, erase, oem lock/unlock, or writes any
#     protected partition (bootloader, radio, modem, efs, persist, vbmeta*, dtbo*, super).
#   - Enforces product=raven and serialno SHA256 identity gate before any flash.
set -u

MB010_ROOT="/home/gregor/phone-second-life-data/mb010"
CHECK_MODE=0
WATCH_MAX=15
WATCH_INTERVAL=5
FLASH_USERDATA=1

while [ $# -gt 0 ]; do
    case "$1" in
        --check|-c|--dry-run) CHECK_MODE=1; shift ;;
        --watch|-w) WATCH_MAX="${2:-300}"; shift 2 ;;
        --interval|-i) WATCH_INTERVAL="${2:-5}"; shift 2 ;;
        --no-userdata|--boot-only) FLASH_USERDATA=0; shift ;;
        *) shift ;;
    esac
done

RESULT_DIR="${RESULT_DIR:-${MB010_ROOT}/flash-scripts}"
mkdir -p "${RESULT_DIR}"
TS=$(date +%Y%m%d-%H%M%S)
LOG="${RESULT_DIR}/flash-cand30-all-${TS}.log"
RESULT_JSON="${RESULT_DIR}/flash-cand30-all-${TS}.json"

CAND30_DIR="${CAND30_DIR:-${MB010_ROOT}/cand-images/cand30-debug-shell}"
BOOT_IMG="${BOOT_IMG:-${CAND30_DIR}/boot.img}"
VENDOR_BOOT_IMG="${VENDOR_BOOT_IMG:-${CAND30_DIR}/vendor_boot.img}"
USERDATA_IMG="${USERDATA_IMG:-${MB010_ROOT}/image-snapshots/endimage-cand30-4k.img}"

EXPECT_BOOT="942c0551c9f7214262ecc9dd7303eb634d8a6fe6098868c16777ba5fc2059e83"
EXPECT_VENDOR="5400e318390a2e6c9bba73d7039e9dcd2fdae6b0f16b0c4636ffcb6dd906432a"
EXPECT_USERDATA="fb5c552e1247b482562138a202e4bfd4bcfc090826e1fc673cc53f401856cd5e"
EXPECT_PRODUCT="raven"
EXPECT_SERIAL_SHA256="8e9a5ee954b6824e99f551ff1d0283c1be7e0974f97ead2a6d21652356695020"
TARGET_IP="${TARGET_IP:-172.16.42.1}"

exec > >(tee -a "$LOG") 2>&1

echo "=== FLASH cand30-all start at $(date -Iseconds) (check_mode=${CHECK_MODE}, watch_max=${WATCH_MAX}s, interval=${WATCH_INTERVAL}s) ==="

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

echo "Polling fastboot/adb/lsusb (18d1) for max ${WATCH_MAX}s (interval=${WATCH_INTERVAL}s)..."
DEV=""
elapsed=0
while [ "$elapsed" -le "$WATCH_MAX" ]; do
    USB_18D1=$(lsusb 2>/dev/null | grep -i '18d1:' || true)
    DEV=$(fastboot devices 2>/dev/null | head -n1 || true)
    ADB_DEV=$(adb devices 2>/dev/null | awk 'NR>1 && NF>=2 && $2=="device" {print $0}' | head -n1 || true)
    if [ -n "$DEV" ]; then
        echo "Found fastboot device at +${elapsed}s: $DEV ($USB_18D1)"
        break
    fi
    if [ -n "$ADB_DEV" ]; then
        echo "Found ADB device at +${elapsed}s: $ADB_DEV; issuing adb reboot bootloader..."
        adb reboot bootloader || true
    elif [ -n "$USB_18D1" ]; then
        echo "Detected 18d1 USB device at +${elapsed}s: $USB_18D1"
        if nc -z -w 2 "$TARGET_IP" 22 >/dev/null 2>&1; then
            echo "SSH open on ${TARGET_IP}; issuing reboot bootloader..."
            ssh -o ConnectTimeout=3 -o BatchMode=yes "user@${TARGET_IP}" 'echo warm | sudo tee /sys/kernel/reboot/mode >/dev/null 2>&1; sync && sudo systemctl reboot --reboot-argument=bootloader' || true
        elif nc -z -w 2 "$TARGET_IP" 23 >/dev/null 2>&1; then
            echo "Debug shell open on ${TARGET_IP}:23; issuing reboot bootloader..."
            printf "reboot bootloader\n" | nc -w 3 "$TARGET_IP" 23 || true
        fi
    fi
    sleep "$WATCH_INTERVAL"
    elapsed=$((elapsed + WATCH_INTERVAL))
done

[ -n "$DEV" ] || { echo "TIMEOUT: No fastboot device within ${WATCH_MAX}s."; exit 2; }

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
TARGET_DESC="boot_a+vendor_boot_a"
if [ "$FLASH_USERDATA" -eq 1 ]; then
    fastboot flash userdata "$USERDATA_IMG" || exit 8
    TARGET_DESC="boot_a+vendor_boot_a+userdata"
fi

fastboot reboot || true

cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 0, "mode": "flashed", "target": "$TARGET_DESC", "serial_sha256": "$ACT_SERIAL_SHA256", "boot_sha256": "$ACT_BOOT", "vendor_boot_sha256": "$ACT_VENDOR", "status": "flashed_rebooted_waiting_ssh"}
EOF

echo "Waiting up to 150s for SSH at ${TARGET_IP}:22 (60s auto-continue + boot)..."
for i in $(seq 1 75); do
    if ssh -o ConnectTimeout=2 -o BatchMode=yes "user@${TARGET_IP}" 'true' >/dev/null 2>&1; then
        echo "PASS: SSH up after $((i * 2))s!"
        cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 0, "mode": "flashed", "target": "$TARGET_DESC", "serial_sha256": "$ACT_SERIAL_SHA256", "boot_sha256": "$ACT_BOOT", "vendor_boot_sha256": "$ACT_VENDOR", "status": "ssh_up"}
EOF
        exit 0
    fi
    sleep 2
done

cat <<EOF > "$RESULT_JSON"
{"timestamp": "$(date -Iseconds)", "flash_rc": 4, "mode": "flashed", "target": "$TARGET_DESC", "serial_sha256": "$ACT_SERIAL_SHA256", "boot_sha256": "$ACT_BOOT", "vendor_boot_sha256": "$ACT_VENDOR", "status": "flashed_rebooted_ssh_timeout"}
EOF
echo "WARNING: SSH did not open within 150s."
exit 4
