# Candidate 26 Post-Flash Restore Runbook (Issue #10)

**Date**: 2026-11-30  
**Target Hardware**: Google Pixel 6 Pro (`raven`, Google Tensor GS101 SoC)  
**Host Controller**: `user@172.16.42.1` via USB CDC-NCM (`172.16.42.2`)  
**Operating Baseline**: Candidate 26 (`cand26-boot.img` + `cand26-vendor_boot.img`)  
**Artifact Depot**: `/home/gregor/phone-second-life-data/mb010/cand-images/`  
**Rootfs Archive**: `/home/gregor/phone-second-life-data/mb010/cand-images/cand26-rootfs.tar.gz`  
**Module Target**: `/usr/lib/modules/7.3.0-rc6-gs101/extra/bcmdhd.ko` (SHA256: `6d3dc0a8...`)  

---

## 0. Purpose & Safety Directives

This runbook provides copy-paste commands and verification checks to restore the working postmarketOS userspace and wireless subsystem following a flash of Candidate 26 (`boot_a` / `vendor_boot_a`).

> [!IMPORTANT]
> - **Zero Secrets In Public Repos**: NetworkManager profile templates in the repository exclude the pre-shared key (PSK). The operator injects the PSK directly into the live device configuration.
> - **Deterministic Hashes**: All module binaries and rootfs configs must match the SHA256 hashes registered in `/home/gregor/phone-second-life-data/mb010/cand-images/SHA256SUMS`.
> - **Kernel 7.3.0-rc6-gs101 #17 Support**: The sysctl configuration strictly targets supported symbols (`kernel.panic=8`, `panic_on_rcu_stall=1`, `panic_on_oops=1`). Unsupported symbols (`softlockup_panic`, `hung_task_panic`) are omitted to avoid write failures.

---

## 1. Step 1: Pre-Flight USB & Kernel Verification

Confirm the target device has booted cleanly into the Candidate 26 kernel over USB CDC-NCM:

```bash
# 1.1 Host -> Target connectivity check
ping -c 3 172.16.42.1

# 1.2 Query kernel release and build version
ssh -o StrictHostKeyChecking=yes -o ConnectTimeout=5 user@172.16.42.1 'cat /proc/version'
```

*Verification Criteria*:
- Response shows `Linux version 7.3.0-rc6-gs101 #17`.
- Host CDC-NCM interface `172.16.42.2` communicates with `172.16.42.1` at 0% packet loss.

---

## 2. Step 2: Deploy Production Wi-Fi Module (`bcmdhd.ko`)

Deploy the roam-stabilized module `6d3dc0a8` to `/usr/lib/modules/7.3.0-rc6-gs101/extra/`:

```bash
# 2.1 Copy module binary from host storage to target staging
scp /home/gregor/phone-second-life-data/mb010/cand-images/cand26-bcmdhd.ko user@172.16.42.1:/tmp/bcmdhd.ko

# 2.2 Install to extra modules directory and rebuild module dependencies
ssh user@172.16.42.1 '
  sudo mkdir -p /usr/lib/modules/7.3.0-rc6-gs101/extra/ && \
  sudo cp /tmp/bcmdhd.ko /usr/lib/modules/7.3.0-rc6-gs101/extra/bcmdhd.ko && \
  sudo chown root:root /usr/lib/modules/7.3.0-rc6-gs101/extra/bcmdhd.ko && \
  sudo chmod 0644 /usr/lib/modules/7.3.0-rc6-gs101/extra/bcmdhd.ko && \
  sudo depmod -a && \
  rm -f /tmp/bcmdhd.ko
'
```

*Verification Command*:
```bash
ssh user@172.16.42.1 'sha256sum /usr/lib/modules/7.3.0-rc6-gs101/extra/bcmdhd.ko'
```
*Expected Output*:
```text
6d3dc0a87fc83e1d34b81ec94782a16d80eb3c15e5be2e9733103e2d1b3a01c9  /usr/lib/modules/7.3.0-rc6-gs101/extra/bcmdhd.ko
```

---

## 3. Step 3: Module Reload & `wlan0` Enumeration

Reload the Broadcom FullMAC driver to attach the PCIe endpoint (`14e4:4441`):

```bash
# 3.1 Unload prior instance (if any) and load module
ssh user@172.16.42.1 '
  sudo rmmod bcmdhd 2>/dev/null || true
  sudo modprobe bcmdhd
'
```

*Verification Commands*:
```bash
# Check loaded driver module
ssh user@172.16.42.1 'lsmod | grep bcmdhd'

# Verify network interface presence
ssh user@172.16.42.1 'ip link show wlan0'
```
*Expected Output*:
- `bcmdhd` present in `lsmod`.
- `wlan0` interface exists with state `DOWN` or `UP`.

