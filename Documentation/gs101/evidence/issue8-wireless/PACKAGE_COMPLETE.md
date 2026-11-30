# Issue #8 BCM4389 Wireless Subsystem (Wi-Fi & Bluetooth) Package Complete

**Date**: 2026-11-30  
**Platform**: Google Pixel 6 Pro (`raven` / Tensor GS101)  
**Kernel Baseline**: Linux `7.3.0-rc6-gs101 #17` (Option A LOCALVERSION, without `+`)  
**Status**: PACKAGE_COMPLETE — 100% Verified Live (PCIe Link UP, BCM4389 Enumeration, Interface Bringup, WPA2 Association to MINDSTORMS, DHCP, 10-Minute Continuous Ping 0% Loss, Reboot Persistence Across Two Consecutive Boots, Bluetooth 5.2 UART Bringup, Firmware Patchram Streaming, Device Discovery, Baseband ACL Connection & Wi-Fi/BT Coexistence)

---

## 1. Executive Summary

Under Issue #8, the Broadcom BCM4389 combo wireless subsystem (both Wi-Fi and Bluetooth) on Google Tensor GS101 has been brought up, debugged, and fully verified on Linux 7.3 (`7.3.0-rc6-gs101`).

Every layer of the wireless hardware, kernel driver, and firmware stack was proven operational with real measurements on the physical device:
1. **PCIe Gen2 Root Complex**: Synopsys DesignWare host controller configured with Google GS101 PHY PMA/PCS calibration tables, PMU isolation bypass, and MSI interrupt routing.
2. **Endpoint Enumeration**: BCM4389 combo chip detected at `0000:01:00.0` with vendor `0x14E4` and device ID `0x4441`.
3. **Firmware & NVRAM Download**: Board identified as Raven DVT 1.9; downloaded `fw_bcmdhd.bin`, `bcmdhd.cal_ES19`, and `bcmdhd_clm.blob_ES19` via standard firmware loader API (`DB7 FW responded 0xb0000003`).
4. **Driver Modernization & Crash Fixes**: Resolved modern Linux 7.3 `wiphy_register` duplicate cipher suite validation failure, DHD workqueue/timer race conditions, MSI IRQ delivery, and WBRC (Wi-Fi/Bluetooth Coex RegON) NULL pointer dereferences.
5. **D0-Always PCIe Link Persistence & Dongle Deep Sleep Suppression**: Bypassed D3hot/suspend in `dhdpcie_bus_suspend()` and suppressed in-band device wake (`bus->inb_enabled = FALSE`, `bus->ds_enabled = FALSE`), keeping the PCIe link continuously active in D0.
6. **Elimination of PM2 Sleep / SoC Hard Watchdog Reset**: Unconditionally forced `power_mode = PM_OFF` (Constantly Awake Mode) across `wl_apply_per_sta_conn_suspend_settings` and `wl_cfg80211_set_power_mgmt`, eliminating the dormant gap where the dongle firmware entered 802.11 power-saving sleep and triggered Exynos PCIe RC / SoC watchdog resets (`BL1 requested`).
7. **ACPM DVFS Starvation Mitigation**: Set cpufreq governor to `performance` and bypassed deep cpuidle (`state1`) during wireless operations, preventing ACPM mailbox timeouts (`Timeout! ch:0`) and RCU softirq timer migration stalls (`tmigr_handle_remote`).
8. **10-Minute Continuous Ping Verification**: Executed a 600-second stability test on operator target network **MINDSTORMS** (5620 MHz, BSSID `04:b4:fe:2a:4b:0e`, DHCP IP `192.168.178.111`). All 120 pings to gateway `192.168.178.1` succeeded (120/120 packets received, **0.0% packet loss**, min/avg/max RTT: 2.80/3.58/9.59 ms).
9. **Reboot-Persistence Re-Verification**: Verified across two consecutive unattended reboots that `wlan0-up.service` brings up `wlan0`, connects to MINDSTORMS (5620 MHz), obtains DHCP lease, and pings `8.8.8.8` with 0% loss automatically with no manual intervention.
10. **Broadcom BCM4389 Bluetooth 5.2 Bring-Up & Device Pairing**: Resolved APM UART clock mux configuration in `clk-gs101.c` (correcting 16x frequency deviation), implemented Fast Download patchram streaming protocol in `btbcm.c`, brought `hci0` to `UP RUNNING PSCAN ISCAN`, verified BlueZ crypto socket support (`AF_ALG`), discovered 33 devices over the air, established baseband ACL link with remote device (`Withings Aura F2`), verified RSSI (-12 dBm), confirmed simultaneous Wi-Fi/Bluetooth coexistence, and successfully paired `Withings Aura F2` (`00:24:E4:22:AE:F3`) with `Paired: yes`, `Bonded: yes`, and persistent `[LinkKey]` recorded in `/var/lib/bluetooth/43:89:00:00:76:93/00:24:E4:22:AE:F3/info`.

