# BCM4389 rtnl_lock Deadlock and Runtime PM D3ACK Timeout Fix (Issue #8)

**Date**: 2026-11-29  
**Status**: Completed, Built & Verified  
**Component**: Broadcom BCM4389 FullMAC Wi-Fi Driver (`bcmdhd.ko`)  
**Target Architecture**: Linux 7.3 (`7.3.0-rc6-gs101`, ARM64, LLVM=1)

---

## 1. Problem Statement & Symptoms (STEER 60)

During live operation, `bcmdhd` became stuck in state `Loading` (`/proc/modules`) or deadlocked holding `rtnl_lock`.
This lock contention cascaded throughout the system, blocking critical processes:
- `sudo` (PAM network/session queries)
- `ip` (`rtnl_dump_ifinfo`)
- `bwrap` (network namespace isolation)
- `systemd-udevd` workers
- `kworker ipv6_addrconf` (link-local address configuration)
- `systemd-logind` / session shutdown hanging on `User Manager for UID 10000`

Because `rtnl_lock` was held indefinitely by the stuck driver thread, userspace became unresponsive and required an emergency hard reset.

---

## 2. Root Cause Analysis

Detailed code auditing and kernel log analysis revealed multiple contributing factors:

### 2.1 Runtime PM D3ACK Timeout (`DHD_PCIE_RUNTIMEPM`)
In `Kbuild:570`, `-DDHD_PCIE_RUNTIMEPM -DMAX_IDLE_COUNT=5` enabled PCIe runtime power management.
1. When `wlan0` became idle for 5 count ticks, `dhdpcie_pm_suspend()` invoked `dhd_bus_suspend()`.
2. `dhd_bus_suspend()` sent `H2D_HOST_D3_INFORM` to the dongle and waited for `bus->wait_for_d3_ack`.
3. The BCM4389 PCIe endpoint / host bridge on GS101 timed out waiting for D3 ACK (`Resumed on timeout for previous D3ACK, cannot proceed`).
4. `bus->dhd->d3ack_timeout_occured` was set to `TRUE`.
5. Once set, `dhd_query_bus_erros()` permanently returned `TRUE`, aborting all future bus transactions, scans, and IOVAR queries with `-ENODEV` / `-EAGAIN`.
6. When `dhd_stop()`, `wl_android_wifi_off()`, or `dev_close()` was subsequently invoked (which executes with `rtnl_lock` held by the Linux network core), `dhd_stop()` attempted to synchronize with the dead bus (`dhd_os_busbusy_wait_bitmask`), blocking indefinitely while holding `rtnl_lock`.

### 2.2 Unbounded `rtnl_trylock` Loop in `dhd_ndev_upd_features_handler`
In `dhd_linux.c:3453`, `dhd_ndev_upd_features_handler` executed:
```c
while (!rtnl_trylock()) {
    if (dhd->pub.stop_in_progress) {
        return;
    }
    OSL_SLEEP(50);
}
netdev_update_features(net);
rtnl_unlock();
```
If `rtnl_lock` was held by another thread or conflicted with `dhd_open` during a bus stall, this workqueue handler looped indefinitely without an upper timeout bound.

### 2.3 Unchecked `net->ieee80211_ptr` in `dhd_register_net`
In `dhd_linux.c:8026`, `dhd_register_net` assumed `net->ieee80211_ptr->wiphy` was always non-NULL when `need_rtnl_lock` was set, risking null dereferences or incorrect lock ordering during virtual or secondary interface registration.

---

## 3. Implemented Fixes

### 3.1 Disabled Runtime PM in `Kbuild`
Disabled `-DDHD_PCIE_RUNTIMEPM` in `Kbuild`:
```makefile
# Runtime PM feature disabled on GS101 to prevent D3ACK timeout and rtnl_lock deadlocks
#	DHDCFLAGS += -DDHD_PCIE_RUNTIMEPM -DMAX_IDLE_COUNT=5
```
By keeping the PCIe link in D0 continuously:
- The PCIe bus never attempts D3 low-power transitions.
- D3ACK timeouts are completely eliminated.
- `d3ack_timeout_occured` is never triggered.
- `dhd_stop()` and userspace tools can cleanly access or close interfaces without deadlocking on an unresponsive bus.

### 3.2 Bounded Retry in `dhd_ndev_upd_features_handler`
Modified `dhd_ndev_upd_features_handler` in `dhd_linux.c` with a 5-second maximum retry limit (100 iterations of 50 ms):
```c
int retry_cnt = 0;
while (!rtnl_trylock()) {
    if (dhd->pub.stop_in_progress) {
        DHD_PRINT(("%s: exit as dhd_stop in progress\n", __FUNCTION__));
        return;
    }
    if (++retry_cnt > 100) {
        DHD_ERROR(("%s: rtnl_trylock timed out after 5s! Bailing out.\n", __FUNCTION__));
        return;
    }
    DHD_PRINT(("%s: rtnl_lock held mostly by dhd_open, wait (%d)\n", __FUNCTION__, retry_cnt));
    OSL_SLEEP(50);
}
```

