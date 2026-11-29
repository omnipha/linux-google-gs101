# Consolidated Flash-Day Runbook: Candidate 22 / Candidate 23 Bring-Up & GPU Verification

**Date**: 2026-11-29 00:45 CET
**Scope**: Unified single-file runbook executing the complete post-recovery and Flash-Day sequence for Google Tensor GS101 (`raven`, Pixel 6 Pro). Integrates Candidate 22 (`boot_a`, modular Panfrost GPU + PCIe) and Candidate 23 (`vendor_boot_a`, PCIe RC1 + USI16/UART16 Bluetooth DTB) with automated post-flash GPU verification, Bluetooth staging, and emergency rollback paths.
**Safety Invariant**: Strict single-writer rule. Rollback unit `cand14-rollback.service` (Main PID `1578596`, re-armed 2026-11-29 00:18:28 CET, cap expires 2026-11-30 00:18:28 CET) remains the sole authorized flash writer while armed. Flashing commands are strictly prepared and must NEVER be executed while the rollback unit is active or the device is offline.

---

## 1. Safety Invariants & Artifact Manifest

All artifacts are rooted in durable host storage under `/home/gregor/phone-second-life-data/mb010/` (see [durable-artifact-layout-20261128.md](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue10-image/durable-artifact-layout-20261128.md)):

> [!IMPORTANT]
> **Offline Dry-Run Verification**: The complete sequence of flashing commands, unit guards, and negative invariants (zero bootloader, vbmeta, or lock mutations) has been verified offline using isolated PATH shims in [flash-dryrun-harness.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/flash-dryrun-harness.sh). All 5 safety guards and single-writer idempotency of `rearm-cand14-after-cap.sh` have been offline verifiziert via Suite F. See [flash-dryrun-harness-20261128.md](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue11-gpu/flash-dryrun-harness-20261128.md) for full execution telemetry and audit logs.

```mermaid
flowchart TD
    subgraph Storage["Permanent Storage (/home/gregor/phone-second-life-data/mb010/)"]
        C22["cand-images/cand22-boot.img<br/>(SHA: 4c172f54...)"]
        C23["cand-images/cand23-vendor_boot.img<br/>(SHA: 1d3f3a7e...)"]
        R14["cand-images/cand14-boot-rollback.img<br/>(SHA: 84323d06...)"]
        R18["cand-images/cand18-vendor_boot-rollback.img<br/>(SHA: 8a6840fb...)"]
        GPU["deploy-harden/gpu-modules/<br/>(panfrost.ko + gpu-sched.ko)"]
    end
    subgraph Execution["Flash-Day Sequence"]
        P1["Phase 1: Host Network & SSH Probe"] --> P2{"Phase 2: Rollback Unit Status"}
        P2 -->|Inactive| P3["Phase 3: Flash cand22 + cand23"]
        P3 --> P4["Phase 4: Boot & Console Audit"]
        P4 --> P5["Phase 5: GPU Acceleration (verify-gpu.sh)"]
        P5 --> P6["Phase 6: Bluetooth & WLAN Staging (install-wlan.sh)"]
    end
    Storage -.-> Execution
```

| Partition | Image File | SHA-256 Checksum | Purpose |
| :--- | :--- | :--- | :--- |
| `boot_a` | `cand-images/cand22-boot.img` | `4c172f54ef5280c3bd63337613fd909f6695ab1d2c777f9913e658f05ca3fcf9` | Modular Panfrost (`=m`) + PCIe (`=m`) |
| `vendor_boot_a` | `cand-images/cand23-vendor_boot.img` | `1d3f3a7e2fa2759d656651673b2ea0c84d0f92c53ff9d3a2e4766d19f0424c9d` | PCIe RC1 + USI16/UART16 BT DTB |
| `boot_a` (Rollback) | `cand-images/cand14-boot-rollback.img` | `84323d06a8df3b2cdcc9e05ccba802951e123d4cf2bc28ba781358f69020de36` | Candidate 14 baseline known-good boot |
| `vendor_boot_a` (Rollback) | `cand-images/cand18-vendor_boot-rollback.img` | `8a6840fbbc2035862a46123f5b25539d1085903a16d38a8904bb2966142ac818` | Candidate 18 known-good vendor_boot |

---

## 2. Phase 1: Host Network Setup & SSH Connectivity Probe

When the operator forces the device on (or reboots from recovery), USB CDC-NCM (`18d1:d001`) registers on the host.

### Step 1.1: Configure Host Network Interface (`172.16.42.2/24`)
```bash
for iface in $(ip -o link show | awk -F': ' '{print $2}' | grep -E '^enx'); do
    sudo ip addr add 172.16.42.2/24 dev "$iface" 2>/dev/null || true
    sudo ip link set "$iface" up 2>/dev/null || true
done
```

### Step 1.2: Probe Target SSH Connectivity
```bash
ssh -i ~/.ssh/id_ed25519 \
    -o UserKnownHostsFile=/home/gregor/phone-second-life-data/mb010/deploy-harden/ssh/known_hosts \
    -o IdentitiesOnly=yes -o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=3 \
    user@172.16.42.1 'echo ONLINE'
```

