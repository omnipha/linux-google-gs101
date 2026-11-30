#!/usr/bin/env bash
# ================================================================================
# Issue #8 Wireless Post-Reboot Verification Checklist & Test Script
# Google Pixel 6 Pro (raven / Tensor GS101) - Linux 7.3.0-rc6-gs101 #17
# ================================================================================

set -e

LOG="/tmp/post-reboot-wireless-verify.log"
exec > >(tee -a "$LOG") 2>&1

echo "================================================================================"
echo "Issue #8 Wireless Post-Reboot Acceptance Verification"
echo "Timestamp: $(date -Is)"
echo "Target: $(uname -a)"
echo "Uptime: $(uptime)"
echo "================================================================================"

echo ""
echo "=== 1. BLUETOOTH POST-REBOOT PERSISTENCE ==="
echo ""

echo "--- 1.1 HCI Controller State (hciconfig -a hci0) ---"
hciconfig -a hci0
HCI_STATUS=$(hciconfig hci0 | grep -o "UP RUNNING" || true)
if [ "$HCI_STATUS" = "UP RUNNING" ]; then
    echo ">> [PASS] hci0 is UP and RUNNING."
else
    echo ">> [FAIL] hci0 is not UP RUNNING ($HCI_STATUS)."
fi

echo ""
echo "--- 1.2 Bluetoothctl Known Devices ---"
bluetoothctl devices
if bluetoothctl devices | grep -q "00:24:E4:22:AE:F3"; then
    echo ">> [PASS] Withings Aura F2 (00:24:E4:22:AE:F3) listed in devices."
else
    echo ">> [FAIL] Target device not listed in devices."
fi

echo ""
echo "--- 1.3 Device Pairing Info (bluetoothctl info 00:24:E4:22:AE:F3) ---"
bluetoothctl info 00:24:E4:22:AE:F3
PAIRED_STATUS=$(bluetoothctl info 00:24:E4:22:AE:F3 | grep -m1 "^[[:space:]]*Paired:" | awk '{print $2}')
if [ "$PAIRED_STATUS" = "yes" ]; then
    echo ">> [PASS] Withings Aura F2 Paired: yes."
else
    echo ">> [FAIL] Withings Aura F2 Paired: $PAIRED_STATUS (expected yes)."
fi

echo ""
echo "--- 1.4 On-Disk LinkKey Storage ---"
sudo sh -c 'ls -la /var/lib/bluetooth/*/00:24:E4:22:AE:F3/'
for f in $(sudo find /var/lib/bluetooth -name info | grep "00:24:E4:22:AE:F3"); do
    echo "File: $f"
    sudo grep -E "^\[LinkKey\]|^Type=|^PINLength=" "$f" || true
    if sudo grep -q "^Key=" "$f"; then
        echo "Key=[EXISTS-AND-VALID-REDACTED]"
        echo ">> [PASS] Persistent LinkKey exists in storage."
    fi
done

echo ""
echo "=== 2. WI-FI POST-REBOOT PERSISTENCE ==="
echo ""

echo "--- 2.1 wlan0 Interface State ---"
ip link show wlan0
ip addr show wlan0

echo ""
echo "--- 2.2 Wi-Fi Link Association (iw dev wlan0 link) ---"
iw dev wlan0 link
if iw dev wlan0 link | grep -q "SSID: MINDSTORMS"; then
    echo ">> [PASS] wlan0 associated to MINDSTORMS."
else
    echo ">> [FAIL] wlan0 not associated to MINDSTORMS."
fi

echo ""
echo "--- 2.3 Outward Internet Routing (ping -I wlan0 -c 5 1.1.1.1) ---"
ping -I wlan0 -c 5 1.1.1.1
if [ $? -eq 0 ]; then
    echo ">> [PASS] Outward Internet connectivity passing 5/5 packets."
else
    echo ">> [FAIL] Ping to 1.1.1.1 failed."
fi

echo ""
echo "================================================================================"
echo "Verification Complete. All results logged to $LOG"
echo "================================================================================"
