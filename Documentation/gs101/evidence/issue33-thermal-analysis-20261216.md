# Issue #33: GS101 `big-thermal` Critical Shutdown Analysis & `cand32-thermal` Offline Build Evidence (2026-12-16)

## Scope & Device State Notice

- Per Issue #33 and repository policy (`AGENTS.md`), zero device I/O, flashing, rebooting, or poweroff was performed during this build and offline verification run.
- Offline compilation, DTB inspection, filter unit tests, logger mock tests, `e2fsck -n`, `audit-endimage.sh`, and `flash-cand32-thermal.sh --check` are **not** proof of live device boot, runtime ACPM firmware behavior, or 60-minute thermal stability until flashed and observed on `mb010`.
- The active `openclaw-gateway.service` workaround (`CPUAffinity=0-3`, `CPUQuota=250%`, `Nice=10`) is preserved untouched.

---

## 1. Root-Cause Findings (Code, Protocol, and DT Audit)

1. **Unvalidated ACPM TMU reads & `s8` vs `u8` protocol mismatch**:
   - [`drivers/firmware/samsung/exynos-acpm-tmu.c`](../../../drivers/firmware/samsung/exynos-acpm-tmu.c): `struct acpm_tmu_rx` declared `s8 temp`, whereas the reference `soc-gs` `struct tmu_ipc_response` (`exynos_acpm_tmu.h`) defines byte 7 as unsigned `u8 temp`. Values `128..255` (such as `0xff` error/sentinel) previously wrapped to negative `-128..-1` C.
   - [`drivers/thermal/samsung/gs101_acpm_tmu.c`](../../../drivers/thermal/samsung/gs101_acpm_tmu.c): `gs101_acpm_tmu_get_temp()` passed raw `temp_c * 1000` directly to the Linux thermal core with no range check, no transient jump/spike filter, and no confirmation before `thermal_zone_device_critical()` invoked `__hw_protection_trigger(..., 0, HWPROT_ACT_DEFAULT)` (`orderly_poweroff(true)` on a single `>= 105000` mC sample).

2. **`step_wise` + 5 s idle polling + single-cluster DT cooling insufficient for GS101**:
   - [`arch/arm64/boot/dts/exynos/google/gs101.dtsi`](../../../arch/arm64/boot/dts/exynos/google/gs101.dtsi): `big-thermal`, `mid-thermal`, and `little-thermal` used `polling-delay = <5000>` (5 s blind window at idle), `polling-delay-passive = <1000>`, a single passive trip at `75000` mC, and default `step_wise` governor (`CONFIG_THERMAL_DEFAULT_GOV_STEP_WISE=y`). Because `cpu6` (`cpucl2_opp_table`) has 17 OPPs (2802 MHz down to 500 MHz, `dynamic-power-coefficient = <650>`), `step_wise` takes 16 s to step down one OPP at a time, and `big-thermal` previously controlled only `cpu6` (not `cpu4` or `cpu0`).
   - Meanwhile, `cpufreq-dt` already registers Energy Model performance domains from `dynamic-power-coefficient` (`70` / `284` / `650`) and `opp-microvolt` in `gs101.dtsi`, enabling `power_allocator` (IPA) directly.
   - `g3d-thermal`, `isp-thermal`, and `tpu-thermal` remain critical-only (`105000` mC) with `polling-delay = <1000>` because mainline GS101 DT has no GPU OPP/devfreq clock table (`gpu@1c500000` uses fixed `ext_24_5m`) and no ISP/TPU device nodes.

