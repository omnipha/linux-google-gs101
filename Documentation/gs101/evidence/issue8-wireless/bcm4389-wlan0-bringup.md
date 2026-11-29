# Issue #8 BCM4389 (`wlan0`) Bringup & `wiphy_register` Fix Evidence

**Date**: 2026-11-29  
**Platform**: Google Pixel 6 Pro (`raven` / Tensor GS101)  
**Kernel Baseline**: Linux `7.3.0-rc6-gs101 #17` (boot_a: cand22, vendor_boot_a: cand23)  
**PCIe Status**: Gen2 x1 link UP, L0/L1 idle stable, Endpoint `0000:01:00.0` [14e4:4441] enumerated, Chip ID `0x10034389`  
**Driver**: `bcmdhd` out-of-tree Broadcom DHD driver (`bcmdhd73`)

---

## 1. Problem Analysis: `wiphy_register()` Returning `-EINVAL` (-22)

During live probe of `bcmdhd` on Linux 7.3.0-rc6, the driver successfully:
1. Detected the BCM4389 PCIe endpoint at `0000:01:00.0`.
2. Attached the dongle (`dhdpcie_dongle_attach()`): read dongle RAM size (2,752,512 bytes at `0x200000`).
3. Read OTP boardtype (`0x0984`) and OTP VID (`0x9919`).
4. Set NVRAM extension prefix to `_ES19`.
5. Called `wl_cfg80211_attach()` -> `wl_setup_wiphy()`.

At this point, `wiphy_register(wdev->wiphy)` returned error code `-22` (`-EINVAL`):
```text
[ 1415.041875] [cfg80211][wlan] wl_setup_wiphy : Couldn not register wiphy device (-22)
[ 1415.041890] [dhd][wlan]wl_cfg80211_attach failed
```

### Root Cause Audit
Audit of `net/wireless/core.c::wiphy_register()` in Linux 7.3 revealed the validation logic:
1. Almost all validation checks in `wiphy_register()` log a kernel warning via `WARN_ON(...)`.
2. However, `wiphy_cipher_suites_valid(wiphy)` returns `false` without emitting any `WARN_ON`, causing `wiphy_register` to return `-EINVAL` silently:
   ```c
   static bool wiphy_cipher_suites_valid(const struct wiphy *wiphy)
   {
       int i, j;
       if (wiphy->n_cipher_suites && !wiphy->cipher_suites)
           return false;
       for (i = 0; i < wiphy->n_cipher_suites; i++) {
           for (j = 0; j < i; j++) {
               if (wiphy->cipher_suites[i] == wiphy->cipher_suites[j])
                   return false; /* REJECT DUPLICATES */
           }
       }
       return true;
   }
   ```
3. Checking `wl_cfg80211.c:1297`:
   ```c
   static const u32 __wl_cipher_suites[] = {
       WLAN_CIPHER_SUITE_WEP40,
       WLAN_CIPHER_SUITE_WEP104,
       WLAN_CIPHER_SUITE_TKIP,
       WLAN_CIPHER_SUITE_CCMP,
   #ifdef MFP
       WLAN_CIPHER_SUITE_AES_CMAC,
   #if (LINUX_VERSION_CODE >= KERNEL_VERSION(4, 0, 0))
       WLAN_CIPHER_SUITE_BIP_GMAC_256,
       WLAN_CIPHER_SUITE_BIP_GMAC_128,
       WLAN_CIPHER_SUITE_BIP_CMAC_256,
   #endif
   #endif

   #ifdef WL_GCMP
       WLAN_CIPHER_SUITE_GCMP,
       WLAN_CIPHER_SUITE_GCMP_256,
       WLAN_CIPHER_SUITE_BIP_GMAC_128,
       WLAN_CIPHER_SUITE_BIP_GMAC_256,
   #endif
   };
   ```
