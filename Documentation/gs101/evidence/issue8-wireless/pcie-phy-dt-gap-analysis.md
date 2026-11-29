# GS101 PCIe PHY Architecture & Probe-Deferral Gap Analysis (Issue #8)

**Date**: 2026-11-29  
**Issue Reference**: [Issue #8 (WLAN / Bluetooth Bring-up)](https://github.com/omnipha/linux-google-gs101/issues/8)  
**Author**: Antigravity (Supervised Offline Audit - steer55)  
**Scope**: Root-cause analysis of PCIe probe deferral on GS101 (`14520000.pcie`), comparison of DT provider vs driver optional-get, implementation of driver fix.  
**Commit Target**: `drivers/pci/controller/dwc/pci-exynos.c`  

---

## 1. Problem Statement & Live Findings

During supervisor live verification of flash candidates cand22+cand23 (commit `81aafb6c0`, 2026-11-29 09:39 CET), the kernel booted cleanly into Phosh with Mali GPU and touchscreen operational, but wireless failed with:
```
/sys/kernel/debug/devices_deferred: 14520000.pcie
bcmdhd: No Broadcom PCI device enumerated
wlan0: device missing
```

### Root Cause
In [drivers/pci/controller/dwc/pci-exynos.c](file:///home/gregor/github_repos/linux-google-gs101/drivers/pci/controller/dwc/pci-exynos.c#L298):
```c
ep->phy = devm_of_phy_get(dev, np, NULL);
if (IS_ERR(ep->phy))
    return PTR_ERR(ep->phy);
```
`devm_of_phy_get()` unconditionally queries the devicetree for a `phys` property.
In [arch/arm64/boot/dts/exynos/google/gs101.dtsi](file:///home/gregor/github_repos/linux-google-gs101/arch/arm64/boot/dts/exynos/google/gs101.dtsi#L1757-L1799), `pcie@14520000` defines no `phys` phandle because the GS101 PCIe controller manages its own PHY register bank directly.
Because `phys` is absent, `_of_phy_get()` returns `-ENODEV`. The driver treated `-ENODEV` as a fatal probe error, aborting host controller registration and leaving `pci-exynos` in a permanent defer/failed state.

---

## 2. Hardware Architecture & Vendor Devicetree Comparison

### 2.1 Vendor Devicetree Layout (`raven-region.dtb`)
Analysis of the stock Pixel 6 Pro decompiled device tree (`/tmp/opencode/gs101/cand23/raven-region.dtb` -> `/soc@0/pcie@14520000`) reveals:
```dts
pcie@14520000 {
    compatible = "google,gs101-pcie", "samsung,exynos-pcie-rc", "samsung,exynos5433-pcie", "snps,dw-pcie";
    reg = <0x14520000 0x2000 0x14550000 0x2000 0x14420000 0x2000 0x14800000 0x301000 0x14540000 0x1000 0x60ffe000 0x2000 0x14500000 0x1000>;
    reg-names = "elbi", "phy", "sysreg", "dbi", "pcs", "config", "ia";
    samsung,sysreg = <&sysreg_hsi2>;
    samsung,pmu-syscon = <&pmu_system_controller>;
    pmu-offset = <0x3ec4>;
    ...
};
```
- **Key Observation 1**: There is **no separate generic PHY device node** (`pcie-phy@...`) in the vendor tree.
- **Key Observation 2**: The controller node directly includes the `"phy"` MMIO register aperture `<0x14550000 0x2000>`.
- **Key Observation 3**: No `phys = <&...>` property is present in the vendor controller node.

### 2.2 In-Tree Samsung PCIe PHY Driver (`phy-exynos-pcie.c`)
The only in-tree Samsung PCIe PHY driver is [drivers/phy/samsung/phy-exynos-pcie.c](file:///home/gregor/github_repos/linux-google-gs101/drivers/phy/samsung/phy-exynos-pcie.c):
- Compatible table only matches: `"samsung,exynos5433-pcie-phy"`.
- In `exynos5433_pcie_phy_init()`:
  - Writes to PMU syscon at offset `0x730` (`EXYNOS5433_PMU_PCIE_PHY_OFFSET`).
  - Writes to FSYS sysreg at offsets `0x0208`, `0x1010`, `0x1020`, `0x1040`.
  - Writes hardcoded magic register tuning bytes for the Exynos5433 (28nm/14nm Gen2) PHY directly into `ep->base`.

---

## 3. Engineering Variant Evaluation

| Dimension | Variant 1: Devicetree PHY Provider Node (V1) | Variant 2: Driver Optional-PHY (V2 - CHOSEN) |
| :--- | :--- | :--- |
| **Approach** | Instantiate faux `pcie_phy: pcie-phy@14550000` with compatible `"samsung,exynos5433-pcie-phy"` in `gs101.dtsi` | Change `devm_of_phy_get()` to `devm_of_phy_optional_get()` in `drivers/pci/controller/dwc/pci-exynos.c` |
| **Hardware Fidelity** | **FALSE**: GS101 is a 5nm SoC with an Exynos Gen3/Gen4 PHY, not Exynos5433 Gen2 | **TRUE**: Conforms to vendor DTB where PHY registers are owned by the controller |
| **PMU Register Impact** | Writes to offset `0x730` in `pmu_system_controller`. On GS101, PCIe PMU offset is `0x3ec4`! Risk of corrupting unrelated PMU domain | **SAFE**: Zero unmapped/wrong PMU register accesses |
| **Sysreg Impact** | Writes Exynos5433 reset bits to `sysreg_hsi2` (`0x0208`, `0x1010`, etc.) which do not match GS101 HSI2 register map | **SAFE**: Sysreg not touched with foreign register offsets |
| **PHY MMIO Tuning** | Blasts 20+ Exynos5433 calibration writes into `0x14550000` | **SAFE**: Controller handles link training via standard DWC LTSSM enable (`exynos_pcie_start_link`) |
| **Boot-Hang Risk** | **HIGH**: Can trigger bus fault, SError, or SoC freeze during `phy_init()` | **ZERO**: No hardware misconfiguration; `CONFIG_PCI_EXYNOS=m` isolates link timeouts |
| **Mainline Pattern** | Anti-pattern (binding incompatible hardware to legacy driver) | Standard upstream pattern (`devm_of_phy_optional_get`) widely used across DWC drivers |

### Decision
**Variant 2 is selected**. Variant 1 is technically unsound and introduces severe hardware instability by applying foreign Exynos5433 PHY tuning to GS101 5nm silicon. Variant 2 uses the sanctioned Linux PHY API to allow controllers with integrated/direct PHY management to proceed normally when `phys` is omitted.

---

## 4. Source Implementation (Driver Fix)

In [drivers/pci/controller/dwc/pci-exynos.c](file:///home/gregor/github_repos/linux-google-gs101/drivers/pci/controller/dwc/pci-exynos.c#L298):
```diff
--- a/drivers/pci/controller/dwc/pci-exynos.c
+++ b/drivers/pci/controller/dwc/pci-exynos.c
@@ -295,7 +295,7 @@ static int exynos_pcie_probe(struct platform_device *pdev)
 	ep->pci.dev = dev;
 	ep->pci.ops = &dw_pcie_ops;
 
-	ep->phy = devm_of_phy_get(dev, np, NULL);
+	ep->phy = devm_of_phy_optional_get(dev, np, NULL);
 	if (IS_ERR(ep->phy))
 		return PTR_ERR(ep->phy);
```

### Safety & Invariants
1. `devm_of_phy_optional_get()` returns `NULL` when `-ENODEV` (no `phys` property).
2. All generic PHY functions called in `pci-exynos.c`:
   - `phy_init(ep->phy)` -> returns `0` when `phy == NULL`.
   - `phy_power_on(ep->phy)` -> returns `0` when `phy == NULL`.
   - `phy_power_off(ep->phy)` -> returns `0` when `phy == NULL`.
   - `phy_exit(ep->phy)` -> returns `0` when `phy == NULL`.
3. If an actual PHY provider is specified in DT but not yet probed, `devm_of_phy_optional_get()` still returns `-EPROBE_DEFER`, preserving correct probe sequencing for legacy boards.
4. `CONFIG_PCI_EXYNOS=m`: The driver remains modular (cand13/cand19 invariant), preventing any hang from impacting base kernel boot.

---

## 5. Verification & Next Steps

1. **Host-Side Verification**:
   - `git diff` confirmed strictly 1 line change in `drivers/pci/controller/dwc/pci-exynos.c`.
   - No build executed on host (adhering to supervisor constraint: supervisor builds cand24).
2. **Post-Flash Verification Plan for cand24**:
   - Load module: `modprobe pci-exynos`.
   - Verify `/sys/kernel/debug/devices_deferred` is empty.
   - Verify dmesg: `exynos-pcie 14520000.pcie: host bridge /soc@0/pcie@14520000 ranges: ...` and link up.
   - Verify BCM4389 PCI enumeration: `lspci -nn` reports `14e4:4389`.
   - Load `bcmdhd` and verify `wlan0` interface appears in `ip link`.
