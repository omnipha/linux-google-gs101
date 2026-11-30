# STEER 74: bcmdhd EAPOL TPTK MIC & Pending Join State Cleanup Audit

**Date**: 2026-11-30  
**Target Hardware**: Google Pixel 6 Pro (`raven`, Tensor GS101 SoC)  
**Kernel Baseline**: `Linux mb010 7.3.0-rc6-gs101 #17`  
**Delivered Module**: `/tmp/opencode/gs101/bcmdhd-next/bcmdhd.ko`  
**SHA256**: `6d3dc0a87fc83e1d34b81ec94782a16d80eb3c15e5be2e9733103e2d1b3a01c9`  
**Vermagic**: `7.3.0-rc6-gs101 SMP preempt mod_unload aarch64`  
**Struct Module Size**: `1216` B (`.gnu.linkonce.this_module` = `0x4c0`)  

---

## 1. Problem Telemetry & Root Cause Analysis

### 1.1 Symptoms under Module `af90700c` (Boot 13:33)
Supervisor tested module `af90700c` (from STEER 73 turn at 13:29, installed 13:31) and reverted to `7ccc0077` at 13:37:
- Initial association succeeded and maintained gateway ping for ~133 seconds (`13:33:44` to `13:35:37`, `up=21` to `up=133.89 gw=ok trap=0`).
- At `13:35:44`, gateway ping failed (`gw=FAIL`).
- `wpa_supplicant` log output:
  * `"WPA: Invalid EAPOL-Key MIC when using TPTK - ignoring TPTK"`
  * `"4-Way Handshake failed"`
  * `"WRONG_KEY" temp-disable`
  * Subsequent reconnect attempts failed with:
    `"Association request to the driver failed" / "nl80211: kernel reports: Match already configured"` (`-EALREADY`)
- NetworkManager remained stuck in `need-auth`, `wlan0` never acquired an IP address, 100% packet loss. No firmware trap occurred.

### 1.2 Root Cause Decomposition
1. **Unsafe Disassociation Bypass (`wl_handle_link_down`)**:
   In `af90700c`, `wl_handle_link_down()` suppressed calling `wl_cfg80211_disassoc(ndev, WLAN_REASON_DEAUTH_LEAVING)` whenever `cfg->roam_in_progress` was asserted. However, the driver still dispatched `CFG80211_DISCONNECTED()` to the OS network stack. This created an desynchronization: Linux userspace (`wpa_supplicant`) considered the link completely down, while the Broadcom firmware dongle remained internally associated (or half-associated) with cached BSSID and tentative PTK (`TPTK`) keys.
2. **Reassociation Path Triggering Stale Key Negotiation (`wl_sync_fw_assoc_states`)**:
   When `wpa_supplicant` initiated a subsequent connection request via `nl80211_connect`, `wl_sync_fw_assoc_states()` observed `wldev_ioctl_get(dev, WLC_GET_BSSID) != NULL`, flagged `info->reassoc = true`, and called `wl_handle_reassoc()` instead of `wl_handle_join()`. Because standard Linux `wpa_supplicant` on WPA2-PSK does not coordinate Broadcom proprietary driver-level reassoc, `wpa_supplicant` generated a fresh `SNonce` and expected a standard clean 4-way handshake, while the firmware/AP used the reassociation state machine. When EAPOL Message 3 arrived, `wpa_supplicant` evaluated the MIC against its tentative PTK (`TPTK`), detected a hash mismatch (`"Invalid EAPOL-Key MIC when using TPTK"`), dropped the packet, and flagged `WRONG_KEY`.
3. **Pending Frame Registration Collision (`-EALREADY` / `"Match already configured"`)**:
   Because the failed connection was not cleanly terminated in `bcmdhd`, `wpa_supplicant` attempted to re-register its frame match filters with `cfg80211_mlme_register_mgmt()`, which returned `-EALREADY` (`net/wireless/mlme.c:770`: `"Match already configured"`).
4. **Pre-init `roam_off` Invalidation**:
   In `af90700c`, the `roam_off` iovar call in `dhd_linux.c:dhd_preinit_ioctls()` was guarded by `#if defined(ROAM_ENABLE)`. Because `ROAM_ENABLE` was not defined in the build CFLAGS, `roam_off = 1` was never delivered to the firmware at initialization time, permitting autonomous firmware roaming attempts.

---

## 2. Driver Hardening & Corrective Implementation

In `/tmp/opencode/gs101/bcmdhd-next-src/`:

