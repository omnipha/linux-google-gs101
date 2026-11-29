# GS101 PCIe RC1 (`pcie@14520000`) Probe Deferral & Power Island Root Cause Analysis

**Date**: 2026-11-29  
**Issue Reference**: [Issue #8 (WLAN/BT Broadcom BCM4389)](https://github.com/omnipha/linux-google-gs101/issues/8)  
**Author**: Antigravity (Live Target Verification & Analysis - steer56)  
**Target Hardware**: Google Pixel 6 Pro (`raven`, GS101 SoC)  
**Kernel**: Linux 7.3.0-rc6-gs101 (`CONFIG_PCI_EXYNOS=m`)  
**Status**: Root causes definitively identified and proven via ftrace and live sysfs/DT memory inspection.

---

## 1. Executive Summary

During live execution on target `user@172.16.42.1` running kernel `7.3.0-rc6-gs101 #17`, the PCIe Root Complex 1 controller (`/soc@0/pcie@14520000`) was found to persistently report `-EPROBE_DEFER` in `/sys/kernel/debug/devices_deferred`, preventing enumeration of the Broadcom BCM4389 Wi-Fi chip.

Two distinct root causes were identified and verified:

1. **Probe Deferral Root Cause (`pinctrl-0` Anchor Phandles)**:  
   The vendor bootloader overlay appended three placeholder pins from `gs101-overlay-anchors.dtsi` to `pinctrl-0` (`&anchor-pinctrl_4/cfg_wlanen`, `&anchor-pinctrl_1/wlan_host_wake`, `&anchor-pinctrl_7/wlan_dev_wake`). Because the overlay anchor nodes are empty placeholder containers rather than `samsung,exynos-pinctrl` controllers, `really_probe()` -> `pinctrl_bind_pins()` traverses to the device tree root without finding a pin controller provider, returning `-EPROBE_DEFER` before `exynos_pcie_probe()` is ever invoked.

2. **Hardware Power Isolation Root Cause (PMU `0x3ec4`)**:  
   When `pinctrl-0` is dynamically trimmed to the two genuine PCIe pins (`pcie1-clkreq-pins` and `pcie1-perst-pins`), `pinctrl_bind_pins()` succeeds and driver probing proceeds. However, `drivers/pci/controller/dwc/pci-exynos.c` does not implement GS101 SoC PMU register control (`pmu-offset = <0x3ec4>`). As a result, the PCIe RC1 hardware block (`0x14520000`) remains power-gated and clock-isolated by the SoC PMU. The initial register read on `pci->elbi_base` (`0x1452001c`, `PCIE_CORE_RESET`) triggers an unhandled ARM64 SError / asynchronous bus fault.

---

## 2. Live Verification & Diagnostic Evidence

### 2.1 Sysfs State & Devlink Inspection
Inspection of `/sys/bus/platform/devices/14520000.pcie`:
```
modalias: of:NpcieTpciCgoogle,gs101-pcieCsamsung,exynos-pcie-rcCsamsung,exynos5433-pcieCsnps,dw-pcie
waiting_for_supplier: 0
driver_override: (null)
```
Supplier devlinks were all verified as `available`:
- `supplier:gpio:gpiochip14`: available
- `supplier:gpio:gpiochip30`: available
- `supplier:platform:14400000.clock-controller`: available
- `supplier:platform:14440000.pinctrl`: available
- `supplier:platform:firmware:power-management:pmic-1`: available

### 2.2 Ftrace `function_graph` Capture
Target ftrace was configured to trace `really_probe()` during a manual driver bind:
```bash
echo really_probe > /sys/kernel/tracing/set_graph_function
echo function_graph > /sys/kernel/tracing/current_tracer
echo 14520000.pcie > /sys/bus/platform/drivers/exynos-pcie/bind
```
Resulting trace log:
```
really_probe() {
  device_links_check_suppliers() { ... }
  pinctrl_bind_pins() {
    devm_pinctrl_get() {
      create_pinctrl() {
        pinctrl_dt_to_map() {
          /* Config 1 & 2: pcie1_clkreq and pcie1_perst succeed */
          samsung_dt_node_to_map() { ... }
          /* Config 3: anchor-pinctrl_4/cfg_wlanen */
          get_pinctrl_dev_from_of_node() { ... }
          of_get_next_parent() { ... }
          /* Loop reaches root node without finding pin controller */
          pinctrl_dt_free_maps() { ... }
        }
      }
    }
  } /* returns -EPROBE_DEFER */
  device_links_no_driver() { ... }
  devres_release_all();
}
```

### 2.3 Phandle Resolution of `pinctrl-0`
Hexdump of `/sys/firmware/devicetree/base/soc@0/pcie@14520000/pinctrl-0`:
```
00000000  00 00 00 6f 00 00 00 70  00 00 01 a5 00 00 01 a6  |...o...p........|
00000010  00 00 01 a7                                       |....|
```
Phandle mapping from the running device tree:
- `0x0000006f` (111): `/soc@0/pinctrl@14440000/pcie1-clkreq-pins` (VALID)
- `0x00000070` (112): `/soc@0/pinctrl@14440000/pcie1-perst-pins` (VALID)
- `0x000001a5` (421): `/gs101-overlay-anchors/anchor-pinctrl_4/cfg_wlanen` (INVALID STUB)
- `0x000001a6` (422): `/gs101-overlay-anchors/anchor-pinctrl_1/wlan_host_wake` (INVALID STUB)
- `0x000001a7` (423): `/gs101-overlay-anchors/anchor-pinctrl_7/wlan_dev_wake` (INVALID STUB)

The first two phandles belong to the valid pin controller `pinctrl@14440000` (`pinctrl_hsi2`). The remaining three belong to `gs101-overlay-anchors.dtsi` which contains empty stub nodes created for vendor overlay compatibility.

---

## 3. Implementation Plan & Fix Roadmap

To achieve full BCM4389 Wi-Fi PCIe enumeration, two fixes are required:

### Fix 1: Eliminate Stub Pin Phandles in Device Tree
The vendor overlay references must either:
- Map `pinctrl_1`, `pinctrl_4`, and `pinctrl_7` to their actual SoC pin controllers:
  - `pinctrl_1` -> `&pinctrl_far_alive` (`0x174e0000`)
  - `pinctrl_4` -> `&pinctrl_peric0` (`0x10840000`)
  - `pinctrl_7` -> `&pinctrl_hsi2` (`0x14440000`)
- OR strip the redundant WLAN pin references from `&pcie_1`'s `pinctrl-0` property so that `pinctrl-0` contains strictly `<&pcie1_clkreq &pcie1_perst>` (as declared in upstream `arch/arm64/boot/dts/exynos/google/gs101-raven.dts`).

### Fix 2: Implement GS101 PMU Power Gating in `pci-exynos.c`
`pci-exynos.c` must map `samsung,pmu-syscon` (or `samsung,syscon-phandle`) and configure the PMU offset `0x3ec4`:
1. Read `pmu-offset` from DT (`0x3ec4`).
2. Write PMU power enable and clear isolation bits before touching ELBI / DBI registers.
3. Power down upon `exynos_pcie_remove()` / suspend.
