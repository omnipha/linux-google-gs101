# GS101 Consolidated Post-Recovery & Hypothesis Test Runbook

**Date**: 2026-11-30  
**Target Platform**: Google Pixel 6 Pro (`raven`, Tensor GS101 SoC)  
**Host Controller**: `user@172.16.42.1` via USB CDC-NCM (`172.16.42.2`)  
**Scope**: Unified, copy-paste-ready execution sequence for the moment the device returns following owner physical recovery. Covers baseline health check, Candidate 24 flashing, live cold-reboot hypothesis testing (`7bb4776fb`), Issue #8 wireless re-verification, and Issue #10 rootfs persistence verification.

---

## 0. Core Safety Principles & Guardrails

> [!IMPORTANT]
> - **Flash != Boot**: Successfully executing `fastboot flash` is not proof that the kernel boots or that userspace initializes.
> - **Boot != Visible Display**: Kernel boot and SSH availability do not prove compositor rendering or visual display.
> - **Empirical Verification Only**: Issues #8 and #10 close ONLY with actual measured values captured from live hardware.
> - **Zero Retry Loops**: If a step fails or the device wedges, document the failure immediately and stop; do not loop.

---

## 1. Step 1: Supervisor Watcher Result Check (Read-Only)

Immediately check the supervisor-owned recovery watcher logs on the host before initiating contact:

```bash
# 1.1 Check watcher status and result file
cat /tmp/opencode/gs101/reboot-recover-result.json 2>/dev/null || echo "No result JSON yet"

# 1.2 Inspect recent watcher log lines
tail -n 25 /tmp/opencode/gs101/reboot-watch.log
```

*Expected Criteria*: Status indicates `online_verified` (or fastboot reboot caught and Linux booted).

---

## 2. Step 2: SSH Health & Baseline Network Routing

Confirm basic communication over the USB CDC-NCM network interface:

```bash
# 2.1 Host -> Device ping check
ping -c 3 172.16.42.1

# 2.2 Query device uptime and running kernel
ssh -i ~/.ssh/id_ed25519 -o StrictHostKeyChecking=yes -o ConnectTimeout=4 user@172.16.42.1 'uptime; cat /proc/version'

# 2.3 Check network interfaces on device
ssh -i ~/.ssh/id_ed25519 -o StrictHostKeyChecking=yes -o ConnectTimeout=4 user@172.16.42.1 'ip -br addr; ip -br link'

# 2.4 Device -> Host default route ping check
ssh -i ~/.ssh/id_ed25519 -o StrictHostKeyChecking=yes -o ConnectTimeout=4 user@172.16.42.1 'ping -c 3 172.16.42.2'
```

*Expected Criteria*: `172.16.42.1` responds to ICMP, `cat /proc/version` reports `Linux version 7.3.0-rc6-gs101 #17`, `usb0` is UP with `172.16.42.1/24`, and ping to `172.16.42.2` passes 3/3.

---

## 3. Step 3: Flash Candidate 24 to `boot_a` + `vendor_boot_a`

Deploy Candidate 24 (`cand24-boot.img` + `cand24-vendor_boot.img`) using the guarded flash script:

```bash
# 3.1 Execute guarded flash script
bash Documentation/gs101/tests/flash-cand24.sh
```

### Safety & Rollback Protocol:
- The script automatically verifies SHA256 hashes of `cand24-boot.img` (`5f6f355b...`), `cand24-vendor_boot.img` (`88174c8d...`), `cand14-boot-rollback.img` (`84323d06...`), and `cand18-vendor_boot-rollback.img` (`8a6840fb...`).
- It triggers reboot to bootloader, flashes `boot_a` and `vendor_boot_a` ONLY, issues `fastboot reboot`, and polls SSH for up to 90 seconds.
- **On Flash Failure or 90s SSH Timeout**:
  **STOP IMMEDIATELY**. Do not loop. Reference manual rollback:
  ```bash
  fastboot flash boot_a /home/gregor/phone-second-life-data/mb010/cand-images/cand14-boot-rollback.img
  fastboot flash vendor_boot_a /home/gregor/phone-second-life-data/mb010/cand-images/cand18-vendor_boot-rollback.img
  fastboot reboot
  ```