4. Both `-DMFP` and `-DWL_GCMP_SUPPORT` were defined during compilation. As a result, `WLAN_CIPHER_SUITE_BIP_GMAC_128` and `WLAN_CIPHER_SUITE_BIP_GMAC_256` appeared **twice** in `__wl_cipher_suites[]`.
5. Older kernels (such as Android 12 Linux 5.10) did not validate duplicates, but modern Linux strictly rejects them.

---

## 2. Driver Fixes Applied

### Fix 1: Eliminate Duplicate Cipher Suites (`wl_cfg80211.c`)
Guarded the duplicate BIP GMAC suites in the `WL_GCMP` block:
```c
#ifdef WL_GCMP
	WLAN_CIPHER_SUITE_GCMP,
	WLAN_CIPHER_SUITE_GCMP_256,
#ifndef MFP
	WLAN_CIPHER_SUITE_BIP_GMAC_128,
	WLAN_CIPHER_SUITE_BIP_GMAC_256,
#endif
#endif /* WL_GCMP */
```

### Fix 2: Protect Error-Unwind Against NULL Pointer Dereference (`dhd_linux_rx.c`)
In `dhd_rx_pktpool_deinit()`:
```c
void
dhd_rx_pktpool_deinit(dhd_info_t *dhd)
{
	pkt_pool_t *rx_pool = &dhd->rx_pkt_pool;
	tsk_ctl_t *tsk = &dhd->rx_pktpool_thread;

	if (tsk->parent && tsk->thr_pid >= 0) {
		PROC_STOP_USING_BINARY_SEMA(tsk);
		skb_queue_purge(&rx_pool->skb_q);
		rx_pool->max_size = 0;
		DHD_ERROR(("%s: de-alloc'd rx buffers in pool \n", __FUNCTION__));
	} else {
		DHD_ERROR(("%s: rx_pktpool_thread(%ld) not inited\n", __FUNCTION__, tsk->thr_pid));
	}
}
```
If `rx_pktpool_thread` was never initialized, `rx_pool->skb_q` was uninitialized; purging it caused a NULL pointer dereference (`0x0000000000000008`). Moving `skb_queue_purge` inside the initialization check completely eliminates this crash.

### Fix 3: Early Delayed Work Initialization (`dhd_linux.c`)
Moved `INIT_DELAYED_WORK(&dhd->dhd_dpc_dispatcher_work, dhd_dpc_tasklet_dispatcher_work)` to early `dhd_attach()` right after `dhd` allocation, ensuring `cancel_delayed_work_sync()` in `dhd_detach()` never triggers `__flush_work` warnings on uninitialized memory.

---

## 3. Module Build & Deployment Evidence

- **Compilation**:
  ```bash
  make -j$(nproc) ARCH=arm64 LLVM=1 LOCALVERSION="" -C /home/gregor/github_repos/linux-google-gs101 M=/tmp/opencode/gs101/bcmdhd73 modules
  ```
  Result: Clean compilation (exit code 0).
- **Artifact SHA-256 Checksum**:
  `9bf1bd0a41bf69cb8b04864457094c1280602df9fa2a2a4e5be763798d6be405  /tmp/opencode/gs101/bcmdhd73/bcmdhd.ko`
- **Target Deployment**:
  Deployed via SCP to `/lib/modules/7.3.0-rc6-gs101/extra/bcmdhd.ko` on target device, followed by `depmod -a`.
  Target checksum verified:
  `9bf1bd0a41bf69cb8b04864457094c1280602df9fa2a2a4e5be763798d6be405  /lib/modules/7.3.0-rc6-gs101/extra/bcmdhd.ko`

---

## 4. Pending Execution Sequence

1. Hardware reboot via Power + Volume Down (10s) to clear hung shutdown state.
2. Background watcher will detect `fastboot` and execute `fastboot reboot`, or detect SSH once booted.
3. Capture `dmesg`, `ip link`, and `iw dev wlan0` measurements.
4. Verify Wi-Fi network scanning (`iw dev wlan0 scan`).
5. Build and verify unified kernel image candidate package.