3. **`thermal_zone0` vs `thermal_zone1` index swap across boots**:
   - In `gs101_acpm_tmu.c`, sensor ID `0` is always `big-thermal` (`thermal-sensors = <&acpm_tmu 0>`).
   - `thermal_zoneN` indices shift across boots (`thermal-guard-20261204.log`: `zone0=big-thermal`, `zone1=max170xx_battery`; `stability-30m-20261204.log`: `zone0=max170xx_battery`, `zone1=big-thermal`; Issue #33 live boot: `zone0=big-thermal`, ..., `zone6=max170xx_battery`) due to async probe ordering between `gs101-acpm-tmu` and `max17042_battery` (`power_supply_core.c`) allocating IDs from `thermal_tz_ida`.
   - Userspace telemetry must match zones by `type` rather than `thermal_zoneN` index.

---

## 2. Implemented Changes

1. **ACPM TMU Protocol & Sensor Validation**:
   - [`drivers/firmware/samsung/exynos-acpm-tmu.c`](../../../drivers/firmware/samsung/exynos-acpm-tmu.c): Changed `acpm_tmu_rx.temp` from `s8` to `u8`.
   - [`drivers/thermal/samsung/gs101_acpm_tmu.c`](../../../drivers/thermal/samsung/gs101_acpm_tmu.c):
     - Added range validation (`0..125` C; rejects out-of-range readings and transient `-EBUSY`/`-ETIME` IPC errors with `-EAGAIN`).
     - Added per-sensor rate-of-change / jump filter (`30000` mC/s across `1000..1500` ms clamped window = `30..45` C max single-step jump) with immediate 5–10 ms verification re-read (`usleep_range(5000, 10000)`). Single-sample spikes are rejected and logged via `dev_warn_ratelimited`; sustained jumps require `GS101_TMU_CONFIRM_POLLS` (`2`) consecutive consistent poll cycles before updating state, preserving real critical protection.
     - Initial boot/resume readings `>= 95000` mC also require confirmation (`GS101_TMU_CONFIRM_POLLS`), and resume resets `has_last_temp`/`spike_count`.

2. **DT Cooling Maps, Trip Points, and `power_allocator` Governor**:
   - [`arch/arm64/boot/dts/exynos/google/gs101.dtsi`](../../../arch/arm64/boot/dts/exynos/google/gs101.dtsi):
     - Set `polling-delay-passive = <250>` and `polling-delay = <1000>` on `big-thermal`, `mid-thermal`, `little-thermal` (and `500`/`1000` on `g3d-thermal`, `isp-thermal`, `tpu-thermal`).
     - Added `switch-on` (`65000` mC) + `alert` control (`75000` mC) passive trips, `sustainable-power` (`2500` mW for `big-thermal`, `1500` mW for `mid-thermal`, `1000` mW for `little-thermal`), and cross-cluster `cooling-maps` with `contribution` weights (`cpu0=1024`, `cpu4=512`, `cpu6=256` on `big-thermal` so big cores throttle first while preserving little-core capacity for `openclaw-gateway`).
   - `.config` & [`arch/arm64/configs/defconfig`](../../../arch/arm64/configs/defconfig): Enabled `CONFIG_THERMAL_DEFAULT_GOV_POWER_ALLOCATOR=y` (keeping `CONFIG_THERMAL_GOV_STEP_WISE=y` and `CONFIG_THERMAL_GOV_USER_SPACE=y`).

3. **Persistent 1 Hz Thermal Logger**:
   - [`Documentation/gs101/rootfs/usr/local/bin/gs101-thermal-log.sh`](../rootfs/usr/local/bin/gs101-thermal-log.sh): Samples every 1 s (`uptime`, `loadavg`, all `thermal_zone*` by `type`, all `cooling_device*` `cur_state/max_state`, `cpufreq` `policy*`, and `power_supply` battery temp/capacity/status), writing to `/var/log/gs101-thermal.log` (8 MiB rotation, periodic `sync`, immediate `sync` on `TERM`/`INT`) and `/dev/pmsg0` (`ramoops` pmsg ring buffer).
   - [`Documentation/gs101/rootfs/etc/systemd/system/gs101-thermal-log.service`](../rootfs/etc/systemd/system/gs101-thermal-log.service) & `multi-user.target.wants` symlink (`CPUAffinity=0-3`, `Nice=10`).
   - Integrated into [`Documentation/gs101/tests/repack-endimage-4k.sh`](../tests/repack-endimage-4k.sh) and [`Documentation/gs101/tests/audit-endimage.sh`](../tests/audit-endimage.sh).

---

## 3. Build Inputs & Verified Offline Artifacts (`cand32-thermal`)

- **Build command**: `make -j$(nproc) ARCH=arm64 LLVM=1 LOCALVERSION="" Image.lz4 dtbs modules`
- **`UTS_RELEASE`**: `7.3.0-rc6-gs101` (`vermagic`: `7.3.0-rc6-gs101 SMP preempt mod_unload aarch64`)
- **Rescue baseline preserved**: `cand30-debug-shell` (`flash-cand30-all.sh --check` exited `0`) and `cand31-final` remain untouched.

| Artifact | Path | SHA-256 |
| --- | --- | --- |
| `Image.lz4` | `arch/arm64/boot/Image.lz4` | `31c8cc0c7510735e910a2df4b60283b24e8434c382a33e48ac86e43186c45bc0` |
| `gs101-raven.dtb` | `arch/arm64/boot/dts/exynos/google/gs101-raven.dtb` | `01a8058216e6698abd6dec0b87f03a64838fe5f6ca1aada1bae6d4331febec0e` |
| `boot.img` | `/home/gregor/phone-second-life-data/mb010/cand-images/cand32-thermal/boot.img` | `e9a7e9c25c2e34d423353c0b0482cd5a3218a2f15eaa8ba818ec5d14e3b199ad` |
| `vendor_boot.img` | `/home/gregor/phone-second-life-data/mb010/cand-images/cand32-thermal/vendor_boot.img` | `0333176aa7b154be5dc50518e861562f0306b73ed7f25bb768ae571c9a1d5a78` |
| `endimage-cand32-thermal-4k.img` | `/home/gregor/phone-second-life-data/mb010/image-snapshots/endimage-cand32-thermal-4k.img` | `7f2da354e0ccd4d0e052cef78d4b9ced1879bb6aafe4dcbb6fb2dd2ed5ce650a` |

---

## 4. Offline Verification Gate Outputs

1. **`Documentation/gs101/tests/test-thermal-mitigation.sh`**:
   - `[PASS] Decompiled gs101-raven.dtb thermal-zones, trips, sustainable-power, and cooling-maps verified`
   - `[PASS] gs101-thermal-log.sh verified (log + pmsg0, zone-by-type, cdev cur_state, cpufreq, battery)`
   - `[PASS] gs101_acpm_tmu filter unit test passed (7/7 scenarios)`
2. **`Documentation/gs101/tests/audit-endimage.sh` on `endimage-cand32-thermal-4k.img` + `cand32-thermal/vendor_boot.img`**:
   - `=== Audit Summary: PASS=26 WARN=0 FAIL=0 ===` (`THERMAL_LOG_SVC_OK=true`, `OVERLAY_MISSING=0`, `OVERLAY_DIFF=0`, `E2FSCK_P1=clean`, `E2FSCK_P2=clean`, `SIG4K=True`, `HDR4K_CRC=True`, `PTAB4K_CRC=True`, `BAK4K_HDR=True`, `BAK4K_PTAB=True`).
3. **`Documentation/gs101/tests/flash-cand32-thermal.sh --check`**:
   - Exited `0` (`check_mode=1`, zero device I/O; verified all 3 SHA-256 digests against `cand32-thermal/SHA256SUMS`).

---

## 5. Maintainer Flash & Post-Flash Verification Procedure (Requires Explicit Operator Authorization)

**Preconditions**:
- Verify device is in fastboot with `product=raven`, `current-slot=a`, and expected serial SHA-256 (`8e9a5ee954b6824e99f551ff1d0283c1be7e0974f97ead2a6d21652356695020`).
- Rescue fallback remains intact at `/home/gregor/phone-second-life-data/mb010/cand-images/cand30-debug-shell/` (`Documentation/gs101/tests/flash-cand30-all.sh`) plus `pmos.debug-shell` 60 s auto-continue in `cand32-thermal/vendor_boot.img`.

**Flash command (only after operator authorization)**:
```bash
bash Documentation/gs101/tests/flash-cand32-thermal.sh --watch 120
```
*(Or pass `--no-userdata` if keeping live userdata and installing `gs101-thermal-log.sh`, `gs101-thermal-log.service`, and `cand32-modules` manually over SSH.)*

**Post-flash on-device acceptance checks**:
1. Confirm `power_allocator` policy on `big-thermal`, `mid-thermal`, `little-thermal` and active 1 Hz logging in `/var/log/gs101-thermal.log` and `pmsg-ramoops-0`.
2. Run a 60-minute sustained all-core load test while preserving `openclaw-gateway.service` (`CPUAffinity=0-3`, `CPUQuota=250%`, `Nice=10`), verifying zero `HARDWARE PROTECTION shutdown` / `critical temperature reached`, `cdev` `cur_state > 0` under load, and checking `dmesg` for any `ACPM TMU` jump-rejection warnings.