---

## 4. Step 4: NetworkManager Interface Filter & MINDSTORMS Profile

Configure NetworkManager to keep internal and CDC-NCM interfaces unmanaged, then install the pinned connection profile:

```bash
# 4.1 Deploy unmanaged interface filter (90-mb010.conf)
ssh user@172.16.42.1 'sudo tee /etc/NetworkManager/conf.d/90-mb010.conf > /dev/null << "EOF"
# Keep USB gadget networking and internal Broadcom auxiliary interfaces unmanaged
[keyfile]
unmanaged-devices=interface-name:usb0;interface-name:wlan1;interface-name:aware_nmi0;interface-name:radiotap0
EOF
sudo chmod 0644 /etc/NetworkManager/conf.d/90-mb010.conf
'

# 4.2 Deploy MINDSTORMS connection profile template (without PSK)
ssh user@172.16.42.1 'sudo tee /etc/NetworkManager/system-connections/MINDSTORMS.nmconnection > /dev/null << "EOF"
[connection]
id=MINDSTORMS
uuid=6b0c2656-11f8-4e89-b541-0b5c102b0c26
type=wifi
interface-name=wlan0

[wifi]
mode=infrastructure
ssid=MINDSTORMS
bssid=04:B4:FE:2A:4B:0E
band=a
powersave=2

[wifi-security]
key-mgmt=wpa-psk

[ipv4]
method=auto

[ipv6]
method=auto
EOF
sudo chmod 0600 /etc/NetworkManager/system-connections/MINDSTORMS.nmconnection
sudo chown root:root /etc/NetworkManager/system-connections/MINDSTORMS.nmconnection
'

# 4.3 Operator PSK Injection (Execute on live device with operator key)
# Replace <WLAN_PSK> with the operator network passphrase:
ssh user@172.16.42.1 'sudo nmcli connection modify MINDSTORMS wifi-sec.psk "<WLAN_PSK>"'

# 4.4 Reload and activate connection
ssh user@172.16.42.1 '
  sudo nmcli connection reload
  sudo nmcli connection up MINDSTORMS
'
```

*Verification Commands*:
```bash
# Check NetworkManager device states
ssh user@172.16.42.1 'nmcli -t -f DEVICE,STATE,CONNECTION device status'

# Check 802.11 link status
ssh user@172.16.42.1 'iw dev wlan0 link'
```
*Expected Output*:
- `wlan0:connected:MINDSTORMS`.
- `Connected to 04:b4:fe:2a:4b:0e`, `SSID: MINDSTORMS`, `freq: 5620`.

---

## 5. Step 5: Restore Hardened Self-Reset Sysctl

Install the panic and recovery timeout parameters (purged of unsupported `softlockup_panic` and `hung_task_panic` keys):

```bash
# 5.1 Write hardened sysctl configuration
ssh user@172.16.42.1 'sudo tee /etc/sysctl.d/90-mb010-selfreset.conf > /dev/null << "EOF"
# Reboot into PMIC recovery within 8s on panic / stall
kernel.panic = 8
kernel.panic_on_rcu_stall = 1
kernel.panic_on_oops = 1
EOF
sudo chmod 0644 /etc/sysctl.d/90-mb010-selfreset.conf
sudo sysctl -p /etc/sysctl.d/90-mb010-selfreset.conf
'
```

*Verification Command*:
```bash
ssh user@172.16.42.1 'sysctl kernel.panic kernel.panic_on_rcu_stall kernel.panic_on_oops'
```
*Expected Output*:
```text
kernel.panic = 8
kernel.panic_on_rcu_stall = 1
kernel.panic_on_oops = 1
```

---

## 6. Step 6: Restore Phoc Display Scale 2.5

Configure the Wayland compositor display scaling for the 1440x3120 high-DPI AMOLED panel:

```bash
# 6.1 Deploy phoc.ini configuration
ssh user@172.16.42.1 '
  sudo mkdir -p /etc/phosh/
  sudo tee /etc/phosh/phoc.ini > /dev/null << "EOF"
[output:Unknown-1]
scale = 2.5
EOF
  sudo chmod 0644 /etc/phosh/phoc.ini
'
```

*Verification Command*:
```bash
ssh user@172.16.42.1 'cat /etc/phosh/phoc.ini'
```
*Expected Output*:
```ini
[output:Unknown-1]
scale = 2.5
```

---

## 7. Step 7: Restore Persistent Host NAT & Modules-Load

Deploy persistent IP forwarding, NAT service, and touch drivers:

