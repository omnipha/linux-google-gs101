# STEER 71: bcmdhd FW Trap Recovery & PCIe Stability Audit

**Date**: 2026-11-30  
**Target Hardware**: Google Pixel 6 Pro (`raven`, Tensor GS101 SoC)  
**Kernel**: `Linux mb010 7.3.0-rc6-gs101 #17`  
**Delivered Module**: `/tmp/opencode/gs101/bcmdhd-next/bcmdhd.ko`  
**SHA256**: `aa77329c9f9f217de2032a66a28ae847c81b54597592f2fc2e78f9a18a0c9b62`  

---

## 1. Problem Statement & Failure Analysis

In previous long-duration tests, two primary failure modes were identified:
1. **FW TRAP after ~1 h (photo at 3619 s)**:
   - Dongle firmware reported an internal TRAP, setting `pub->dongle_trap_occured = 1` and `busstate = DHD_BUS_DOWN`.
   - `dhd_hang_process` only called `wl_cfg80211_hang()`, which broadcasts an Android vendor netlink event.
   - On Linux (postmarketOS / NetworkManager), userspace does not handle this vendor event.
   - NetworkManager detected carrier drop and entered a tight loop:
     * `dhd_stop` called `dhd_os_busbusy_wait_bitmask()`, stalling for 3000 ms each cycle waiting on `dhd_bus_busy_state`.
     * `dhd_open` checked `busstate != DHD_BUS_DATA` and immediately returned `-ENODEV` (`e=-19`).
     * Because `-ENODEV` was returned to userspace without invoking `panic()`, `kernel.panic=8` self-reset never triggered, leaving the phone indefinitely wedged.
2. **Hard SoC Hang upon Association**:
   - PCIe ASPM L1/L1ss transitions and endpoint Runtime PM suspensions caused link drops and ACPM mailbox communication timeouts on Tensor GS101.

---

## 2. Kernel & Driver Implementation Details

### 2.1 Bounded FW TRAP / HANG Recovery & Panic Fallback (`dhd_linux.c`)

In `/tmp/opencode/gs101/bcmdhd-next-src/dhd_linux.c`:
1. **Bounded `dhd_stop()`**:
   - Added check: if `busstate == DHD_BUS_DOWN` or `dongle_trap_occured`, clear `dhd_bus_busy_state = 0` and bypass the 3-second wait in `dhd_os_busbusy_wait_bitmask()`.
2. **Automated Recovery in `dhd_hang_process()`**:
   - Retry counter bounds attempts to 3 consecutive retries.
   - Step 1: Notify cfg80211 (`wl_cfg80211_hang(dev, WLAN_REASON_UNSPECIFIED)`).
   - Step 2: Bounded `dev_close()` under `rtnl_lock()`.
   - Step 3: PCIe link reset and power cut via `wl_android_wifi_off(dev, TRUE)`.
   - Step 4: 150 ms settle delay for power rails and PCIe PHY.
   - Step 5: Power on and PCIe bus re-initialization via `wl_android_wifi_on(dev)`.
   - Step 6: Re-open primary netdev via `dev_open(dev, NULL)` under `rtnl_lock()`.
   - On success: clears `dongle_trap_occured = 0`, `hang_was_sent = 0`, and resets retry counter.
3. **Panic Fallback**:
   - If recovery fails at `wl_android_wifi_on`, `dev_open`, or exceeds 3 retries, calls:
     ```c
     panic("bcmdhd: FW TRAP/HANG unrecoverable after %d retries (kernel.panic=8)\n", hang_retries);
     ```
   - Triggers `sysctl kernel.panic=8` self-reset reboot to restore clean state.

### 2.2 Endpoint ASPM and Runtime PM Hardening (`dhd_pcie_linux.c`)