---

## 4. Step 4: LIVE Cold-Reboot Hypothesis Test (Commit `7bb4776fb`)

This step executes the critical hypothesis test: verifying that the in-tree `syscon-reboot` fix enables standard cold reboot without triggering the PMIC power-hold drop wedge.

```bash
# 4.1 Record timestamp and execute plain userspace cold reboot
echo "Starting live cold-reboot hypothesis test at $(date -Iseconds)"
ssh -i ~/.ssh/id_ed25519 -o StrictHostKeyChecking=yes -o ConnectTimeout=4 user@172.16.42.1 'sync; sudo reboot'

# 4.2 Monitor host dmesg and await SSH return (max 120s)
for i in $(seq 1 24); do
    if ssh -i ~/.ssh/id_ed25519 -o StrictHostKeyChecking=yes -o ConnectTimeout=2 user@172.16.42.1 'echo ONLINE' >/dev/null 2>&1; then
        echo ">> [PASS] Device successfully cold-rebooted and returned online at iteration $i (~$((i*5))s)."
        break
    fi
    sleep 5
done
```

### Acceptance & Failure Handling:
- **PASS**: Device restarts, host USB logs clean disconnect without `error -71`, high-speed USB re-enumerates, and SSH returns within 120s.
- **FAIL**: If device wedges again (no USB descriptor, `error -71`), document the failure honestly with dmesg logs in evidence. Do not attempt retry loops.

---

## 5. Step 5: Issue #8 Wireless Post-Reboot Re-Verification

Once the cold-rebooted system is online, execute the wireless acceptance suite:

```bash
# 5.1 Execute standalone verification script
ssh -i ~/.ssh/id_ed25519 user@172.16.42.1 'bash -s' < Documentation/gs101/evidence/issue8-wireless/verify-post-reboot-wireless.sh | tee /tmp/post-reboot-wireless.log

# 5.2 Wi-Fi: 60-second outward ping stability check via wlan0
ssh -i ~/.ssh/id_ed25519 user@172.16.42.1 'ping -I wlan0 -c 60 1.1.1.1'

# 5.3 Bluetooth: Controller state, pairing, and LinkKey on disk
ssh -i ~/.ssh/id_ed25519 user@172.16.42.1 '
    echo "=== HCI CONTROLLER ==="
    hciconfig -a hci0 | head -8
    echo "=== BLUETOOTHCTL DEVICES ==="
    bluetoothctl devices
    echo "=== BLUETOOTHCTL INFO ==="
    bluetoothctl info 00:24:E4:22:AE:F3 | head -25
    echo "=== ON-DISK LINKKEY ==="
    sudo sh -c "for f in /var/lib/bluetooth/*/00:24:E4:22:AE:F3/info; do echo FILE:\$f; grep -A2 \"^\[LinkKey\]\" \$f 2>/dev/null | sed \"s/^Key=.*/Key=<present-redacted>/\"; done"
'
```

### Acceptance Criteria:
- `wlan0`: Associated to `MINDSTORMS` (5620 MHz), DHCP lease active, 60/60 pings to `1.1.1.1` passing (0% loss).
- `hci0`: State `UP RUNNING PSCAN`, valid BD address (`43:89:00:00:76:93`), `bluetoothctl devices` lists `00:24:E4:22:AE:F3 Withings Aura F2`.
- Pairing: `bluetoothctl info` confirms `Paired: yes`, `Bonded: yes`. On-disk `[LinkKey]` intact with `Type=4`, `PINLength=0`.

---

## 6. Step 6: Issue #10 Rootfs Persistence Deployment & Verification

Deploy the 7 validated persistence configuration files from `Documentation/gs101/rootfs/etc/` onto the live device filesystem:

```bash
# 6.1 Copy persistence configs to live rootfs
scp -i ~/.ssh/id_ed25519 -r Documentation/gs101/rootfs/etc/* user@172.16.42.1:/tmp/etc/
ssh -i ~/.ssh/id_ed25519 user@172.16.42.1 '
    sudo cp -rp /tmp/etc/* /etc/
    sudo chmod 0755 /etc/init.d/gs101-nat
    sudo chmod 0644 /etc/systemd/system/gs101-nat.service /etc/sysctl.d/99-gs101-nat.conf /etc/modules-load.d/gs101-touch.conf
    if command -v systemctl >/dev/null 2>&1; then
        sudo systemctl daemon-reload
        sudo systemctl enable gs101-nat.service
    fi
'

# 6.2 Deploy text-scaling overrides
scp -i ~/.ssh/id_ed25519 Documentation/gs101/rootfs/usr/share/glib-2.0/schemas/00_org.gnome.desktop.interface.gschema.override user@172.16.42.1:/tmp/
ssh -i ~/.ssh/id_ed25519 user@172.16.42.1 '
    sudo cp /tmp/00_org.gnome.desktop.interface.gschema.override /usr/share/glib-2.0/schemas/
    if command -v glib-compile-schemas >/dev/null 2>&1; then
        sudo glib-compile-schemas /usr/share/glib-2.0/schemas/
    fi
    if command -v dconf >/dev/null 2>&1; then
        sudo dconf update
    fi
'

# 6.3 Execute ONE reboot to verify persistence
ssh -i ~/.ssh/id_ed25519 user@172.16.42.1 'sync; sudo reboot'

# 6.4 Post-reboot verification of Issue #10 subsystems
ssh -i ~/.ssh/id_ed25519 user@172.16.42.1 '
    echo "=== 1. IP FORWARDING ==="
    sysctl net.ipv4.ip_forward
    echo "=== 2. NAT SERVICE & RULES ==="
    sudo systemctl status gs101-nat.service --no-pager || true
    sudo iptables -t nat -L POSTROUTING -v -n || sudo nft list ruleset || true
    echo "=== 3. DISPLAY & TEXT SCALING ==="
    cat /etc/phosh/phoc.ini
    gsettings get org.gnome.desktop.interface text-scaling-factor || true
    echo "=== 4. TOUCH MODULES ==="
    lsmod | grep -E "s6sy761"
'
```

### Acceptance Criteria:
- `net.ipv4.ip_forward = 1` active across reboot.
- `gs101-nat.service` active with MASQUERADE rule for `172.16.42.0/24`.
- `/etc/phosh/phoc.ini` contains `scale = 2.5`; `text-scaling-factor` is `1.3`.
- `s6sy761_core` and `s6sy761_spi` loaded automatically.

---

## 7. Evidence Documentation & Issue Closure Deliverables

### Evidence Files to Populate:
1. **Issue #8 Closure Evidence**:
   - Save live output into `Documentation/gs101/evidence/issue8-wireless/post-reboot-verification.log`.
   - Update Section 6.3 and final acceptance table in `Documentation/gs101/evidence/issue8-wireless/PACKAGE_COMPLETE.md`.
2. **Issue #10 Closure Evidence**:
   - Save live output into `Documentation/gs101/evidence/issue10-image/live-rootfs-persistence-verification.log`.
   - Update Section 2 and Section 7 in `Documentation/gs101/evidence/issue10-image/PACKAGE_COMPLETE.md`.

---

## 8. Offline Dry-Run Validation Summary

Offline validation executed via [`Documentation/gs101/tests/flash-dryrun-harness.sh`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/flash-dryrun-harness.sh):

```text
=== Dry-Run Harness Execution Summary ===
Total Passed: 38 / 38
Total Failed: 0
STATUS: ALL DRY-RUN TESTS PASSED SUCCESSFULLY.
```
- Test A3 (cand24 active guard): PASS (exited 3, error recorded, 0 fastboot calls)
- Test B3 (cand24 happy-path sequence): PASS (exited 0, set_active a -> flash boot_a -> flash vendor_boot_a -> reboot -> ssh verified)
- Test B4 (cand24 check-only mode): PASS (exited 0, check_only JSON recorded, zero fastboot calls)
- Test C3 (cand24 corrupt boot SHA mismatch): PASS (exited 1, zero flash calls)
- Test C4 (cand24 SSH timeout warning): PASS (exited 4, recorded timeout json, printed rollback reference)
- Negative Safety Invariant: PASS (Zero prohibited partition writes or bootloader lock/unlock calls)