### 2.1 Clean Fresh Join Guarantee (`wl_cfg80211.c:wl_sync_fw_assoc_states`)
- When `roam_disable = 1` is active, `is_reassoc` is explicitly forced to `false`.
- All connection requests from `wpa_supplicant` are guaranteed to follow the standard full join path (`wl_config_assoc_security` -> `wl_get_assoc_channels` -> `wl_config_assoc_ies` -> `wl_handle_join`), executing a clean 4-way handshake from scratch.
- The `WLC_GET_BSSID` validation check is hardened with `!ETHER_ISNULLADDR(bssid)` to prevent false mismatch cleanups on unassociated interfaces:
  ```c
  if (roam_disable) {
      is_reassoc = false;
  } else if (wl_get_drv_status(cfg, CONNECTED, dev) && wl_reassoc_support) {
      if (wldev_ioctl_get(dev, WLC_GET_BSSID, &bssid, ETHER_ADDR_LEN) == 0 &&
          !ETHER_ISNULLADDR(bssid)) {
          is_reassoc = true;
      } else {
          wl_clr_drv_status(cfg, CONNECTED, dev);
      }
  }
  ```

### 2.2 Unconditional Firmware Disassociation on Link Down (`wl_cfg80211.c:wl_handle_link_down`)
- Removed the conditional `if (!cfg->roam_in_progress)` check.
- `wl_cfg80211_disassoc(ndev, WLAN_REASON_DEAUTH_LEAVING)` is now called unconditionally whenever a link down occurs, ensuring the firmware drops any half-open association or tentative PTK before cfg80211 is notified.

### 2.3 Comprehensive Teardown on Disconnect & Failure (`wl_post_linkdown_ops` & `wl_cfg80211_disconnect`)
- In `wl_post_linkdown_ops()`:
  * Clears `CONNECTING`, `AUTHORIZED`, `CONNECTED`, and `DISCONNECTING` driver status bits.
  * Issues `wldev_ioctl_set(ndev, WLC_DISASSOC, NULL, 0)`.
  * Resets `ifp->recv_reassoc_evt = FALSE` and `ifp->post_roam_evt = FALSE` to prevent EAPOL M1 frame drops.
  * Cancels pending `m4state_work` delayed work.
- In `wl_cfg80211_connect()`:
  * Pre-cleans any stale `CONNECTING` status and cancels pending joins with `WLC_DISASSOC` before starting a new connection attempt.
  * Resets `ifp->recv_reassoc_evt = FALSE` and `ifp->post_roam_evt = FALSE`.
- In `wl_cfg80211_disconnect()`:
  * Resets all driver state bits, calls `wl_link_down(cfg)`, sends `WLC_DISASSOC`, and clears EAPOL tracking flags.

### 2.4 Unconditional Autonomous Roam & RCROAM Suppression
- In `dhd_linux.c`: sends `roam_off = 1` unconditionally during device initialization in `dhd_preinit_ioctls()` (independent of `#ifdef ROAM_ENABLE`).
- In `wl_android.c`: forces `rcroam_enab = 0` in `wl_android_rcroam_turn_on()`, instructing firmware to ignore WNM 802.11v BSS Transition Management requests.
- In `wl_cfgvif.c`: enforces `roam_off = 1` and `rcroam = 0` on `ROAM_CONF_LINKUP`.
- In `wl_notify_roam_prep_status()`: sets `dhdp->dequeue_prec_map = ALLPRIO` so handshake frames are never starved during any transient state.

---

## 3. Verification & Build Artifacts

1. **Build Execution**:
   ```bash
   make -j$(nproc) ARCH=arm64 LLVM=1 LOCALVERSION="" -C /home/gregor/github_repos/linux-google-gs101 M=/tmp/opencode/gs101/bcmdhd-next-src modules
   ```
   Completed with exit code `0` (clean build, 0 warnings).

2. **ELF & Vermagic Verification**:
   - **Path**: `/tmp/opencode/gs101/bcmdhd-next/bcmdhd.ko`
   - **SHA256**: `6d3dc0a87fc83e1d34b81ec94782a16d80eb3c15e5be2e9733103e2d1b3a01c9`
   - **Vermagic**: `7.3.0-rc6-gs101 SMP preempt mod_unload aarch64`
   - **Struct Module Size**:
     ```
     readelf -W -S bcmdhd.ko | grep this_module
     [36] .gnu.linkonce.this_module PROGBITS 0000000000000000 2c1780 0004c0 00 WA 0 0 64
     ```
     Size `0x4c0` = `1216` B (matches running `#17` kernel).
   - **Module Parameters**:
     `roam_disable: int` (default 1 = disabled)

3. **Checksum Manifest**:
   - `/tmp/opencode/gs101/bcmdhd-next/SHA256SUMS`:
     ```
     6d3dc0a87fc83e1d34b81ec94782a16d80eb3c15e5be2e9733103e2d1b3a01c9  bcmdhd.ko
     ```
   - Manifest notification: `/tmp/opencode/gs101/steer74-bcmdhd-next.txt`

4. **Device Guardrails**:
   - No device flash, reboot, or partition writes performed.
   - Module delivered strictly to `/tmp/opencode/gs101/bcmdhd-next/` for supervisor validation.