In `/tmp/opencode/gs101/bcmdhd-next-src/dhd_pcie_linux.c`:
1. Included `<linux/pm_runtime.h>` globally.
2. Inside `dhdpcie_pci_probe()`:
   ```c
   pci_disable_link_state(pdev, PCIE_LINK_STATE_ALL);
   pcie_capability_clear_word(pdev, PCI_EXP_LNKCTL, PCI_EXP_LNKCTL_ASPMC);
   if (pdev->bus && pdev->bus->self) {
       pci_disable_link_state(pdev->bus->self, PCIE_LINK_STATE_ALL);
       pcie_capability_clear_word(pdev->bus->self, PCI_EXP_LNKCTL, PCI_EXP_LNKCTL_ASPMC);
   }
   pm_runtime_forbid(&pdev->dev);
   pm_runtime_disable(&pdev->dev);
   pm_runtime_set_active(&pdev->dev);
   ```
3. Hardened `dhd_bus_l1ss_enable_rc_ep` and `dhd_bus_aspm_enable_rc_ep` to unconditionally reject `enable=TRUE`.

---

## 3. Cryptographic Verification of Firmware & NVRAM Blobs

Audited firmware blobs present in device `/vendor/firmware/` against stock Google factory image (`raven-cp3a.261005.002.a1`):

| File | Size (Bytes) | SHA256 Checksum | Stock Match | Version / Metadata |
| :--- | :--- | :--- | :--- | :--- |
| `fw_bcmdhd.bin` | 1,764,018 | `3a6dbf5a726304f83e154ff1b265a06c77d669506eb5c784fd864f10bdda6533` | **EXACT MATCH** | `4389c1 Version=20.101.91 (wlan=r1098710 c1 release2) FWID=01-68777be5` |
| `bcmdhd.cal` | 24,530 | `a16987752c7de8b026d18c1348f350a48ec062e2570c44d6c778847fab8cc801` | **EXACT MATCH** | Factory calibration NVRAM |
| `bcmdhd_clm.blob` | 16,260 | `5ae4086e69f310f7a67df3a1e8e3537f229205c1ce2d7ad520e4217b04044d64` | **EXACT MATCH** | Stock regulatory CLM matrix |

### Hardware GPIO Pinout
- `wl_reg_on`: `<&gpp14 2 GPIO_ACTIVE_HIGH>` (WLAN chip power enable)
- `wl_host_wake`: `<&gpa7 0 GPIO_ACTIVE_HIGH>` (Out-of-band host wake IRQ)
- `wl_dev_wake`: `<&gph2 5 GPIO_ACTIVE_HIGH>` (Device wake line; inactive in PCIe mode)

---

## 4. Module Delivery Details

- Output Path: `/tmp/opencode/gs101/bcmdhd-next/bcmdhd.ko`
- SHA256: `aa77329c9f9f217de2032a66a28ae847c81b54597592f2fc2e78f9a18a0c9b62`
- Checksum Manifest: `/tmp/opencode/gs101/bcmdhd-next/SHA256SUMS`
- Vermagic: `7.3.0-rc6-gs101 SMP preempt mod_unload aarch64`
- Steer Notification File: `/tmp/opencode/gs101/steer71-bcmdhd-next.txt`

---

## 5. Candidate 24 Hang Offline Analysis Summary

1. **Trigger & Disconnect**:
   - `cand24-boot.img` (commit `7bb4776fb`, `syscon-reboot` `SWRESET_SYSTEM`) and `cand24-vendor_boot.img` (commit `f02f25cdd`, DT `samsung,s6sy791`) were flashed at `07:47:25`.
   - Host logged clean disconnect upon `fastboot reboot` at `07:47:49`.
   - Zero subsequent USB re-enumeration occurred (no `18d1:4ee0` fastboot, no CDC-NCM, no descriptor `-71` errors).
2. **Analysis**:
   - Byte-level forensic extraction showed `cand24-boot.img` exactly matched repo `Image.lz4` with `SWRESET_SYSTEM`.
   - `cand24-vendor_boot.img` DTB differed from `cand23-vendor_boot.img` strictly by the `touchscreen@0` compatible string and size properties.
   - The silence without descriptor requests indicates an early stall or panic prior to USB gadget initialization (`g_ether` / ConfigFS) or bootloader handoff halt.
   - Zero flash or partition writes were performed. Deployment remains halted under STEER 70/71 rules.