---

## 3. Phase 2: Rollback Unit Status Verification & Single-Writer Mutual Exclusion

The rollback waiter unit (`cand14-rollback.service`) and the Flash-Day deployment tools (`flash-cand22.sh`, `flash-cand23.sh`) are mutually exclusive on the writer level:
- **Fastboot Race Priority**: As long as `cand14-rollback.service` is active, it continuously polls `fastboot devices` every 30 seconds. Upon the very first fastboot detection when the device is recovered, the **armed rollback wins** immediately: it executes `fastboot set_active a`, flashes `cand14-boot-rollback.img` (`84323d06...`) to `boot_a`, and reboots into known-good baseline Candidate 14.
- **Active Unit Rejection**: Both `flash-cand22.sh` and `flash-cand23.sh` enforce Guard 2 (`systemctl --user is-active cand14-rollback.service`). If the service is active, both scripts immediately abort with `flash_rc=3` and 0 fastboot calls.
- **No Action Required Prior to Return**: There is zero operational need or action required before the device physically returns.
- **Supervisor/Owner-Gated Decision**: The decision whether to allow automatic recovery via Candidate 14 rollback or to disarm the unit (`systemctl --user stop cand14-rollback.service`) for direct Candidate 22/23 flashing is strictly gated by operator/supervisor authorization after physical device power-on.
- **Host-Reboot-Fall**: Wurde der Host vor der Geräte-Rückkehr neu gestartet, existiert die transiente systemd-Unit nicht mehr. Vor der physischen Recovery-Aktion des Owners muss `/home/gregor/phone-second-life-data/mb010/flash-scripts/rearm-cand14-after-cap.sh` ausgeführt werden, damit der armed Rollback scharf ist. Nach `/tmp`-Verlust greifen Guard 3/4 vacuously (keine Altdaten), während Guard 5 die kryptographische Integrität des Rollback-Skripts trägt.

Before any manual flash command is executed, verify whether the single-writer rollback unit is inactive:

```bash
systemctl --user is-active cand14-rollback.service
```
- **Prerequisite for Flash-Day Flashing**: Output **MUST** be `inactive`.
- If output is `active` (PID 1578596, cap 2026-11-30 00:18:28 CET), **STOP IMMEDIATELY**. Do not run flash scripts while the rollback unit is armed.

---

## 4. Phase 3: Consolidated Flashing (`cand22` + `cand23`)

Flashing is executed via the hardened script [Documentation/gs101/evidence/issue8-wireless/flash-cand23.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue8-wireless/flash-cand23.sh):

```bash
/home/gregor/phone-second-life-data/mb010/flash-scripts/flash-cand23.sh
```

**Actions Performed by Script**:
1. Verifies SHA-256 hashes of `cand22-boot.img`, `cand23-vendor_boot.img`, `cand14-boot-rollback.img`, and `cand18-vendor_boot-rollback.img`.
2. Connects via SSH and requests reboot to bootloader (`sudo reboot bootloader`).
3. Waits for fastboot device (timeout 30s).
4. Sets slot `a` active: `fastboot set_active a`.
5. Flashes boot partition: `fastboot flash boot_a cand22-boot.img`.
6. Flashes vendor_boot partition: `fastboot flash vendor_boot_a cand23-vendor_boot.img`.
7. Reboots into Linux: `fastboot reboot`.

---

## 5. Phase 4: Boot & Console Verification

Following reboot, verify the candidate baseline over SSH:

```bash
# 1. Kernel release (must be exact 7.3.0-rc6-gs101 without '+')
uname -r

# 2. Kernel command line (must preserve console=tty0)
cat /proc/cmdline

# 3. Active system consoles
cat /proc/consoles
# Expected: tty0 -WU

# 4. Display framebuffer node
ls -la /dev/fb0
```

### s6sy761-Entfernung (Post-Flash-Haerteschritt)
Nach erfolgreichem SSH-Up und VOR allen GPU-/WLAN-Schritten das Skript direkt auf dem geflashten Rootfs ausführen:
```bash
sudo Documentation/gs101/tests/remove-s6sy-from-rootfs.sh /
```
Das Skript bereinigt physische `s6sy761*.ko.zst`-Module, schreibt `/etc/modprobe.d/gs101-no-s6sy761.conf` und verifiziert per `depmod`, dass `modules.alias` und `modules.dep` frei von `s6sy761` sind.
Hintergrund: Historische Treiberreste im geflashten Rootfs können zu udev-Konflikten auf `spi0.0` (`sec,sec_ts`) führen.
*Hinweis: Bis zu einem sauberen Rootfs-Image-Rebuild verbleiben die Altlasten im Image; dieser Skript-Schritt ist zwingende Pflicht.*

---

## 6. Phase 5: GPU Acceleration & Post-Flash Verification

Execute the dedicated verification suite [Documentation/gs101/tests/verify-gpu.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/verify-gpu.sh):

```bash
Documentation/gs101/tests/verify-gpu.sh
```

