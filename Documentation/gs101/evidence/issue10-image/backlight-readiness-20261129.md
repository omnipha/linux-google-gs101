# GS101 Pixel 6 Pro (raven) Backlight & PMIC Regulator Readiness Audit

**Document Date**: 2026-11-29  
**Issue Reference**: [Issue #10 (Usable Phosh Image)](https://github.com/omnipha/linux-google-gs101/issues/10)  
**Author**: Antigravity (Supervised Offline Audit - steer54)  
**Scope**: Static PMIC/Regulator Analysis, Backlight Physical Architecture, 3-State Acceptance Logic, Return-Day Checklist  
**Target Hardware Status**: Offline / Powered Off (`PACKAGE_BLOCKED`, physical operator intervention pending since 2026-11-26 04:04 CET)

---

## 1. Executive Summary

This audit assesses the display backlight and regulator subsystem on the Google Tensor GS101 (Pixel 6 Pro / raven) for Issue #10. 
In previous revisions, the absence of `/sys/class/backlight` entries was handled as an informal skip. This document establishes:
1. **Physical Architecture**: Raven uses a Samsung AMOLED panel (S6E3HC3 DDIC) driven over MIPI DSI. There is **no physical PWM backlight generator** or discrete backlight line on the board. Brightness is modulated digitally via MIPI DCS commands (`0x51`, `MIPI_DCS_SET_DISPLAY_BRIGHTNESS`).
2. **Current Upstream Baseline**: The kernel operates on `simple-framebuffer` mapped to the bootloader's continuous splash memory (`cont_splash_mem`). Because upstream Linux lacks the GS101 Exynos DPU (Display Processing Unit) and DSIM drivers, no DSI bus or panel driver is instantiated, making an empty `/sys/class/backlight` the expected and verified baseline.
3. **PMIC & Regulator State**:
   - `LDO22M` (`vci_disp`, 3.025V): Exists under `s2mpg10`. Tied as `vci-supply` to `framebuffer0`. Held enabled by `simple-framebuffer`. Does not have `regulator-always-on` or `regulator-boot-on`.
   - `BUCKA` (`bucka`, 1.70V–2.10V): Exists under `s2mpg11`. Marked `regulator-always-on`. Supplies IO rails and `vddi-supply` for `framebuffer0`.
4. **Verification Script Hardening**: Both [Documentation/gs101/tests/verify-recovery.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/verify-recovery.sh) and [Documentation/gs101/tests/verify-phosh-usability.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/verify-phosh-usability.sh) have been upgraded to enforce exact 3-state acceptance logic.

---

## 2. Static PMIC & Regulator Analysis

### 2.1 PMIC 1: `s2mpg10` (LDO22M - Display VCI)
- **DTS Definition**: [arch/arm64/boot/dts/exynos/google/gs101-pixel-common.dtsi](file:///home/gregor/github_repos/linux-google-gs101/arch/arm64/boot/dts/exynos/google/gs101-pixel-common.dtsi#L400-L405)
  ```dts
  s2mpg10_ldo22m: ldo22m {
      /* display */
      regulator-name = "vci_disp";
      regulator-min-microvolt = <3025000>;
      regulator-max-microvolt = <3025000>;
  };
  ```
- **Driver Binding**: [drivers/regulator/s2mps11.c](file:///home/gregor/github_repos/linux-google-gs101/drivers/regulator/s2mps11.c#L1008)
  - Registered via `s2mpg10_regulator_desc_ldo(22, "vinl15m", s2mpg10_ldo_vranges21)`
  - Standard regulator operations `s2mpg10_reg_ldo_ops`:
    - `.is_enabled = regulator_is_enabled_regmap`
    - `.enable = regulator_enable_regmap`
    - `.disable = regulator_disable_regmap`
    - `.get_voltage_sel = regulator_get_voltage_sel_regmap`
- **Consumer Association**: Bound to `framebuffer0` in `gs101-pixel-common.dtsi`:
  ```dts
  framebuffer0: framebuffer-0 {
      compatible = "simple-framebuffer";
      memory-region = <&cont_splash_mem>;
      vci-supply = <&s2mpg10_ldo22m>;
      vddi-supply = <&s2mpg11_bucka>;
  };
  ```
- **Lifecycle & Control**:
  - Neither `regulator-always-on` nor `regulator-boot-on` is present on `ldo22m`.
  - When `simple-framebuffer` probes, it parses all `*-supply` DT properties and enables them via `regulator_enable()`. The regulator core prevents disabling `ldo22m` while `framebuffer0` remains bound.
  - Without a dedicated panel or DPU driver, the kernel cannot perform dynamic runtime PM on `ldo22m`. Manually cutting `ldo22m` via sysfs would unpower the DDIC analog rail (3.025V), causing screen collapse rather than a dimming effect.

### 2.2 PMIC 2: `s2mpg11` (BUCKA - Display VDDI / IO)
- **DTS Definition**: [arch/arm64/boot/dts/exynos/google/gs101-pixel-common.dtsi](file:///home/gregor/github_repos/linux-google-gs101/arch/arm64/boot/dts/exynos/google/gs101-pixel-common.dtsi#L550-L557)
  ```dts
  s2mpg11_bucka: bucka {
      /* lots, IO */
      regulator-name = "bucka";
      regulator-min-microvolt = <1700000>;
      regulator-max-microvolt = <2100000>;
      regulator-ramp-delay = <6250>;
      regulator-always-on;
  };
  ```
- **Driver Binding**: [drivers/regulator/s2mps11.c](file:///home/gregor/github_repos/linux-google-gs101/drivers/regulator/s2mps11.c#L1236)
  - Registered via `s2mpg11_regulator_desc_bucka(A, a, DVS_RAMP6, PCTRLSEL4, GENMASK(7, 4))`
- **Consumer Association & Control**:
  - Bound to `vddi-supply` of `framebuffer0`, but also supplies other system IO domains (`vinl12m-supply`, `vinl13m-supply`).
  - Has `regulator-always-on`. The regulator core strictly forbids disabling BUCKA at runtime.

---

## 3. Physical Display & Backlight Architecture

### 3.1 Panel & Interface Characteristics
- **Display Type**: Samsung Super AMOLED (Self-emissive organic light emitting diode).
- **Physical DDIC**: Samsung S6E3HC3 command-mode display driver IC.
- **Physical Interface**: 4-lane MIPI DSI (Display Serial Interface) connected to the Exynos GS101 DPU/DSIM block.
- **Backlight Control Path**:
  - Unlike conventional TFT LCDs with discrete LED backlights, AMOLED displays do **not** have a separate backlight lamp or LED driver circuit.
  - There is **no PWM backlight pin**, no `pwm-backlight` device node, and no GPIO-switched backlight line in the GS101 device tree (`arch/arm64/boot/dts/exynos/google/`).
  - Brightness is controlled by transmitting MIPI DCS (Display Command Set) write commands over DSI:
    - Command `0x51`: `MIPI_DCS_SET_DISPLAY_BRIGHTNESS` (sets 8-bit or 16-bit brightness value).
    - Associated DCS commands configure AOD (Always-On Display) and ELVSS dimming curves.

### 3.2 Impact of `simple-framebuffer` Baseline
- The bootloader initializes the DPU/DSIM hardware, negotiates DSI link training with the S6E3HC3 DDIC, renders the initial splash image into continuous memory (`cont_splash_mem`), and enables the display.
- Linux takes over the pre-initialized scanout buffer via `simple-framebuffer` (and `simpledrm`).
- Because upstream Linux currently lacks the Samsung GS101 DPU / DSIM DRM driver (`exynos_drm` / GS101 DPU port), the kernel has no access to the DSI transmitter.
- Consequence: As documented in [Documentation/gs101/raven-display-console.md](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/raven-display-console.md#L464-L474), `/sys/class/backlight` is completely empty.

---

## 4. 3-State Acceptance Verification Logic

To prevent false failures while maintaining strict audit rigor when a backlight class device does appear, the verification scripts implement the following three states:

```mermaid
flowchart TD
    A["Check /sys/class/backlight"] --> B{"Nodes present in<br>/sys/class/backlight?"}
    B -- "No (Empty / Missing)" --> C["State 1: INFO / SKIP<br>(Expected under simpledrm baseline)"]
    B -- "Yes" --> D{"brightness AND max_brightness<br>readable & non-empty?"}
    D -- "Yes" --> E["State 2: PASS<br>(Full backlight control confirmed)"]
    D -- "No" --> F["State 3: FAIL<br>(Node present but broken attributes)"]
```

### 4.1 Implementation in [verify-recovery.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/verify-recovery.sh)
- **Telemetry Collection**:
  ```bash
  BACKLIGHT_ENTRIES=""
  BACKLIGHT_BRIGHTNESS=""
  BACKLIGHT_MAX=""
  if [ -d /sys/class/backlight ]; then
      BACKLIGHT_ENTRIES=$(ls -A /sys/class/backlight 2>/dev/null || echo "")
      if [ -n "${BACKLIGHT_ENTRIES}" ]; then
          FIRST_BL_NODE=$(echo "${BACKLIGHT_ENTRIES}" | awk '{print $1}')
          [ -r "/sys/class/backlight/${FIRST_BL_NODE}/brightness" ] && BACKLIGHT_BRIGHTNESS=$(cat "/sys/class/backlight/${FIRST_BL_NODE}/brightness" 2>/dev/null || echo "")
          [ -r "/sys/class/backlight/${FIRST_BL_NODE}/max_brightness" ] && BACKLIGHT_MAX=$(cat "/sys/class/backlight/${FIRST_BL_NODE}/max_brightness" 2>/dev/null || echo "")
      fi
  fi
  ```
- **Evaluation**:
  - `not backlight`: `INFO` — `"empty (expected for simpledrm, confirms raven-display-console.md)"`
  - `bl_brightness and bl_max`: `PASS` — `"node(s) '{backlight}' readable: brightness={bl_brightness}/{bl_max}"`
  - Otherwise: `FAIL` — `"node(s) '{backlight}' present but brightness/max_brightness unreadable"`

### 4.2 Implementation in [verify-phosh-usability.sh](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/verify-phosh-usability.sh)
- **Telemetry Collection**: Evaluates `/sys/class/backlight` node names and attribute readability.
- **Evaluation**:
  - `not backlight_nodes`: `SKIP` — `"No /sys/class/backlight device node found (expected under simpledrm baseline without DSI backlight driver; see raven-display-console.md)"`
  - `brightness and max_brightness`: `PASS` — `"Backlight node(s) '{backlight_nodes}' readable: brightness={brightness}/{max_brightness}"`
  - Otherwise: `FAIL` — `"Backlight node(s) '{backlight_nodes}' found but brightness attributes unreadable"`

---

## 5. Return-Day Operator Verification Checklist

When physical device access is restored and the operator powers on raven, execute the following passive read-only checks over SSH to verify regulator and display health:

1. **PMIC Regulator Verification**:
   ```bash
   # Confirm s2mpg10 and s2mpg11 probe status and display rails
   dmesg | grep -iE "(s2mpg10|s2mpg11|vci_disp|bucka)"
   ```
   *Expected Output*: `s2mps11-regulator` instances registered for `vci_disp` (3025 mV) and `bucka` (1700-2100 mV).

2. **Sysfs Regulator State Inspection**:
   ```bash
   for reg in /sys/class/regulator/regulator.*; do
       name=$(cat "$reg/name" 2>/dev/null || echo "unknown")
       if [[ "$name" =~ (vci_disp|bucka) ]]; then
           state=$(cat "$reg/state" 2>/dev/null || echo "unknown")
           uV=$(cat "$reg/microvolts" 2>/dev/null || echo "unknown")
           echo "Regulator $name: state=$state, voltage=${uV}uV"
       fi
   done
   ```
   *Expected Output*: Both rails report `enabled`.

3. **Backlight Node Probe**:
   ```bash
   ls -la /sys/class/backlight/
   ```
   *Expected Output*: Empty under `simpledrm` baseline.

4. **Display Blank / Unblank Query**:
   ```bash
   cat /sys/class/graphics/fb0/blank
   ```
   *Expected Output*: `0` (FB_BLANK_UNBLANK - display unblanked).

5. **Consolidated Acceptance Run**:
   ```bash
   ./Documentation/gs101/tests/verify-recovery.sh
   ./Documentation/gs101/tests/verify-phosh-usability.sh
   ```
   *Expected Output*: 0 failures. Backlight correctly registered as `INFO` / `SKIP`.

---

## 6. Conclusion & Recommendation for Issue #10

1. **Backlight Handling in Issue #10**:
   - Issue #10's goal is a usable Phosh environment with core applications, touch input, and basic shell usability.
   - True display brightness control requires a full upstream GS101 DPU / DSIM DRM driver and S6E3HC3 panel driver, which constitutes a major upstream subsystem project.
   - For Issue #10, the `SKIP` / `INFO` baseline under `simple-framebuffer` is formally valid and accepted. Screen blanking/wake via `/sys/class/graphics/fb0/blank` and the `gpio-keys` power button are operational.
2. **Tooling Readiness**:
   - The test tooling is completely hardened: if a future kernel revision introduces a backlight device node, the test suite will automatically require valid, readable `brightness` and `max_brightness` attributes (`PASS` vs `FAIL`), preventing unreadable sysfs nodes from escaping undetected.
