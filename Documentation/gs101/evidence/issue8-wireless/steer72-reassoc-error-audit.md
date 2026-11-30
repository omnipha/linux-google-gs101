# STEER 72: bcmdhd Reassociation Error & -EINTR (-4) Spin Loop Audit

**Date**: 2026-11-30  
**Target Hardware**: Google Pixel 6 Pro (`raven`, Tensor GS101 SoC)  
**Kernel**: `Linux mb010 7.3.0-rc6-gs101 #17`  
**Delivered Module**: `/tmp/opencode/gs101/bcmdhd-next/bcmdhd.ko`  
**SHA256**: `7ccc0077b9c7864340cca52cc6c766a38cf54f4039be7a9267608b82b2acbbda`  

---

## 1. Problem Description & Root Cause

Under NetworkManager + wpa_supplicant on Candidate 22 kernel (`9bdc674b...`), a connection freeze occurred without a firmware trap:
- **11:58:03**: wlan0 connected to SSID `MINDSTORMS` (5620 MHz, bssid `..0d`), ping OK. At uptime 277 s, a firmware roam succeeded (`..0e` -> `..0d`).
- **12:00:10**: wpa_supplicant received a WNM "Preferred List Available" notification and triggered a reassociation request.
- **Kernel Trace**:
  * `wl_sync_fw_assoc_states()` observed `wl_get_drv_status(cfg, CONNECTED, dev) == TRUE` and `wl_reassoc_support == TRUE`, flagging `assoc_info.reassoc = true`.
  * `wl_cfg80211_connect()` dispatched `wl_handle_reassoc()`, issuing `wldev_ioctl_set(dev, WLC_REASSOC, ...)`.
  * Due to an auth timeout (10 s) or AP drop, firmware returned `BCME_NOTUP` (-4).
  * `wl_handle_reassoc()` logged `reassoc failed, error=-4` and returned `-4`.
  * `wl_cfg80211_connect()` exited through `fail:`, returning `-4` directly to cfg80211.
  * In the Linux kernel `connect` handler, returning `-4` is interpreted as `-EINTR` (`Interrupted system call`).
  * Crucially, `fail:` did NOT clear the driver's internal `CONNECTED` flag nor did it cancel the firmware association.
  * wpa_supplicant received `-EINTR` and immediately retried in a tight spin loop (consuming 1m45s CPU time in 4m33s).
  * Every retry saw `CONNECTED == TRUE`, attempted `WLC_REASSOC` again, and returned `-4` (`-EINTR`) repeatedly.
  * When wpa_supplicant attempted to disconnect, `wl_cfg80211_disconnect()` waited for a firmware event that was never generated, leaving `CONNECTED` set.

---

## 2. Kernel Driver Modifications (`wl_cfg80211.c`)

In `/tmp/opencode/gs101/bcmdhd-next-src/wl_cfg80211.c`:

### 2.1 Fallback from Failed Reassociation to Standard Join (`wl_cfg80211_connect`)
Instead of aborting with error `-4` when `wl_handle_reassoc()` fails:
- The driver logs the failure and clears stale `CONNECTING` and `CONNECTED` flags.
- Issues `wldev_ioctl_set(dev, WLC_DISASSOC, NULL, 0)` to cancel any half-open association in firmware.
- Clears `assoc_info.reassoc = false` and sets `CONNECTING`.
- Seamlessly falls back to full standard association:
  1. `wl_config_assoc_security()`
  2. `wl_get_assoc_channels()`
  3. `wl_config_assoc_ies()`
  4. `wl_handle_join()`
- This allows the connection attempt to succeed as a fresh association even after a failed reassoc.

### 2.2 Error Mapping in `wl_cfg80211_connect` Exit Path
In `fail:`:
- Unconditionally clears `CONNECTING` and `CONNECTED` driver statuses.
- Cancels pending firmware joins via `wldev_ioctl_set(dev, WLC_DISASSOC, NULL, 0)`.
- Broadcom error code `BCME_NOTUP` (-4) or any `-4` / `-EINTR` is explicitly mapped to standard Linux `-EIO`:
  ```c
  if (err == BCME_NOTUP || err == -4 || err == -EINTR) {
      err = -EIO;
  }
  ```
  This eliminates the `-EINTR` return code, preventing wpa_supplicant from entering a 100% CPU spin loop.

### 2.3 Unconditional State Reset on Disconnect (`wl_cfg80211_disconnect`)
At `exit:` of `wl_cfg80211_disconnect()`:
- Unconditionally clears `CONNECTING`, `CONNECTED`, and `DISCONNECTING` driver statuses.
- Calls `wl_link_down(cfg)` to reset cfg80211 link state.
- Issues `wldev_ioctl_set(dev, WLC_DISASSOC, NULL, 0)` to guarantee firmware returns to unassociated idle state.

### 2.4 Firmware Association Validation (`wl_sync_fw_assoc_states`)
Before setting `info->reassoc = true`:
- The driver queries firmware via `wldev_ioctl_get(dev, WLC_GET_BSSID, &bssid, ETHER_ADDR_LEN)`.
- If the firmware returns an error or a NULL BSSID (meaning it is not genuinely associated), `is_reassoc` is forced to `false` and `wl_clr_drv_status(cfg, CONNECTED, dev)` is called.
- The connection request falls through to mismatch cleanup and normal join.

---

## 3. Module Delivery Details

- **Module Path**: `/tmp/opencode/gs101/bcmdhd-next/bcmdhd.ko`
- **SHA256**: `7ccc0077b9c7864340cca52cc6c766a38cf54f4039be7a9267608b82b2acbbda`
- **Checksum Manifest**: `/tmp/opencode/gs101/bcmdhd-next/SHA256SUMS`
- **Vermagic**: `7.3.0-rc6-gs101 SMP preempt mod_unload aarch64`
- **Steer Notification File**: `/tmp/opencode/gs101/steer72-bcmdhd-next.txt` (and updated `/tmp/opencode/gs101/steer71-bcmdhd-next.txt`)