**Step-by-Step Actions**:
1. **Module Insertion**:
   - `sudo insmod /tmp/gpu-sched.ko` (DRM GPU scheduler)
   - `sudo insmod /tmp/panfrost.ko` (Panfrost driver with Mali-G78 0x9002 + AArch64 MMU quirk)
2. **Device Node & Dmesg Audit**:
   - Confirm `/dev/dri/renderD128` is created.
   - Check `dmesg | grep -i panfrost` confirms `mali-g78 id 0x9002` recognition with zero MMU faults.
3. **Mesa Renderer Verification**:
   - `eglinfo -B` confirms hardware Mali-G78 acceleration (not software llvmpipe).
4. **Visual Proof**:
   - `grim /tmp/gpu-proof.png` captures screenshot of running graphical session; verified size > 1000 bytes.
5. **Persistence Deployment**:
   - Run [Documentation/gs101/tests/install-gpu.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/install-gpu.sh) to copy modules to `/lib/modules/7.3.0-rc6-gs101/extra/` and enable `/etc/modules-load.d/panfrost.conf` for auto-loading across reboots.

### Phosh-Usability-Verifikation (Issue #10)
Following GPU verification and application staging, audit user-facing shell usability via [Documentation/gs101/tests/verify-phosh-usability.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/verify-phosh-usability.sh):
```bash
Documentation/gs101/tests/verify-phosh-usability.sh
```
Audits on-screen keyboard (`squeekboard`), backlight nodes, display rotation transform, `/sys/class/graphics/fb0/blank` power key wake, and core application presence (`foot`, `lxterminal`, `pcmanfm`, `galculator`, `gnome-calculator`). Requires `FAIL == 0`. See [phosh-usability-verification.md](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue10-image/phosh-usability-verification.md).

**Finales Issue-#10-Staging & OSK-Handabnahme**: Falls Pakete noch nicht bereitgestellt sind, führt der Operator [Documentation/gs101/tests/install-apps.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/install-apps.sh) aus (installiert bzw. verifiziert `foot`, `lxterminal`, `pcmanfm`, `galculator`, `gnome-calculator` und `squeekboard`). Anschließend tippt der Operator manuell in ein Textfeld (z. B. `foot`), um das Hochfahren von `squeekboard` und Touch-Events zu bestätigen. Dieser Schritt schließt die Abnahme für [Issue #10](https://github.com/omnipha/linux-google-gs101/issues/10) vor Beginn von Phase 6 ab.

---

## 7. Phase 6: Bluetooth & WLAN Deployment

Activate the Broadcom BCM4389 FullMAC Wi-Fi and Bluetooth serdev stack via [Documentation/gs101/tests/install-wlan.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/install-wlan.sh):

```bash
Documentation/gs101/tests/install-wlan.sh
```

**Verification Gates**:
1. **PCIe Link**: `pci-exynos.ko` initializes PCIe RC1; `lspci -nn` reports Broadcom BCM4389.
2. **WLAN**: `bcmdhd.ko` creates interface `wlan0`; `iw dev` responds.
3. **Bluetooth**: `hci_uart.ko` attaches to `serial@175b0000` via serdev; `/sys/class/bluetooth/hci0` appears; `sudo hciconfig hci0 up` succeeds.

---

## 8. Phase 7: Touchscreen Hardening & Legacy s6sy761 Purge

Execute the dedicated touch driver purge tool [Documentation/gs101/tests/purge-s6sy761.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/purge-s6sy761.sh):

```bash
Documentation/gs101/tests/purge-s6sy761.sh
```

**Actions Performed**:
1. Unloads any active legacy modules (`s6sy761_core`, `s6sy761_i2c`, `s6sy761_spi`).
2. Installs `/etc/modprobe.d/blacklist-s6sy761.conf` with `blacklist` and `install ... /bin/true` rules to prevent udev/kmod from claiming `spi0.0` or I2C buses.
3. Quarantines residual `s6sy761*.ko.zst` module binaries on rootfs into `.disabled-s6sy761/`.
4. Runs `depmod -a` to regenerate clean module index tables.
5. Verifies `sec_touch` remains functional and bound to `sec,sec_ts` on `spi0.0`.

---

## 9. Phase 8: Emergency Rollback Procedure

If the device encounters a kernel panic, black screen hang, or boot failure:

1. **Hardware Force-Off**:
   - Press and hold `Power + Volume Down` until the device reboots into bootloader/Fastboot mode.
2. **Automatic Rollback**:
   - If `cand14-rollback.service` is running on host, it will immediately detect the fastboot device, flash `boot_a` = `cand14-boot-rollback.img`, set slot `a`, and reboot into the safe baseline.
3. **Manual Rollback (if required)**:
   ```bash
   fastboot flash boot_a /home/gregor/phone-second-life-data/mb010/cand-images/cand14-boot-rollback.img
   fastboot flash vendor_boot_a /home/gregor/phone-second-life-data/mb010/cand-images/cand18-vendor_boot-rollback.img
   fastboot set_active a
   fastboot reboot
   ```
This restores the proven candidate 14 kernel and candidate 18 vendor ramdisk with 100% certainty.