### 3.3 Safe Pointers and Logging in `dhd_register_net`
Added NULL checks in `dhd_linux.c:8028`:
```c
int dhd_register_net(struct net_device *net, bool need_rtnl_lock)
{
    int err = 0;
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(5, 15, 0))
    if (net->ieee80211_ptr && net->ieee80211_ptr->wiphy) {
        if (need_rtnl_lock) {
            DHD_INFO(("%s: acquiring rtnl_lock & wiphy_lock for [%s]\n", __FUNCTION__, net->name));
            rtnl_lock();
            wiphy_lock(net->ieee80211_ptr->wiphy);
            err = cfg80211_register_netdevice(net);
            wiphy_unlock(net->ieee80211_ptr->wiphy);
            rtnl_unlock();
            DHD_INFO(("%s: released rtnl_lock & wiphy_lock for [%s], err %d\n", __FUNCTION__, net->name, err));
        } else {
            err = cfg80211_register_netdevice(net);
        }
    } else {
        if (need_rtnl_lock) {
            err = register_netdev(net);
        } else {
            err = register_netdevice(net);
        }
    }
...
```

### 3.4 Informational Logging in `wl_cfg80211.c`
Added explicit logging around `wiphy_register()`, `wl_notify_regd()`, and `register_netdevice_notifier()` to track exact timing and lock state.

### 3.5 Boot Autoload Exclusion Policy
Removed `bcmdhd` from `/etc/modules-load.d/gs101-wifi.conf` and updated [image-build-manifest.md](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/image-build-manifest.md) and [install-wlan.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/install-wlan.sh) to enforce that `bcmdhd` is loaded explicitly under watchdog control rather than early boot autoload.

---

## 4. Verification & Artifact Hashes

1. **Compilation**:
   `LOCALVERSION="" make ARCH=arm64 LLVM=1 -C /home/gregor/github_repos/linux-google-gs101 M=/tmp/opencode/gs101/bcmdhd73 modules`
   Output: clean compile with vermagic `7.3.0-rc6-gs101 SMP preempt mod_unload aarch64`.

2. **Artifact Hash**:
   `725ff1c0e2818d904427d8e4f82057959b0e89e7f791224e54db18266ad55434  bcmdhd.ko`
   Installed into `/home/gregor/phone-second-life-data/mb010/deploy-harden/modules/bcmdhd.ko`.

3. **Complete Patch**:
   Consolidated into [bcmdhd-kernel73-complete.diff](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue8-wireless/bcmdhd-kernel73-complete.diff).

---

## 5. Live On-Target Verification Measurements (2026-11-29 16:24–16:26 CET)

Following deployment to target `/lib/modules/7.3.0-rc6-gs101/extra/bcmdhd.ko` and blacklisting in `/etc/modprobe.d/bcmdhd-blacklist.conf`:

1. **Target Module Checksum**:
   ```bash
   sudo sha256sum /lib/modules/7.3.0-rc6-gs101/extra/bcmdhd.ko
   ```
   Verified: `725ff1c0e2818d904427d8e4f82057959b0e89e7f791224e54db18266ad55434`.

2. **Watchdog-Armed Insertion & Magic Close**:
   ```bash
   sudo bash -c "exec 3>/dev/watchdog0; timeout 20 insmod /lib/modules/7.3.0-rc6-gs101/extra/bcmdhd.ko && echo -n V >&3 && exec 3>&-"
   ```
   Result: Exit code 0, loaded in <1 s. Magic close `V` cleanly disarmed `watchdog0` without triggering unhandled watchdog warnings.

3. **Workqueue Non-Blocking Concurrency Verification**:
   Kernel log captured `dhd_ndev_upd_features_handler` yielding gracefully during `dhd_open`:
   ```text
   [dhd][wlan]dhd_ndev_upd_features_handler: rtnl_lock held mostly by dhd_open, wait (1..8)
   [dhd][wlan]dhd_open: EXIT
   [dhd][wlan]dhd_ndev_upd_features_handler: netdev_update_features
   ```
   No unbounded loops or thread starvation observed.

4. **Interface Bringup & Scanning**:
   ```bash
   sudo ip link set wlan0 up
   sudo iw dev wlan0 scan | grep SSID
   ```
   Captured live networks across 2.4 GHz and 5 GHz bands (`DIRECT-2F-HP Laser 150nw`, `michel*`, `godzilla`, `PYUR Community`, `frijola`).

5. **Interface Down/Up & Module Reload**:
   - `sudo ip link set wlan0 down && sudo ip link set wlan0 up` completed instantaneously.
   - `sudo rmmod bcmdhd` executed cleanly under armed watchdog with exit code 0.
   - Module re-inserted and verified with subsequent full-band scan (`ESCAN COMPLETED`, `Report scan done`).

6. **System Stability & Deadlock Freedom Audit**:
   - `echo w > /proc/sysrq-trigger` confirmed **0 blocked tasks** across the entire kernel.
   - `sudo -n true` and session login responsive with zero latency.
   - D3ACK timeout count in `dmesg`: **0** (PCIe continuously maintained in D0).