```bash
# 7.1 Deploy NAT sysctl configuration
ssh user@172.16.42.1 'sudo tee /etc/sysctl.d/99-gs101-nat.conf > /dev/null << "EOF"
net.ipv4.ip_forward = 1
EOF
sudo chmod 0644 /etc/sysctl.d/99-gs101-nat.conf
sudo sysctl -w net.ipv4.ip_forward=1
'

# 7.2 Deploy gs101-nat.service
ssh user@172.16.42.1 'sudo tee /etc/systemd/system/gs101-nat.service > /dev/null << "EOF"
[Unit]
Description=GS101 USB Gadget Default Route and DNS Persistence
After=network.target network-online.target
Wants=network.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/sbin/ip route replace default via 172.16.42.2 dev usb0

[Install]
WantedBy=multi-user.target
EOF
sudo chmod 0644 /etc/systemd/system/gs101-nat.service
sudo systemctl daemon-reload
sudo systemctl enable --now gs101-nat.service
'

# 7.3 Deploy touch module boot autoload
ssh user@172.16.42.1 'sudo tee /etc/modules-load.d/gs101-touch.conf > /dev/null << "EOF"
s6sy761_core
s6sy761_spi
EOF
sudo chmod 0644 /etc/modules-load.d/gs101-touch.conf
'
```

*Verification Commands*:
```bash
ssh user@172.16.42.1 '
  sysctl net.ipv4.ip_forward
  systemctl is-active gs101-nat.service
  cat /etc/modules-load.d/gs101-touch.conf
'
```
*Expected Output*:
- `net.ipv4.ip_forward = 1`
- `active`
- `s6sy761_core` and `s6sy761_spi` listed.

---

## 8. Alternative: Bulk Restoration from `cand26-rootfs.tar.gz`

As a single-command alternative to individual file deployment, all configurations and modules may be extracted directly from `cand26-rootfs.tar.gz`:

```bash
# 8.1 Transfer rootfs bundle from host storage to target
scp /home/gregor/phone-second-life-data/mb010/cand-images/cand26-rootfs.tar.gz user@172.16.42.1:/tmp/

# 8.2 Extract onto root filesystem and apply permissions
ssh user@172.16.42.1 '
  sudo tar -xzf /tmp/cand26-rootfs.tar.gz -C / && \
  sudo chmod 0600 /etc/NetworkManager/system-connections/MINDSTORMS.nmconnection && \
  sudo chown -R root:root /etc/NetworkManager/ /etc/phosh/ /etc/sysctl.d/ /etc/modules-load.d/ /etc/systemd/system/ /usr/lib/modules/7.3.0-rc6-gs101/ && \
  sudo depmod -a && \
  sudo sysctl --system && \
  sudo systemctl daemon-reload && \
  sudo systemctl enable --now gs101-nat.service && \
  rm -f /tmp/cand26-rootfs.tar.gz
'

# 8.3 Inject WLAN PSK and reload NetworkManager
ssh user@172.16.42.1 '
  sudo nmcli connection modify MINDSTORMS wifi-sec.psk "<WLAN_PSK>"
  sudo nmcli connection reload
  sudo nmcli connection up MINDSTORMS
'
```

---

## 9. Step 9: Consolidated Post-Restore Acceptance Gate

Run the complete verification sequence on the target to prove end-to-end functionality:

```bash
ssh user@172.16.42.1 '
echo "=== 1. Module SHA256 Check ==="
sha256sum /usr/lib/modules/7.3.0-rc6-gs101/extra/bcmdhd.ko

echo "=== 2. Interface Link State ==="
ip link show wlan0

echo "=== 3. 802.11 BSSID & Association ==="
iw dev wlan0 link

echo "=== 4. DHCP Address Assignment ==="
ip -br addr show wlan0

echo "=== 5. Local Gateway Ping (MINDSTORMS) ==="
ping -I wlan0 -c 5 192.168.178.1

echo "=== 6. External DNS Ping ==="
ping -I wlan0 -c 5 1.1.1.1

echo "=== 7. Firmware Trap Count ==="
dmesg | grep -i "trap\|dongle trap" || echo "Firmware traps: 0"
'
```

*Expected Acceptance Criteria*:
1. **Module Hash**: Exact match `6d3dc0a87fc83e1d34b81ec94782a16d80eb3c15e5be2e9733103e2d1b3a01c9`.
2. **Interface**: `wlan0` state `UP`.
3. **Association**: `SSID: MINDSTORMS`, `bssid: 04:b4:fe:2a:4b:0e`, `freq: 5620 MHz`.
4. **IP Address**: Valid DHCP IPv4 assigned on `wlan0`.
5. **Gateway Ping**: 5/5 packets received, `0.0% packet loss`.
6. **Internet Ping**: 5/5 packets received, `0.0% packet loss`.
7. **Firmware Traps**: 0 traps recorded.
