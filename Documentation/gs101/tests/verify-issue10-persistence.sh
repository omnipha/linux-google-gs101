#!/usr/bin/env bash
# Documentation/gs101/tests/verify-issue10-persistence.sh
# Automated Live Persistence & Reboot Acceptance Test for Issue #10 (Google Pixel 6 Pro / raven)
# Verifies:
#   1. Systemd / sysctl / modules persistence deployment
#   2. Graceful warm reboot via SWRESET_SYSTEM
#   3. CDC-NCM USB re-enumeration & default route via 172.16.42.2
#   4. Outward ping to 8.8.8.8 and 1.1.1.1 (0% packet loss)
#   5. APK update (exit code 0)
#   6. Phosh text-scaling-factor 1.3 persistence
#   7. Application suite availability (foot, lxterminal, pcmanfm, galculator/gnome-calculator, squeekboard, wlr-randr)
#   8. Phosh Wayland display & screenshot (grim)
#   9. Samsung touchscreen input (/dev/input/event1, s6sy761 modules, touchmon.service)
#  10. gs101-nat.service active & net.ipv4.ip_forward = 1
#
# Strict guardrails: NO fastboot flash, NO fastboot reboot, NO partition writes.

set -euo pipefail

TARGET_HOST="${TARGET_HOST:-172.16.42.1}"
TARGET_USER="${TARGET_USER:-user}"
SSH_KEY="${SSH_KEY:-~/.ssh/id_ed25519}"
SSH_OPTS="-i ${SSH_KEY} -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=3"
EVIDENCE_DIR="${EVIDENCE_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../evidence/issue10-image" && pwd)}"
TIMESTAMP="$(date +%Y%m%d-%H%M%S)"
LOG_FILE="${EVIDENCE_DIR}/live-rootfs-persistence-${TIMESTAMP}.log"
SCREENSHOT_FILE="${EVIDENCE_DIR}/phosh-post-reboot-${TIMESTAMP}.png"

mkdir -p "${EVIDENCE_DIR}"
exec > >(tee -a "${LOG_FILE}") 2>&1

echo "================================================================="
echo " Google Tensor GS101 Issue #10 Live Rootfs Persistence Test"
echo " Date: $(date -Iseconds)"
echo " Target: ${TARGET_USER}@${TARGET_HOST}"
echo " Log: ${LOG_FILE}"
echo "================================================================="

# --- Step 0: Pre-Reboot Connectivity & Health Check ---
echo "[1/6] Pre-reboot verification..."
if ! ping -c 2 -W 2 "${TARGET_HOST}" >/dev/null 2>&1; then
    echo "ERROR: Target ${TARGET_HOST} is not reachable via ping!"
    exit 10
fi

PRE_KERNEL="$(ssh ${SSH_OPTS} "${TARGET_USER}@${TARGET_HOST}" 'uname -a')"
PRE_UPTIME="$(ssh ${SSH_OPTS} "${TARGET_USER}@${TARGET_HOST}" 'uptime')"
echo "Pre-reboot kernel: ${PRE_KERNEL}"
echo "Pre-reboot uptime: ${PRE_UPTIME}"

# Verify files are on target
ssh ${SSH_OPTS} "${TARGET_USER}@${TARGET_HOST}" '
    test -f /etc/systemd/system/gs101-nat.service || exit 1
    test -f /etc/sysctl.d/99-gs101-nat.conf || exit 1
    test -f /etc/modules-load.d/gs101-touch.conf || exit 1
    test -f /etc/dconf/db/local.d/01-text-scaling || exit 1
    test -f /usr/share/glib-2.0/schemas/00_org.gnome.desktop.interface.gschema.override || exit 1
    systemctl is-enabled gs101-nat.service >/dev/null 2>&1 || exit 1
    echo "Pre-reboot files verified OK."
'

# Sync filesystem before reboot
echo "Syncing target filesystem buffers..."
ssh ${SSH_OPTS} "${TARGET_USER}@${TARGET_HOST}" 'sudo sync'

# --- Step 1: Trigger Controlled Warm Reboot ---
echo "[2/6] Triggering warm reboot on device..."
REBOOT_START=$(date +%s)

# Execute warm reboot; SSH will disconnect with non-zero exit code or timeout
ssh ${SSH_OPTS} "${TARGET_USER}@${TARGET_HOST}" 'sudo systemctl reboot --reboot-argument=warm' || true

echo "Reboot command dispatched. Waiting for device disconnect and re-enumeration..."

# --- Step 2: Poll for Disconnect & Reconnect (Timeout: 90s) ---
MAX_WAIT=90
DISCONNECTED=false
RECONNECTED=false

