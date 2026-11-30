# STEER 73: bcmdhd AP Roaming Teardown & Link Gap Audit

**Date**: 2026-11-30  
**Target Hardware**: Google Pixel 6 Pro (`raven`, Tensor GS101 SoC)  
**Kernel Baseline**: `Linux mb010 7.3.0-rc6-gs101 #17`  
**Delivered Module**: `/tmp/opencode/gs101/bcmdhd-next/bcmdhd.ko`  
**SHA256**: `af90700c457c026b69a5b1f364be41541ed83e6400efbde0ba52130da9daef99`  
**Vermagic**: `7.3.0-rc6-gs101 SMP preempt mod_unload aarch64`  

---

## 1. Problem Description & Telemetry

On Candidate 22 kernel with previous `bcmdhd.ko` (`7ccc0077...`), stability was restored with no firmware traps, no ACPM hangs, and no `-EINTR` spins. However, link gaps of 10–50 seconds were observed during AP roaming:
- **Evidence Timestamps**: 12:15, 12:57–12:58, and 13:30 (at uptime 2893 s).
- **Kernel & Event Flow Trace**:
  1. An AP in the multi-BSS network (`MINDSTORMS`, BSSIDs `..0d` and `..0e`) issued an 802.11v BSS Transition Management Request with WNM "Preferred List Available".
  2. The Broadcom firmware triggered an autonomous roam: `WLC_E_ROAM_PREP 32 reason 1`.
  3. `wl_notify_roam_prep_status()` throttled transmission queues via `dhdp->dequeue_prec_map = 1 << dhdp->flow_prio_map[PRIO_8021D_NC]`, blocking standard data traffic (TID 0) during roam prep (`dhd_bus_schedule_queue: roam in progress, tid 0 is not in precedence map 0x8`).
  4. Firmware completed reassoc: `WLC_E_REASSOC ... SUCCESS`.
  5. The driver reported `cfg80211_roamed()` to upper layer: `wl_bss_roaming_done: Report roam event to upper layer. 04:xx:xx:xx:xb:0d`.
  6. Standard Linux userspace (`wpa_supplicant` / NetworkManager on non-FT WPA2-PSK) received the driver-autonomous roam event, did not have Fast BSS Transition keys, issued `WLC_SCB_DEAUTHORIZE`, and initiated a full scan (`LEGACY_SCAN sync ID: 31`).
  7. The target AP transmitted EAPOL 4-way handshake M1, but `wpa_supplicant` was occupied with channel scanning and did not respond with M2.
  8. After 4 retries across 4 seconds, the AP timed out the 4-way handshake and transmitted `WLC_E_DEAUTH_IND reason 15` (4-way handshake timeout).
  9. `wl_handle_link_down()` processed `DEAUTH_IND`, issued `wl_cfg80211_disassoc(ndev, WLAN_REASON_DEAUTH_LEAVING)` (reason 3) to firmware, and reported `CFG80211_DISCONNECTED` to cfg80211.
  10. `wpa_supplicant` tore down the connection completely, entered a full scan, re-associated, and requested DHCP, causing an interruption of 10 to 50 seconds.

---

## 2. Driver Hardening & Roaming Suppression

In `/tmp/opencode/gs101/bcmdhd-next-src/`:

### 2.1 Autonomous Roaming Suppression (`roam_disable` Knob)
To prevent the firmware from autonomously abandoning a working AP association:
1. **Module Parameter**:
   Added `roam_disable` (default `1` = disabled, `0` = enabled):
   ```c
   int roam_disable = 1;
   module_param(roam_disable, int, 0644);
   MODULE_PARM_DESC(roam_disable, "Disable autonomous firmware roaming and RCROAM (1=disabled, 0=enabled)");
   ```
2. **Pre-init Enforcement (`dhd_linux.c`)**:
   In `dhd_preinit_ioctls()`, `roamvar` is initialized to `roam_disable ? 1 : 0`, sending `roam_off 1` to firmware at probe time.
3. **Driver Attachment (`wl_cfg80211.c`)**:
   In `wl_cfg80211_attach()`, initializes `cfg->disable_fw_roam = TRUE` when `roam_disable` is set.
4. **VIF & Linkup Roam Guard (`wl_cfgvif.c`)**:
   - In `wl_roam_off_config()`, overrides `val = TRUE` if `roam_disable` is active.
   - In `wl_roam_config()`, on `ROAM_CONF_LINKUP`, prevents re-enabling roam or turning on RCROAM:
     ```c
     if (roam_disable || cfg->disable_fw_roam) {
         cfg->disable_fw_roam = TRUE;
         wl_roam_off_config(dev, TRUE);
         wl_android_rcroam_turn_on(dev, FALSE);
         return;
     }
     ```
5. **RCROAM Suppression (`wl_android.c`)**:
   In `wl_android_rcroam_turn_on()`, forces `rcroam_enab = 0` when `roam_disable` is set, ignoring WNM BSS transition requests.

### 2.2 Non-Disruptive Roam Handling & Teardown Deferral
For cases where roaming is explicitly allowed or triggered:
1. **Queue Unthrottling (`wl_cfg80211.c:wl_notify_roam_prep_status`)**:
   Sets `cfg->roam_in_progress = true` and leaves queues open (`dhdp->dequeue_prec_map = ALLPRIO`), preventing traffic starvation and allowing EAPOL handshake frames to flow.
2. **Disassoc Deferral (`wl_cfg80211.c:wl_handle_link_down`)**:
   When `cfg->roam_in_progress` is set during a transient deauth event, the driver skips issuing `wl_cfg80211_disassoc(ndev, WLAN_REASON_DEAUTH_LEAVING)` to firmware, avoiding an unrecoverable link teardown.
3. **State Cleanup**:
   Resets `cfg->roam_in_progress = false` upon roam completion (`wl_bss_roaming_done`), timer expiry (`wl_roam_timeout`), or teardown.

---

## 3. Module Delivery Manifest

- **Module Path**: `/tmp/opencode/gs101/bcmdhd-next/bcmdhd.ko`
- **SHA256**: `af90700c457c026b69a5b1f364be41541ed83e6400efbde0ba52130da9daef99`
- **Checksum Manifest**: `/tmp/opencode/gs101/bcmdhd-next/SHA256SUMS`
- **Vermagic**: `7.3.0-rc6-gs101 SMP preempt mod_unload aarch64`
- **Struct Module Size**: `1216` B (matches running kernel `#17`)
- **Parameters**: `roam_disable:int` (default 1)
- **Device Write Status**: No device flash, reboot, or partition writes performed.
