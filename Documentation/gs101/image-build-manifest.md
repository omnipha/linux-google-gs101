# Google Tensor GS101 (Pixel 6 Pro, Raven) Image Build Manifest

**Scope**: Authoritative checklist and component manifest for packaging the unified postmarketOS / Alpine / Linux rootfs and boot images (Issue #10).  
**Kernel Target**: `7.3.0-rc6-gs101` (LLVM=1 aarch64, vermagic: `7.3.0-rc6-gs101 SMP preempt mod_unload aarch64`)  
**Target Device**: Google Pixel 6 Pro (`raven`, GS101)

---

## 1. Overview & Architectural Principles

Measured on the device 2026-12-01 (kernel `7.3.0-rc6-gs101 #17`, `cand26` boot pair). This manifest describes the **target** image; where the device differs, the difference is stated.

1. **Touchscreen**: the DT node on the running device is `sec,sec_ts` on `spi0.0`, so the mainline `s6sy761_spi` does not bind by itself. `touch-bind.service` + `/usr/local/bin/touch-bind.sh` load `s6sy761_core`/`s6sy761_spi` and bind via `driver_override`. Both are part of the rootfs overlay in `Documentation/gs101/rootfs/`. A `samsung,s6sy791` DT node that binds without the service is a goal, not the current state.
2. **Wi-Fi**: Broadcom BCM4389 over the GS101 PCIe RC (`pci-exynos.ko`) with `bcmdhd.ko`.
3. **GPU**: Arm Mali-G78 via `panfrost.ko` + `gpu-sched.ko` on `/dev/dri/renderD128` (closed in #11).
4. **Bluetooth**: not working on the current boot pair; regression tracked in #14.

## 2. Boot & Device Tree Artifacts

| Component | Repository Source | Target Location / Partition | Notes |
| :--- | :--- | :--- | :--- |
| **Kernel Image** | `arch/arm64/boot/Image.lz4` | `boot_a` (Android boot v4) | Built with `LLVM=1`, vermagic `7.3.0-rc6-gs101` |
| **Raven DTB** | `arch/arm64/boot/dts/exynos/google/gs101-raven.dtb` | `vendor_boot_a` (or concatenated) | Source declares `compatible = "samsung,s6sy791"`, `touchscreen-size-x/y = <1440 3120>`; the flashed `cand26`/`cand23` vendor_boot still carries `sec,sec_ts` on the device |
| **Initramfs** | PostmarketOS / Alpine initramfs | `vendor_boot_a` / `boot_a` | Permanent rescue path per [`boot-rescue-decision.md`](boot-rescue-decision.md): keep `pmos.debug-shell` in cmdline with exact 60 s auto-continue, non-interactive `e2fsck -y` (no key wait), and USB (`172.16.42.1`) / ACM (`/dev/ttyACM0`) rescue into full boot |

---

## 3. Kernel Modules Manifest

All kernel modules must be installed into `/lib/modules/7.3.0-rc6-gs101/` followed by `depmod -a`.

### 3.1 Input / Touchscreen Subsystem
- **`s6sy761_core.ko`**: Core Samsung S6SY761/S6SY791 touch logic (`drivers/input/touchscreen/s6sy761_core.c`).
- **`s6sy761_spi.ko`**: SPI bus transport driver (`drivers/input/touchscreen/s6sy761_spi.c`).
  - Matches `of:N*T*Csamsung,s6sy791`.

### 3.2 Wireless Subsystem (BCM4389)
- **`pci-exynos.ko`**: GS101 PCIe Host Controller driver (`drivers/pci/controller/dwc/pci-exynos.c`).
- **`bcmdhd.ko`**: Broadcom BCM4389 FullMAC Wi-Fi driver (`drivers/net/wireless/bcmdhd/`).
  - Compiled with `DHD_MSI_SUPPORT`, fixed `wiphy_register` cipher validation, safe delayed work init.
  - **Late Endpoint Tolerance (Option b)**: `dhdpcie_bus_register()` tolerates asynchronous PCIe link-up and endpoint enumeration. If `pci_register_driver(&dhdpcie_driver)` executes while the PCIe RC is still training (e.g. at cold boot ~10 ms prior to LTSSM L0), the driver registration does not fail or unregister; it returns `0` and allows the Linux PCI core to invoke `dhdpcie_pci_probe()` upon device enumeration. Unregister logic safely calls `pci_unregister_driver()` even if `g_dhd_bus` is NULL.
  - **D0-Always PCIe Link Persistence (STEER 67)**: Because the GS101 Exynos PCIe RC does not complete the L2/PME_Turn_Off / D3 ACK handshake, runtime PM / bus suspend is disabled (`CONFIG_BCMDHD_PCIE_RPM` off, `dhd_runtimepm_ms = 0`, `DEFAULT_DHD_RUNTIME_MS = 0`). `dhdpcie_bus_suspend()` immediately returns `BCME_OK` and sets `busstate = DHD_BUS_DATA` for GS101, keeping the PCIe link in D0 permanently. Error loops in `dhd_query_bus_erros` and firmware coredumps are strictly bounded.
  - **Autoload Ordering Policy (STEER 60)**: `bcmdhd` MUST NOT be automatically loaded at boot time via udev or `/etc/modules-load.d/` until rtnl_lock deadlock investigation is fully resolved and verified. `/etc/modules-load.d/gs101-wifi.conf` / `gs101-wireless.conf` must omit `bcmdhd` to avoid boot hangs:
    ```text
    pci-exynos
    rfkill
    cfg80211
    bluetooth
    hci_uart
    ```
- **`cfg80211.ko`**: Linux wireless configuration subsystem.
- **`rfkill.ko`**: Radio subsystem switch.

### 3.3 Bluetooth Subsystem
- **`bluetooth.ko`**: Core Bluetooth subsystem.
- **`hci_uart.ko`**: HCI UART serdev transport driver.
- **`btbcm.ko`**: Broadcom Bluetooth firmware and protocol helper.
- **`btqca.ko`**: Qualcomm Bluetooth helper (modular fallback).

### 3.4 Graphics / GPU Subsystem
- **`gpu-sched.ko`**: DRM GPU scheduler (`drivers/gpu/drm/scheduler/`).
- **`panfrost.ko`**: Arm Mali Bifrost/Valhall driver (`drivers/gpu/drm/panfrost/`).

---

## 4. Firmware Blobs Manifest

All firmware must reside in `/lib/firmware/` with appropriate subdirectories:

| Subsystem | Source Path | Target Location on Rootfs | Function |
| :--- | :--- | :--- | :--- |
| **Touch** | Stock raven vendor dump | `/lib/firmware/s6sy79x.bin` | S6SY792 / S6SY791 touchscreen firmware |
| **Touch (link)**| Symlink to `s6sy79x.bin` | `/lib/firmware/s6sy791.bin` | Fallback name requested by mainline driver |
| **WLAN FW** | Stock raven dump | `/lib/firmware/fw_bcmdhd.bin` | BCM4389 Wi-Fi firmware binary |
| **WLAN Cal** | Stock raven dump | `/lib/firmware/bcmdhd.cal` | Radio RF NVRAM calibration |
| **WLAN CLM** | Stock raven dump | `/lib/firmware/bcmdhd_clm.blob`| Country Locale Matrix blob |
| **WLAN Links**| Directory mirror | `/lib/firmware/bcm/*` | Mirrored links for driver path lookups |
| **Bluetooth** | Stock raven dump | `/lib/firmware/brcm/BCM.hcd` | Broadcom Bluetooth patchram firmware |
| **Bluetooth** | Stock raven dump | `/lib/firmware/brcm/BTFW_B.hcd` | Alternate hardware revision BT patchram |

---

## 5. Rootfs Removal & Hardening Checklist

To prevent regressions and bus contention during early boot, the rootfs must be cleansed of legacy workaround artifacts:

### 5.1 Remove Obsolete Workaround Services
- [ ] **Do not remove `touch-bind.service`**:
  - Deleting it on 2026-11-30 removed the touch input device; it was restored on 2026-12-01.
  - Keep `/etc/systemd/system/touch-bind.service` and the `multi-user.target.wants` symlink as long as the flashed DTB carries `sec,sec_ts` on `spi0.0`. Only remove once a DTB with a self-binding `samsung,s6sy791` node is flashed and verified.

### 5.2 Remove Obsolete Modprobe Blacklists
- [x] **Remove `/etc/modprobe.d/blacklist-s6sy761.conf`**
- [x] **Remove `/etc/modprobe.d/gs101-no-s6sy761.conf`**
  - *Reason*: `s6sy761` was mistakenly blacklisted during early vendor driver trials. It is the active driver for Raven.

### 5.3 Complete Purge of Legacy Vendor Drivers & Blacklists (STEER 74)
- [x] **Purge Vendor Drivers and Blacklists**:
  - Drop all legacy blacklist files (`blacklist-sec-touch.conf`, `blacklist-s6sy761.conf`, `gs101-no-s6sy761.conf`).
  - Keep `touch-bind.service` (see 5.1).
  - Ensure proprietary `sec_touch.ko` / `sec_ts.ko` are completely omitted from the rootfs.
  - Rely exclusively on mainline `s6sy761_spi.ko` and `s6sy761_core.ko` with `/etc/modules-load.d/gs101-touch.conf`.

### 5.4 Deprecation Notice for Legacy Test Scripts
- **Notice on `purge-s6sy761.sh` and `remove-s6sy-from-rootfs.sh`**:
  These scripts were designed during early testing to suppress `s6sy761` in favor of `sec_touch`. They are retained in `Documentation/gs101/tests/` for historical provenance only. **DO NOT EXECUTE** these scripts on the production image rootfs.

---

## 6. Userspace Configuration & Usability Manifest

### 6.1 Display & Output Scaling (STEER 64)
- **Target**: Phoc compositor output scale 2.5 in `/etc/phosh/phoc.ini` with standard `text-scaling-factor=1.0` (prevents double-scaling).
- **Location**: `/etc/phosh/phoc.ini`
- **Content**:
  ```ini
  [output:Unknown-1]
  scale = 2.5
  ```
- **Interface Text Scaling**: raised from 1.3 to 1.5 on the device on 2026-12-01 at the owner’s request; the rootfs overlay uses `text-scaling-factor=1.5` (`Documentation/gs101/rootfs/etc/dconf/db/local.d/01-text-scaling`). Output scale remains 2.5. Verify the effective value and visual readability after a reboot.

### 6.2 Pre-installed Applications & Depot
- **Packages**: `squeekboard` (on-screen keyboard), `wlr-randr` (display rotation tool), `foot`, `lxterminal`, `pcmanfm`, `galculator`, `gnome-calculator`.
- **Depot**: Offline fallback available at `/home/gregor/phone-second-life-data/mb010/apk-depot/aarch64` (279 packages verified).

### 6.3 Host CDC-NCM Networking
- Target: `172.16.42.1/24` on device USB interface (`usb0` / `enx*`).
- Host IP: `172.16.42.2/24` with forwarding enabled (`sysctl net.ipv4.ip_forward=1`) and persistent NAT masquerade.

---

## 7. Verification Gates

Before declaring the image ready for flashing or distribution, verify against the separation gates:

1. **Kernel Module Check**:
   ```bash
   modinfo -F vermagic s6sy761_spi.ko bcmdhd.ko panfrost.ko
   ```
   Must return `7.3.0-rc6-gs101 SMP preempt mod_unload aarch64`.
2. **DTB Audit**:
   Decompiled DTB must contain `compatible = "samsung,s6sy791"` with valid dimensions `1440` x `3120`.
3. **Depmod Tables**:
   `/lib/modules/7.3.0-rc6-gs101/modules.dep` must resolve `s6sy761_spi -> s6sy761_core` and `bcmdhd -> cfg80211, rfkill`.
4. **Offline Rootfs & Rescue Audit**:
   `/etc/modprobe.d/` contains no rule blacklisting `s6sy761`; `/etc/systemd/system/touch-bind.service` and its `multi-user.target.wants` symlink exist until a self-binding touch DTB is flashed; `/etc/nftables.d/` contains rules accepting SSH over `usb0` and `wlan0`; `vendor_boot` cmdline asserts `pmos.debug-shell` present with 60 s auto-continue and zero key-wait (`e2fsck`/debug shell) per [`boot-rescue-decision.md`](boot-rescue-decision.md), verified via `Documentation/gs101/tests/audit-endimage.sh`.
5. **On-device acceptance** (each after a reboot, no manual step): `systemctl is-system-running` = `running`; `/dev/input/event1` with `s6sy761`; `nmcli` shows `wlan0` connected and the gateway ping succeeds; phoc/phosh running; `hciconfig hci0` shows `UP RUNNING` (currently failing, see the Bluetooth regression issue).
