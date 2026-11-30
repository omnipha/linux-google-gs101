# GS101 First-Session Post-Recovery & Warm-Reboot Runbook

**Date**: 2026-11-30  
**Target**: Google Pixel 6 Pro (`raven`, Tensor GS101 SoC)  
**Host Controller**: `user@172.16.42.1` via USB CDC-NCM (`172.16.42.2`)  
**Scope**: Exact command sequence for the first SSH session following hardware button recovery from the PSCI/syscon reboot hang, covering immediate Issue #8 post-reboot re-verification and the warm-reboot validation test sequence.

---

## 1. Operational Context & Pre-Conditions

1. **Physical Recovery Event**:
   - Operator (Gregor) executes a physical button reset (**Power + Volume Down** held for ~10 seconds).
   - SoC exits PMIC power-hold drop state (`usb 1-1: error -71`), boots via U-Boot/ABL into postmarketOS (`7.3.0-rc6-gs101 #17`).
2. **Detection**:
   - Host supervisor watcher (`/tmp/opencode/gs101/reboot-watch.sh`) detects SSH availability, records initial telemetry, and writes `/tmp/opencode/gs101/reboot-recover-result.json`.
3. **Execution Guardrails**:
   - **Zero Flashing**: No fastboot flash, no partition writes, no modifications to bootloader/radio/modem/efs/persist.
   - **Zero Kernel Rebuilds**: Maintain running `7.3.0-rc6-gs101 #17` kernel and DTB (`cand23`).
   - **Work on `main` only**: Synchronize with `git pull --ff-only origin main` before edits and push verified commits to `origin/main`.

---

## 2. Phase 1: Environment & Guardrail Arming

Upon SSH connection to `user@172.16.42.1`, immediately verify kernel state and arm watchdog/panic handlers:

```bash
# 1.1 Verify boot parameters and uptime
uptime
uname -a
cat /proc/cmdline

# 1.2 Arm kernel self-reset and panic handlers (prevent unobservable stalls)
sudo sysctl -w kernel.panic=8 \
               kernel.panic_on_oops=1 \
               kernel.panic_on_rcu_stall=1 \
               kernel.softlockup_panic=1

# 1.3 Verify hardware watchdog device
ls -l /dev/watchdog*
sudo dmesg | grep -i watchdog | tail -5
```

---

## 3. Phase 2: Issue #8 Wireless Post-Reboot Verification Checklist

Execute the standalone verification script committed at [`verify-post-reboot-wireless.sh`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue8-wireless/verify-post-reboot-wireless.sh):

```bash
# Run standalone acceptance verification
bash /home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue8-wireless/verify-post-reboot-wireless.sh
```

### Manual Step-by-Step Verification Matrix:

| Step | Subsystem | Command | Expected Result | Acceptance Criteria |
| :--- | :--- | :--- | :--- | :--- |
| **2.1** | **Bluetooth Controller** | `hciconfig -a hci0` | `UP RUNNING PSCAN` | Controller active, firmware loaded |
| **2.2** | **Bluetooth Known Devices**| `bluetoothctl devices` | `Device 00:24:E4:22:AE:F3 Withings Aura F2` | Target device listed in BlueZ registry |
| **2.3** | **Bluetooth Pairing Info** | `bluetoothctl info 00:24:E4:22:AE:F3` | `Paired: yes`, `Bonded: yes`, `Trusted: yes` | Link keys successfully persisted across reboot |
| **2.4** | **On-Disk LinkKey** | `sudo grep -A2 "\[LinkKey\]" /var/lib/bluetooth/*/00:24:E4:22:AE:F3/info` | `[LinkKey]`, `Type=4`, `PINLength=0`, `Key=<present>` | LinkKey file intact on root filesystem |
| **2.5** | **Wi-Fi Association** | `iw dev wlan0 link` | `Connected to 04:b4:fe:2a:4b:0e`, `SSID: MINDSTORMS`, `freq: 5620` | Automatic 802.11 association established |
| **2.6** | **Wi-Fi IPv4 Lease** | `ip -br addr show wlan0` | `wlan0 UP 192.168.178.x/24` | DHCP lease active on local subnet |
| **2.7** | **Outward Connectivity** | `ping -I wlan0 -c 5 1.1.1.1` | `5 packets transmitted, 5 received, 0% packet loss` | Full bidirectional Internet routing |

