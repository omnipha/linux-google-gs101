# Supervisor Live Verification: pcie phy V2 fix + regulator supply gap (Issue #8)

**Date**: 2026-11-29 10:16-10:22 CET
**Author**: SprintCX supervisor (tick 10:01), live via SSH user@172.16.42.1
**Context**: Device back online since 09:39 (cand22+cand23 flash, msg 2604). steer55/V2
driver fix `9efd7f184` (`devm_of_phy_optional_get`) built in-tree as module and tested live.

## 1. What was tested

```
make -j8 ARCH=arm64 LLVM=1 LOCALVERSION="" M=drivers/pci/controller/dwc modules
# -> pci-exynos.ko 16112 B, sha256 441d35591231a496c4cd7d7d1abd50fd3a478c8ceca3882c8834a15646923a0d
scp -> /tmp/pci-exynos-new.ko; modprobe -r pci_exynos; insmod -> INSMOD-OK
vermagic: 7.3.0-rc6-gs101 SMP preempt mod_unload aarch64 (matches running kernel #17)
```

## 2. Result: phy gap CLOSED, probe now stops on missing regulators

- `devices_deferred` still lists `14520000.pcie` (same as before), but the phy gate is gone:
  probe now proceeds past `devm_of_phy_optional_get()` (no -ENODEV).
- `waiting_for_supplier` = 0, all devlink suppliers (gs101-cmu clock-controller, sysreg_hsi2
  pinctrl, gpiochips 14/30, pmic-1) show `available` and are bound.
- Driver registered as `/sys/bus/platform/drivers/exynos-pcie`, device modalias
  `google,gs101-pcieCsamsung,exynos-pcie-rcCsamsung,exynos5433-pcieCsnps,dw-pcie` matches
  the of_match (`samsung,exynos5433-pcie`), so matching is not the blocker.

### Next blocker: missing DT regulator supplies

`exynos_pcie_probe()` requests supplies `"vdd18"` and `"vdd10"`
(`drivers/pci/controller/dwc/pci-exynos.c`, `devm_regulator_bulk_get`) and never enables
them without the DT properties. **`arch/arm64/boot/dts/exynos/google/gs101.dtsi` contains
no `vdd18-supply`/`vdd10-supply` anywhere in the `pcie@14520000` node** (grep: 0 hits in the
whole file), while the stock raven DTB has:

```
vdd085-supply = <0x72>;  vdd18-supply = <0x73>;  vdd10-supply = <0x72>;
vreg1-supply  = <0x72>;  vreg2-supply  = <0x73>;
reset-gpios = <0x71 0x00 0x01>;
```

The candidate DT node carries `reset-gpios` and `pcie,wlan-gpio` already. With an OF node
and no `-supply` property, `regulator_bulk_get()` returns `-EPROBE_DEFER`, which matches
the persistent `deferred probe pending: (reason unknown)` line and the
"Resource temporarily unavailable" bind attempt.

Regulator summary confirms rails exist but were never requested:
`vdd18_pcie0`, `vdd18_pcie1`, `vdd085_pcie0`, `vdd085_pcie1` all usecount 0, state `unknown`.

## 3. Fix path (not yet applied)

1. Resolve vendor phandles 0x72/0x73 to gs101.dtsi regulator labels (likely
   `vdd085_pcie*`/`vdd18_pcie*` - must be verified against the vendor DTB labels, not guessed).
2. Add `vdd18-supply` / `vdd10-supply` to `pcie@14520000` in gs101.dtsi.
3. Rebuild DTB + boot image (cand24), flash, then re-check
   `/sys/kernel/debug/devices_deferred` and `bcmdhd` enumeration.

## 4. GPU side-changes made live on device this tick (no flash, rootfs only)

- **panfrost autoload fixed**: `/lib/modules/7.3.0-rc6-gs101/modules.builtin` listed
  `panfrost.ko` + `gpu-sched.ko` as built-in while the running kernel #17 has them as
  modules (`CONFIG_DRM_PANFROST=m`); systemd-modules-load therefore skipped them
  ("Module 'panfrost' is built in") and `/sys/module/panfrost` was absent after reboot.
  Removed both lines (backup `modules.builtin.bak-20261129`), ran `depmod -a`,
  `modprobe panfrost` -> `mali-g78 id 0x9202`, `[drm] Initialized panfrost 1.6.0`,
  `/dev/dri/card1` + `renderD128` present.
- **group membership**: `user` was not in `video`/`render`, so card1 open failed with
  EACCES for Mesa ("failed to open /dev/dri/card1: Permission denied"); added both groups.
- **kmsro**: installed `mesa-dri-simpledrm` (it ships `simpledrm_dri.so` only under
  `/usr/lib/xorg/modules/dri/`); symlinked it into `/usr/lib/dri/` as well.

## 5. Still open (Issue #11 Mesa selection)

Despite panfrost render node being present and openable, `eglinfo` still reports
`llvmpipe` and Wayland/surfaceless paths log `MESA-EGL: failed to create dri2 screen`.
Mesa 26.3.1 dril architecture: all `*_dri.so` are symlinks to `libdril_dri.so` (132 KB)
which dispatches into `libgallium-26.3.1.so` (contains panfrost). GBM backend `drm_gbm.so`
is missing (`GBM_BACKEND=drm` -> ENOENT `/usr/lib/gbm/drm_gbm.so`, only `dri_gbm.so`
shipped by `mesa-26.3.1-r0`). Root cause of the llvmpipe fallback **not yet isolated**;
candidate: kmsro/GBM device selection on simpledrm card0 while the render-only GPU is card1.