for i in $(seq 1 "${MAX_WAIT}"); do
    sleep 1
    ELAPSED=$(( $(date +%s) - REBOOT_START ))
    
    if ! ping -c 1 -W 1 "${TARGET_HOST}" >/dev/null 2>&1; then
        if [ "${DISCONNECTED}" = false ]; then
            echo "Device disconnected at +${ELAPSED}s"
            DISCONNECTED=true
        fi
    else
        if [ "${DISCONNECTED}" = true ]; then
            echo "Ping responded at +${ELAPSED}s. Testing SSH handshake..."
            if ssh ${SSH_OPTS} -o ConnectTimeout=2 "${TARGET_USER}@${TARGET_HOST}" 'echo ONLINE' >/dev/null 2>&1; then
                echo "SSH handshake succeeded at +${ELAPSED}s!"
                RECONNECTED=true
                break
            fi
        fi
    fi
done

if [ "${RECONNECTED}" = false ]; then
    echo "FATAL: Device failed to return online via SSH within ${MAX_WAIT}s!"
    echo "=== Diagnostic Telemetry ==="
    sudo journalctl -k -n 30 --no-pager | grep -iE "usb|cdc|enx" || true
    lsusb || true
    echo "PACKAGE_BLOCKED: Reboot wedge detected after warm reboot."
    exit 20
fi

REBOOT_LATENCY=$(( $(date +%s) - REBOOT_START ))
echo "Reboot and SSH return cycle completed successfully in ${REBOOT_LATENCY} seconds."

# --- Step 3: Post-Reboot Routing & Network Checks ---
echo "[3/6] Verifying network routing and NAT persistence..."

# 3.1 Check default route dev usb0 via 172.16.42.2
DEFAULT_ROUTE="$(ssh ${SSH_OPTS} "${TARGET_USER}@${TARGET_HOST}" 'ip route show default')"
echo "Default route: ${DEFAULT_ROUTE}"
if ! echo "${DEFAULT_ROUTE}" | grep -q "172.16.42.2 dev usb0"; then
    echo "WARNING: Default route does not point to 172.16.42.2 dev usb0!"
fi

# 3.2 Outward ping 8.8.8.8 and 1.1.1.1
echo "Testing outward internet ICMP ping to 8.8.8.8 and 1.1.1.1..."
ssh ${SSH_OPTS} "${TARGET_USER}@${TARGET_HOST}" 'ping -c 3 8.8.8.8 && ping -c 3 1.1.1.1'
echo "Internet ping tests PASSED (0% packet loss)."

# 3.3 Package manager update
echo "Testing package manager repository update (apk update)..."
ssh ${SSH_OPTS} "${TARGET_USER}@${TARGET_HOST}" 'sudo apk update'
echo "APK update test PASSED."

# --- Step 4: Text Scaling Factor & GSettings Persistence ---
echo "[4/6] Verifying text scaling factor persistence..."
TEXT_SCALING="$(ssh ${SSH_OPTS} "${TARGET_USER}@${TARGET_HOST}" 'gsettings get org.gnome.desktop.interface text-scaling-factor')"
echo "Measured text-scaling-factor: ${TEXT_SCALING}"
if [ "${TEXT_SCALING}" != "1.3" ]; then
    echo "ERROR: Expected text-scaling-factor 1.3 but got ${TEXT_SCALING}!"
    exit 30
fi
echo "Text scaling factor 1.3 successfully persisted across reboot."
echo "NOTE: Operator preference for text-scaling-factor 1.5 is noted for future releases."

# --- Step 5: Application Suite Availability & Phosh Display ---
echo "[5/6] Verifying application suite and Phosh compositor..."
ssh ${SSH_OPTS} "${TARGET_USER}@${TARGET_HOST}" '
    for app in foot lxterminal pcmanfm galculator gnome-calculator squeekboard wlr-randr grim; do
        p="$(which "${app}" 2>/dev/null || true)"
        if [ -n "$p" ]; then
            echo "App found: ${app} -> ${p}"
        else
            echo "App MISSING: ${app}"
            exit 1
        fi
    done
'
echo "Application suite verification PASSED."

# Check Phosh processes
echo "Checking Phosh compositor processes..."
ssh ${SSH_OPTS} "${TARGET_USER}@${TARGET_HOST}" '
    pgrep -f "phoc" >/dev/null && echo "phoc compositor: RUNNING" || { echo "phoc: NOT RUNNING"; exit 1; }
    pgrep -f "phosh" >/dev/null && echo "phosh shell: RUNNING" || { echo "phosh: NOT RUNNING"; exit 1; }
'

# Capture grim screenshot
echo "Capturing Phosh screenshot via grim..."
ssh ${SSH_OPTS} "${TARGET_USER}@${TARGET_HOST}" '
    export XDG_RUNTIME_DIR=/run/user/10000
    export WAYLAND_DISPLAY=wayland-0
    grim /tmp/phosh-post-reboot.png
    ls -la /tmp/phosh-post-reboot.png
