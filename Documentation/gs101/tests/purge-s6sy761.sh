#!/usr/bin/env bash
# purge-s6sy761.sh - Idempotent Post-Flash Hardening & Legacy s6sy761 Touchscreen Purge
# Blacklists and purges legacy Samsung s6sy761 drivers to prevent bus contention on spi0.0 (Issue #10).
# NOTE: DO NOT EXECUTE WHILE DEVICE IS OFFLINE OR WITHOUT OPERATOR AUTHORIZATION.
set -euo pipefail

TARGET_HOST="${TARGET_HOST:-172.16.42.1}"
TARGET_USER="${TARGET_USER:-user}"
KERNEL_VER="${KERNEL_VER:-7.3.0-rc6-gs101}"

KNOWN_HOSTS_FILE="${KNOWN_HOSTS_FILE:-/home/gregor/phone-second-life-data/mb010/deploy-harden/ssh/known_hosts}"
if [ ! -f "${KNOWN_HOSTS_FILE}" ] && [ -f "/tmp/opencode/gs101/issue4/known_hosts" ]; then
    KNOWN_HOSTS_FILE="/tmp/opencode/gs101/issue4/known_hosts"
fi

SSH_OPTS="-i ~/.ssh/id_ed25519 -o UserKnownHostsFile=${KNOWN_HOSTS_FILE} -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=3"

echo "=== Google Tensor GS101 Legacy Touch Driver Purge (s6sy761) ==="
echo "Target: ${TARGET_USER}@${TARGET_HOST}"
echo "Kernel: ${KERNEL_VER}"

# Precondition check: Device must be reachable over SSH
if ! ping -c 1 -W 2 "${TARGET_HOST}" >/dev/null 2>&1; then
    echo "ERROR: Target ${TARGET_HOST} unreachable via ping. Precondition failed." >&2
    exit 1
fi

if ! ssh $SSH_OPTS "${TARGET_USER}@${TARGET_HOST}" "true" 2>/dev/null; then
    echo "ERROR: Target ${TARGET_HOST} SSH connection failed. Precondition failed." >&2
    exit 1
fi

echo "--> Connecting to target to execute idempotent s6sy761 purge ..."

ssh $SSH_OPTS "${TARGET_USER}@${TARGET_HOST}" 'bash -s' << 'REMOTE_EOF'
set -euo pipefail

echo "[1/5] Checking currently loaded touchscreen kernel modules ..."
LOADED_S6SY=$(lsmod | grep -E "s6sy761" || true)
if [ -n "${LOADED_S6SY}" ]; then
    echo "  Found active s6sy761 modules:"
    echo "${LOADED_S6SY}"
    echo "  Unloading s6sy761 modules ..."
    sudo rmmod s6sy761_i2c 2>/dev/null || true
    sudo rmmod s6sy761_spi 2>/dev/null || true
    sudo rmmod s6sy761_core 2>/dev/null || true
else
    echo "  Clean: No s6sy761 modules currently loaded."
fi

echo "[2/5] Deploying /etc/modprobe.d/blacklist-s6sy761.conf ..."
sudo mkdir -p /etc/modprobe.d
cat << 'CONF_EOF' | sudo tee /etc/modprobe.d/blacklist-s6sy761.conf >/dev/null
# GS101 raven touchscreen driver hardening (Issue #10)
# Raven hardware uses Samsung sec_ts on spi0.0 ("sec,sec_ts").
# Prevent legacy s6sy761 drivers from competing for the SPI/I2C bus.
blacklist s6sy761_core
blacklist s6sy761_i2c
blacklist s6sy761_spi
install s6sy761_core /bin/true
install s6sy761_i2c /bin/true
install s6sy761_spi /bin/true
CONF_EOF
sudo chmod 0644 /etc/modprobe.d/blacklist-s6sy761.conf
echo "  Blacklist file written successfully."

echo "[3/5] Quarantining legacy module binaries on rootfs ..."
MOD_DIR="/lib/modules/$(uname -r)/kernel/drivers/input/touchscreen"
QUARANTINE_DIR="${MOD_DIR}/.disabled-s6sy761"

if [ -d "${MOD_DIR}" ]; then
    FOUND_FILES=$(find "${MOD_DIR}" -maxdepth 1 -name "s6sy761*.ko*" 2>/dev/null || true)
    if [ -n "${FOUND_FILES}" ]; then
        echo "  Found legacy module files. Moving to ${QUARANTINE_DIR} ..."
        sudo mkdir -p "${QUARANTINE_DIR}"
        for f in ${FOUND_FILES}; do
            sudo mv -f "$f" "${QUARANTINE_DIR}/"
            echo "    Quarantined: $(basename "$f")"
        done
    else
        echo "  Clean: No s6sy761 module files in ${MOD_DIR}."
    fi
else
    echo "  Notice: ${MOD_DIR} not found on target rootfs."
fi

echo "[4/5] Regenerating module dependency index via depmod -a ..."
sudo depmod -a
echo "  depmod completed."

echo "[5/5] Verifying touch controller state (sec_touch on spi0.0) ..."
if lsmod | grep -q "sec_touch"; then
    echo "  [PASS] sec_touch module is actively loaded."
else
    echo "  [INFO] sec_touch not currently loaded. Attempting modprobe sec_touch ..."
    sudo modprobe sec_touch 2>/dev/null || true
    if lsmod | grep -q "sec_touch"; then
        echo "  [PASS] sec_touch loaded successfully."
    else
        echo "  [WARN] sec_touch not loaded via modprobe. Check dmesg or initramfs."
    fi
fi

# Check input devices
echo "Active input touch devices:"
grep -H "" /sys/class/input/input*/name 2>/dev/null | grep -i -E "sec_ts|touch" || echo "  (none detected in sysfs)"

echo "=== s6sy761 Purge Completed Successfully ==="
REMOTE_EOF

echo "Verification & purge completed."