Capture stdout and stderr into `Documentation/gs101/evidence/issue8-wireless/post-reboot-verification.log`.

---

## 4. Phase 3: Reboot Validation Sequence (Cold Reboot Fix & Warm Fallback)

### 4.1 Rationale & Problem Context
- Standard cold reboot (`reboot` or `systemctl reboot`) defaults to `reboot_mode = REBOOT_COLD` (`0`).
- In unpatched kernels (`7.3.0-rc6-gs101 #17`), `mode_bits[REBOOT_COLD]` is invalid (`.valid = false`), causing `syscon-reboot` (priority 192, preempting PSCI at 129) to fall through to `.catchall`.
- The unpatched `.catchall` targeted offset `0x3e9c` (`PAD_CTRL_PWR_HOLD`), mask `0x100`, value `0x0`—cutting PMIC Power Hold rather than asserting reset.
- Dropping Power Hold while USB VBUS remains powered puts the PMIC into an unrecoverable hung state (`usb 1-1: error -71`).
- In patched kernels (Commit `7bb4776fb`), `[REBOOT_COLD]` and `.catchall` both write `SWRESET_SYSTEM` (bit 1) to `SYSTEM_CONFIGURATION` (`0x3a00`), triggering a real SoC hardware reset.

### 4.2 Reboot Execution Policy

#### Scenario A: Current Unpatched Booted Kernel (`#17` currently running)
While running the unfixed kernel before new boot image deployment, bare `reboot` will wedge the device. Always use the warm-reboot fallback:
```bash
# Sync filesystem buffers
sync

# Execute warm reboot directly bypassing cold-reboot catchall
# REBOOT_WARM triggers offset 0x3a00 (SYSTEM_CONFIGURATION) bit 1 (SWRESET_SYSTEM)
sudo reboot -f warm
```
*Alternative via systemd*:
```bash
sudo systemctl reboot --reboot-argument=warm
```

#### Scenario B: After Flashing Patched Kernel Image (`7bb4776fb`)
Once the updated kernel (`Image.lz4`) containing the `syscon-reboot.c` fix is deployed:
The primary validation test is plain cold reboot:
```bash
# Sync filesystem buffers
sync

# Execute standard cold reboot (validates REBOOT_COLD -> SWRESET_SYSTEM fix)
sudo reboot
```

### 4.3 Observation & Success Criteria
1. Host `dmesg -w` shows:
   - USB NCM cleanly unregisters.
   - No `error -71` or `error -110`.
   - High-speed USB device re-enumerates cleanly within 15–25 seconds.
2. Device completes reboot into bootloader and launches Linux automatically.
3. SSH returns online at `172.16.42.1` without operator button intervention.
4. If plain `reboot` ever stalls on an unpatched kernel, `reboot -f warm` remains the proven operational fallback.

---

## 5. Phase 4: Commit & Issue #8 Closure

1. Commit post-reboot verification log to `Documentation/gs101/evidence/issue8-wireless/post-reboot-verification.log`.
2. Update Section 6.3 and final acceptance table in `Documentation/gs101/evidence/issue8-wireless/PACKAGE_COMPLETE.md`.
3. Stage and commit:
   ```bash
   git add Documentation/gs101/evidence/issue8-wireless/
   git commit -m "feat(wireless): verify reboot-persistent Wi-Fi and Bluetooth acceptance for Issue #8"
   git push origin main
   ```
4. Declare `PACKAGE_COMPLETE` for Issue #8 to supervisor to enable rotation to Issue #10.