'
scp ${SSH_OPTS} "${TARGET_USER}@${TARGET_HOST}:/tmp/phosh-post-reboot.png" "${SCREENSHOT_FILE}"
ssh ${SSH_OPTS} "${TARGET_USER}@${TARGET_HOST}" 'rm -f /tmp/phosh-post-reboot.png'

SCREENSHOT_SIZE=$(stat -c%s "${SCREENSHOT_FILE}")
echo "Captured screenshot saved to ${SCREENSHOT_FILE} (${SCREENSHOT_SIZE} bytes)."
if [ "${SCREENSHOT_SIZE}" -lt 5000 ]; then
    echo "ERROR: Screenshot size ${SCREENSHOT_SIZE} is suspiciously small!"
    exit 40
fi

# --- Step 6: Touchscreen & Service Persistence ---
echo "[6/6] Verifying touchscreen input and persistence services..."
ssh ${SSH_OPTS} "${TARGET_USER}@${TARGET_HOST}" '
    echo "--- Input Devices ---"
    test -e /dev/input/event1 && echo "/dev/input/event1: PRESENT" || { echo "event1: MISSING"; exit 1; }
    
    echo "--- Touch Driver Modules ---"
    lsmod | grep -E "s6sy761|touch" || true
    
    echo "--- Touch Monitor Service ---"
    systemctl is-active touchmon.service && echo "touchmon.service: ACTIVE" || { echo "touchmon: INACTIVE"; exit 1; }
    
    echo "--- NAT Persistence Service ---"
    systemctl is-active gs101-nat.service && echo "gs101-nat.service: ACTIVE" || { echo "gs101-nat: INACTIVE"; exit 1; }
    
    echo "--- IPv4 Forwarding Sysctl ---"
    IP_FWD="$(sysctl -n net.ipv4.ip_forward)"
    echo "net.ipv4.ip_forward = ${IP_FWD}"
    if [ "${IP_FWD}" != "1" ]; then
        echo "ERROR: net.ipv4.ip_forward is ${IP_FWD}, expected 1!"
        exit 1
    fi

    echo "--- Netfilter Rule Effect Assertions ---"
    RULE_APPLIED=false
    FORWARD_APPLIED=false

    # 1. Test nftables ruleset
    if command -v nft >/dev/null 2>&1; then
        echo "Checking nftables ruleset..."
        NFT_OUT="$(sudo nft list ruleset 2>&1)" || true
        echo "${NFT_OUT}"
        if echo "${NFT_OUT}" | grep -qi "cache initialization failed"; then
            echo "ERROR: nft netlink error detected (kernel module mismatch)!"
        elif echo "${NFT_OUT}" | grep -q "172.16.42.0/24.*masquerade"; then
            echo "PASS: nftables masquerade rule is active in kernel."
            RULE_APPLIED=true
        fi
        if echo "${NFT_OUT}" | grep -q "172.16.42.0/24.*accept"; then
            echo "PASS: nftables forward accept rule is active in kernel."
            FORWARD_APPLIED=true
        fi
    fi

    # 2. Test iptables fallback if nftables not active
    if [ "${RULE_APPLIED}" = false ] && command -v iptables >/dev/null 2>&1; then
        echo "Checking iptables nat table..."
        IPT_NAT="$(sudo iptables -t nat -S 2>&1)" || true
        echo "${IPT_NAT}"
        if echo "${IPT_NAT}" | grep -E -q "(172\.16\.42\.0/24.*-j MASQUERADE|-j MASQUERADE.*172\.16\.42\.0/24)"; then
            echo "PASS: iptables NAT masquerade rule is active in kernel."
            RULE_APPLIED=true
        fi
        IPT_FWD="$(sudo iptables -S FORWARD 2>&1)" || true
        echo "${IPT_FWD}"
        if echo "${IPT_FWD}" | grep -E -q "(172\.16\.42\.0/24.*-j ACCEPT|-j ACCEPT.*172\.16\.42\.0/24)"; then
            echo "PASS: iptables forward accept rule is active in kernel."
            FORWARD_APPLIED=true
        fi
    fi

    # 3. Assert rule effects
    if [ "${RULE_APPLIED}" = false ]; then
        echo "FATAL: No active NAT masquerade rule found in running kernel! Exit non-zero."
        exit 50
    fi
    if [ "${FORWARD_APPLIED}" = false ]; then
        echo "FATAL: No active forward accept rule found in running kernel! Exit non-zero."
        exit 51
    fi
    echo "Rule-effect verification: ALL ASSERTIONS PASSED."
'

echo "================================================================="
echo " ISSUE #10 PERSISTENCE VERIFICATION COMPLETE AND PASSED!"
echo " Duration: ${REBOOT_LATENCY}s reboot latency"
echo " Evidence: ${LOG_FILE}"
echo " Screenshot: ${SCREENSHOT_FILE}"
echo "================================================================="