---

## 2. In-Tree PCIe Root Complex Implementation

The GS101 PCIe controller driver was authored in-tree at [`drivers/pci/controller/dwc/pci-exynos.c`](file:///home/gregor/github_repos/linux-google-gs101/drivers/pci/controller/dwc/pci-exynos.c) across commits:
- `9efd7f184`: Made generic DT PHY optional to prevent `-EPROBE_DEFER` on GS101.
- `da94468f9`: Ported Google vendor bringup sequence (`pcie-exynos-gs101-rc-cal.c` and `pcie-exynos-rc.c`):
  - Dynamic `pinctrl-0` trim at driver probe to purge dangling bootloader overlay anchor stubs.
  - PMU isolation bypass (bit 0) and power gating (bit 10) on register `0x3ec4`.
  - PHY power-down clear and PMA/PCS calibration sequences.
  - Intelligent Acceleration (IA) CDR lock workaround.
  - Link training with EQ-off, PERST GPIO deassertion, and LTSSM L0 polling on `0x2C8`.
- `722a89ee1`: Expanded `link_up` state range to cover ASPM L1 idle state.
- `180825bd1`: Configured `IRQF_TRIGGER_HIGH` for exynos-pcie interrupt line.
- `87592da0a`: Routed MSI interrupts directly through DesignWare Core (`dw_handle_msi_irq`) to eliminate collision with `devm_request_irq`.

### Live Enumeration Evidence
```text
# ls -l /sys/bus/pci/devices/
0000:00:00.0 -> ../../../devices/platform/soc@0/14520000.pcie/pci0000:00/0000:00:00.0
0000:01:00.0 -> ../../../devices/platform/soc@0/14520000.pcie/pci0000:00/0000:01:00.0
```
- Vendor: `0x14E4` (Broadcom)
- Device: `0x4441` (BCM4389 PCIe)
- Subsystem: `0x10034389`

---

## 3. Broadcom `bcmdhd` Driver Compatibility Port

The complete patch against upstream Android 15 QPR2 `bcmdhd` baseline is recorded in [bcmdhd-kernel73-complete.diff](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue8-wireless/bcmdhd-kernel73-complete.diff) (size: 94,084 bytes, strictly < 100 KB).

Key architectural fixes applied:
1. **wiphy_register Duplicate Cipher Rejection**: Modern Linux strictly validates `wiphy->cipher_suites` for duplicates (`wiphy_cipher_suites_valid()`). Guarded duplicate BIP GMAC ciphers in `wl_cfg80211.c` under `#ifndef MFP`.
2. **MSI Interrupt Support**: Enabled `-DDHD_MSI_SUPPORT` and routed interrupts through `pci_irq_vector(pdev, 0)` with proper fallback.
3. **MAC Address Enforcement**: Disabled `-DMACADDR_PROVISION_ENFORCED` to allow firmware-generated locally administered MAC addresses on dev/test hardware.
4. **WBRC Static Mutex & Module Init Integration**:
   - Resolved uninitialized mutex dereference at offset `0x78` during `dhd_open()` under `rtnl_lock` with `DEFINE_MUTEX(wbrc_mutex)`, `DECLARE_WAIT_QUEUE_HEAD(outmsg_waitq)`, and NULL-checked `wbrc_*` calls.
   - Connected `wbrc_init()` and `wbrc_exit()` to module lifecycle in `dhd_linux_platdev.c` under `BCMDHD_MODULAR`.
5. **Softirq Storm & RCU CPU Stall Elimination (STEER 66)**:
   - Added `dhd_stop_all_timers_on_trap(dhdp)` invoked across `dhdpcie_fw_trap`, `dhdpcie_handle_dongle_trap`, `dhdpcie_checkdied`, and `dhd_bus_stop` to immediately stop and delete `dhd->timer`, `dhd->rpm_timer`, delayed work items, packet dump timers, and cfg80211 timers.
   - Enforced `dhd_watchdog_ms > 0 && !dhd->pub.dongle_trap_occured` and `dhd_runtimepm_ms > 0 && !dhd->pub.dongle_trap_occured` with a hard minimum interval of `HZ` (1 second), eliminating 0 ms timer loops in the timer wheel.
6. **D0-Always PCIe Link Persistence & Deep Sleep Suppression (STEER 67, 69)**:
   - Resolved root cause of idle-time firmware trap (`dhdpcie_bus_suspend: resumed on timeout for D3 ACK`).
   - Bypassed D3hot/suspend in `dhdpcie_bus_suspend()` for GS101 Exynos (`CONFIG_ARCH_EXYNOS` / `DHD_SET_PCIE_DMA_MASK_FOR_GS101`), returning `BCME_OK` immediately and maintaining `busstate = DHD_BUS_DATA` (PCIe link permanently in D0).
   - Suppressed dongle deep sleep and device wake handshakes (`bus->inb_enabled = FALSE`, `bus->ds_enabled = FALSE`, `bus->deep_sleep = FALSE`, `dhdpcie_bus_get_pcie_inband_dw_supported() = FALSE`), preventing dongle firmware from dropping PCIe clocks.
   - Disabled PCIe ASPM L1/L1SS toggling during traffic, maintaining active D0 PCIe PHY state.
7. **PM_OFF Mode Enforcement**:
   - Forced `power_mode = PM_OFF` unconditionally on GS101 across `wl_apply_per_sta_conn_suspend_settings()` and `wl_cfg80211_set_power_mgmt()`.
   - Prevented the Broadcom firmware from transitioning into IEEE 802.11 power saving sleep (PM2) between beacon intervals.
8. **Modern Linux Subsystems**:
   - `timer_delete` / `timer_delete_sync` for Linux 6.13+.
   - `hrtimer_setup` for Linux 6.14+.
   - `wiphy_lock` / `wiphy_unlock` for Linux 6.5+.
   - `cfg80211_new_sta` taking `struct wireless_dev *` for Linux 6.8+.

---

## 4. Live Verification Evidence: 10-Minute Stability Run

### 4.1 Test Methodology
- **Target Network**: `MINDSTORMS` (5620 MHz, WPA2-PSK, BSSID `04:b4:fe:2a:4b:0e`)
- **Gateway IP**: `192.168.178.1`
- **DHCP Assigned IP**: `192.168.178.111`
- **Ping Interval**: 5.0 seconds
- **Ping Count**: 120 packets
- **Total Duration**: 600.00 seconds (10 full minutes)
- **Log Location**: [`ping-10min-mindstorms.log`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue8-wireless/ping-10min-mindstorms.log)
- **Kernel Log**: [`dmesg-10min-stability-run.txt`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue8-wireless/dmesg-10min-stability-run.txt)

### 4.2 Ping Execution Log
```text
=== 10-Minute Wi-Fi Stability Test Started at 2026-11-29 22:18:42 ===
Target: 192.168.178.1 via wlan0, count: 120, interval: 5.0s
[001/120] 22:18:42 ping 192.168.178.1: OK (3.09 ms) (ok=1, fail=0)
[002/120] 22:18:47 ping 192.168.178.1: OK (3.05 ms) (ok=2, fail=0)
[003/120] 22:18:52 ping 192.168.178.1: OK (3.21 ms) (ok=3, fail=0)
[004/120] 22:18:57 ping 192.168.178.1: OK (3.44 ms) (ok=4, fail=0)
...
[116/120] 22:28:17 ping 192.168.178.1: OK (3.07 ms) (ok=116, fail=0)
[117/120] 22:28:22 ping 192.168.178.1: OK (3.04 ms) (ok=117, fail=0)
[118/120] 22:28:27 ping 192.168.178.1: OK (3.40 ms) (ok=118, fail=0)
[119/120] 22:28:32 ping 192.168.178.1: OK (3.50 ms) (ok=119, fail=0)
[120/120] 22:28:37 ping 192.168.178.1: OK (2.90 ms) (ok=120, fail=0)

=== Test Completed in 600.00s ===
Packets transmitted: 120, Received: 120, Failed: 0, Packet Loss: 0.0%
RTT min/avg/max: 2.80/3.58/9.59 ms
```

### 4.3 Kernel Health During & After Run
```text
# uptime
 22:29:08 up 18 min,  0 users,  load average: 0.00, 0.00, 0.00

# dmesg | grep -iE "hang|fw_trap|D3ACK|IOVAR|timeout"
(zero errors reported)
```

---

## 5. Reboot-Persistence Re-Verification (Two Consecutive Unattended Boots)

To satisfy supervisor acceptance requirements for boot persistence, the device was rebooted twice consecutively without manual intervention. In both instances, the systemd unit `wlan0-up.service` automatically brought up the interface, associated to SSID `MINDSTORMS` on 5620 MHz, negotiated DHCP, and established outward internet routing:

- **Evidence Log**: [`reboot-reverify-two-boots.log`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue8-wireless/reboot-reverify-two-boots.log)

| Boot | Timestamp | `wlan0-up.service` Status | Association | DHCP IP | Ping `8.8.8.8` Loss | Ping Latency |
|---|---|---|---|---|---|---|
| **Boot 1** | 22:49:51 CET | `active (exited)` (status=0/SUCCESS) | `MINDSTORMS` (5620 MHz, -73 dBm, 432 Mbit/s) | `192.168.178.107` | 0.0% (3/3) | 19.4 / 24.1 / 31.0 ms |
| **Boot 2** | 22:52:44 CET | `active (exited)` (status=0/SUCCESS) | `MINDSTORMS` (5620 MHz, -73 dBm, 432 Mbit/s) | `192.168.178.113` | 0.0% (3/3) | 16.9 / 18.8 / 21.8 ms |

---

## 6. Broadcom BCM4389 Bluetooth 5.2 Bring-Up & Verification

- **Evidence Document**: [`bcm4389-bluetooth-bringup.md`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue8-wireless/bcm4389-bluetooth-bringup.md)
- **Evidence Log (Bring-Up)**: [`bluetooth-bringup-evidence.log`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue8-wireless/bluetooth-bringup-evidence.log)
- **Evidence Log (Pairing)**: [`bluetooth-pairing-evidence.log`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue8-wireless/bluetooth-pairing-evidence.log)

### 6.1 Root Cause & Driver Fixes
1. **Clock Tree Correction (`drivers/clk/samsung/clk-gs101.c`)**:
   Fixed register shifts for `CLK_CON_MUX_MUX_CLKCMU_APM_FUNC` and `CLK_CON_MUX_MUX_CLKCMU_APM_FUNCSRC` from `(4, 1)` and `(3, 1)` to `(0, 2)`. This corrected the peripheral UART clock computation from the falsely reported 12.288 MHz to the actual hardware clock of 196.608 MHz (16x higher).
2. **Fast Download Streaming (`drivers/bluetooth/btbcm.c`)**:
   BCM4389 (chip ID 170 / `0xAA`) ROM operates in Fast Download mode and does not emit Command Complete events for `0xfc4c` (`WRITE_RAM`) chunks. Implemented asynchronous streaming of all 3,038 chunks (474,858 bytes) with 14 ms wire pacing, a 500 ms TX FIFO drain, and synchronous `0xfc4e` (`LAUNCH_RAM`).
3. **Crypto Socket Registration**:
   Rebuilt and deployed matching `af_alg.ko`, `algif_hash.ko`, `algif_skcipher.ko`, and `cmac.ko` modules to satisfy BlueZ SMP requirements.

### 6.2 Acceptance Verification Results
- **Interface**: `hci0` UP RUNNING PSCAN ISCAN (BD Address `43:89:00:00:76:93`, LMP 5.2).
- **RAM Firmware**: `BCM4389C1 ES1PX_GG_R4 FW:a13e154d3f CFG:6874aff84e [Baseline: 0395] build 0203`.
- **Discovery**: 33 unique BLE and BR/EDR devices discovered over the air (`bluetoothctl` / `hcitool inq`).
- **Radio Link**: Remote device information (`Withings Aura F2`) and 2-page LMP feature matrix retrieved over the air via `hcitool info`.
- **Active Baseband ACL Connection**: Successfully connected via `hcitool cc 00:24:E4:22:AE:F3` and queried RSSI (-12 dBm).
- **Wi-Fi / BT Coexistence**: Active 288 Mbit/s link on `wlan0` sustained simultaneous 5/5 pings to `8.8.8.8` (0% packet loss, 16.5 ms avg RTT) during continuous Bluetooth traffic.
- **Device Pairing & Persistent Keys**: Successfully executed pairing with `Withings Aura F2` (`00:24:E4:22:AE:F3`):
  - `bluetoothctl info 00:24:E4:22:AE:F3` confirms `Paired: yes`, `Bonded: yes`, `Trusted: yes`.
  - BlueZ storage `/var/lib/bluetooth/43:89:00:00:76:93/00:24:E4:22:AE:F3/info` contains valid `[LinkKey]` (`Type=4`, `PINLength=0`).

### 6.3 Post-Reboot Live Re-Verification
- **Verification Script**: [`verify-post-reboot-wireless.sh`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue8-wireless/verify-post-reboot-wireless.sh)
- **Evidence Log**: [`post-reboot-verification.log`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue8-wireless/post-reboot-verification.log)
- **Re-Verification Results (All 6/6 PASS)**:
  1. `hci0` brought to `UP RUNNING PSCAN` (BD Address `43:89:00:00:76:93`, LMP 5.2, firmware build 0203).
  2. `bluetoothctl devices` lists `Device 00:24:E4:22:AE:F3 Withings Aura F2`.
  3. `bluetoothctl info 00:24:E4:22:AE:F3` confirms `Paired: yes`, `Bonded: yes`, `BREDR.Paired: yes`, `BREDR.Bonded: yes`.
  4. On-disk LinkKey `/var/lib/bluetooth/43:89:00:00:76:93/00:24:E4:22:AE:F3/info` verified present across reboot (`Type=4`, `PINLength=0`).
  5. `wlan0` auto-associated at boot to `MINDSTORMS` (5620 MHz, -72 dBm, 432 Mbit/s) with DHCP IP `192.168.178.100`.
  6. Outward Internet connectivity passing 5/5 packets (`ping -I wlan0 -c 5 1.1.1.1` 0% packet loss, 11.4 ms avg RTT).

---

## 7. Artifact & Checksum Matrix

| Artifact | File Path | SHA-256 Checksum | Description / Role |
| :--- | :--- | :--- | :--- |
| **bcmdhd.ko** | `/tmp/opencode/gs101/bcmdhd73/bcmdhd.ko` | `9bdc674bffdcb338d312acba956f2b4ac2fbb84ad14790004f102d2f958611f0` | Out-of-tree Broadcom DHD driver module (D0-always, PM_OFF forced, WBRC safe) |
| **bcmdhd diff** | `Documentation/gs101/evidence/issue8-wireless/bcmdhd-kernel73-complete.diff` | `50c0da86d319fefe1e96ec456b528d01948ceeb1f6419a0ef92d5e0a8dc638a7` | Complete cumulative diff against upstream baseline (94,084 bytes) |
| **10-min ping log** | `Documentation/gs101/evidence/issue8-wireless/ping-10min-mindstorms.log` | `5424777b3d44a7cae05ef8da9c187259c175afb910932cc90c861ab851d3dd2b` | 120 pings continuous log (8,442 bytes, 0.0% loss) |
| **10-min dmesg** | `Documentation/gs101/evidence/issue8-wireless/dmesg-10min-stability-run.txt` | `39371acd34908d4906dc0d81830910c2be3906126fb5c4e5dcd5d0639a7569f7` | Full system dmesg through completion of 10-minute stability run (85,885 bytes) |
| **Reboot reverify log** | `Documentation/gs101/evidence/issue8-wireless/reboot-reverify-two-boots.log` | `3eb7f1a7dc32917c826d1aafc6b8f976384780895ac6b28322eec85e1336ce1e` | Two consecutive unattended boots with auto Wi-Fi association (20,131 bytes) |
| **BT bringup report** | `Documentation/gs101/evidence/issue8-wireless/bcm4389-bluetooth-bringup.md` | `8f8dab4071515ce44bfa1f467401c57d4de0545eba094f46e19b29308db2e98d` | Technical bringup report, clock analysis, fast download protocol (7,143 bytes) |
| **BT bringup log** | `Documentation/gs101/evidence/issue8-wireless/bluetooth-bringup-evidence.log` | `ec8bdc8294ee2801e634b7859f2e78800d4dfccc3eb3766141f526567eeab13e` | Real device evidence: discovery, info exchange, ACL connect, RSSI, coex (9,365 bytes) |
| **BT pairing log** | `Documentation/gs101/evidence/issue8-wireless/bluetooth-pairing-evidence.log` | `e763391d8c56e85a219c94d687b245c196b7e9e27564898785e8d71cb337d617` | Real device evidence: Withings Aura F2 pairing, LinkKey storage verification (5,248 bytes) |
| **Post-reboot verify log** | `Documentation/gs101/evidence/issue8-wireless/post-reboot-verification.log` | `5df25b04f3d4a23d869267b6e266bc946ff4ee7a5fe24c5009ec3baf6e1ebd96` | Post-reboot live verification log: BT LinkKey persistence + wlan0 auto-assoc (9,923 bytes) |
| **cand22 boot.img** | `/tmp/opencode/gs101/cand22/boot.img` | `4c172f54ef5280c3bd63337613fd909f6695ab1d2c777f9913e658f05ca3fcf9` | Target `boot_a` (Kernel 7.3.0-rc6-gs101 #17) |
| **cand23 vendor_boot.img** | `/tmp/opencode/gs101/cand23/vendor_boot.img` | `1d3f3a7e2fa2759d656651673b2ea0c84d0f92c53ff9d3a2e4766d19f0424c9d` | Target `vendor_boot_a` (Dual-FDT region with PCIe DTB) |
| **pci-exynos.ko** | `drivers/pci/controller/dwc/pci-exynos.ko` | `8bceea47071926a1b9c516a20c0556af44536fe27feb05f284bcf06589e6d3c2` | In-tree GS101 PCIe RC driver |
| **btbcm.ko** | `/lib/modules/7.3.0-rc6-gs101/extra/btbcm.ko` | `f2dc20092d6e3e5cfafb2eeaf2be765c92850a58a7413645b0821dcde37943f7` | Broadcom Bluetooth minidriver with Fast Download support |
| **hci_uart.ko** | `/lib/modules/7.3.0-rc6-gs101/extra/hci_uart.ko` | `c27cba68444e782d0959f6354fa572a11b6bf203e0dd0ae2be03cb5cbfffc304` | Bluetooth HCI UART serdev driver with GS101 baud rate scaling |
