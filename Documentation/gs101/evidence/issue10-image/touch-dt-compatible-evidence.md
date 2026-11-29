# Raven Touchscreen Device Tree Compatible Alignment (Issue #10)

**Date**: 2026-11-29  
**Status**: Completed & Verified Offline  
**Component**: `arch/arm64/boot/dts/exynos/google/gs101-raven.dts`  
**Target Driver**: `drivers/input/touchscreen/s6sy761_core.c` / `s6sy761_spi.c`

---

## 1. Background & Problem

Previously, the touchscreen SPI node in `arch/arm64/boot/dts/exynos/google/gs101-raven.dts` used the legacy vendor compatible string:
```dts
touchscreen@0 {
    compatible = "sec,sec_ts";
    ...
};
```

This vendor compatible string caused the upstream kernel mainline driver `s6sy761_spi` not to match automatically at boot. To work around this in earlier candidates, a userspace script or `driver_override` (`echo s6sy761_spi > /sys/bus/spi/devices/spi10.0/driver_override`) had to be used, or a custom out-of-tree vendor driver was required.

In kernel 7.3+, the in-tree mainline driver `s6sy761_spi.c` explicitly matches:
```c
static const struct of_device_id s6sy761_of_match[] = {
    { .compatible = "samsung,s6sy761", },
    { .compatible = "samsung,s6sy791", },
    { }
};
MODULE_DEVICE_TABLE(of, s6sy761_of_match);
```

According to Device Tree bindings (`Documentation/devicetree/bindings/input/touchscreen/samsung,s6sy761.yaml`), the raven panel controller (Samsung S6SY792 / S6SY791 family) is supported by `"samsung,s6sy791"`.

Furthermore, the driver calls `touchscreen_parse_properties()` which looks for standard touchscreen properties `touchscreen-size-x` and `touchscreen-size-y`. In their absence, a kernel warning is emitted:
`s6sy761_spi spi10.0: ... the axis have not been set`.

---

## 2. DTS Modifications

In `arch/arm64/boot/dts/exynos/google/gs101-raven.dts`:
1. Updated `compatible` from `"sec,sec_ts"` to `"samsung,s6sy791"`.
2. Added standard properties:
   - `touchscreen-size-x = <1440>;`
   - `touchscreen-size-y = <3120>;`
3. Kept verified supply, interrupt, and reset bindings:
   - `vdd-supply = <&s2mpg10_ldo25m>;`
   - `avdd-supply = <&s2mpg10_ldo26m>;`
   - `reset-gpios = <&gpp26 0 GPIO_ACTIVE_LOW>;`
   - `interrupt-parent = <&gpa9>;`
   - `interrupts = <0 IRQ_TYPE_LEVEL_LOW>;`
4. Preserved vendor reference properties for documentation (`sec,irq_gpio`, `sec,reset_gpio`, `sec,firmware_name`).

Diff in `arch/arm64/boot/dts/exynos/google/gs101-raven.dts`:
```diff
--- a/arch/arm64/boot/dts/exynos/google/gs101-raven.dts
+++ b/arch/arm64/boot/dts/exynos/google/gs101-raven.dts
@@ -121,7 +121,7 @@ &spi_touch {
 	/delete-node/ touchscreen@0;
 
 	touchscreen@0 {
-		compatible = "sec,sec_ts";
+		compatible = "samsung,s6sy791";
 		reg = <0>;
 		spi-max-frequency = <10000000>;
 		spi-cpol;
@@ -133,10 +133,14 @@ touchscreen@0 {
 		interrupt-parent = <&gpa9>;
 		interrupts = <0 IRQ_TYPE_LEVEL_LOW>;
 
-		sec,irq_gpio = <&gpa9 0 GPIO_ACTIVE_LOW>;
-		sec,reset_gpio = <&gpp26 0 GPIO_ACTIVE_LOW>;
 		reset-gpios = <&gpp26 0 GPIO_ACTIVE_LOW>;
 
+		touchscreen-size-x = <1440>;
+		touchscreen-size-y = <3120>;
+
+		/* Legacy vendor properties for out-of-tree reference */
+		sec,irq_gpio = <&gpa9 0 GPIO_ACTIVE_LOW>;
+		sec,reset_gpio = <&gpp26 0 GPIO_ACTIVE_LOW>;
 		sec,firmware_name = "s6sy79x.bin";
 		sec,max_coords = <1440 3120>;
 		sec,mm2px = [14];
```

---

## 3. Verification & Compilation Proof

Ran compilation:
```bash
make ARCH=arm64 LLVM=1 dtbs
```
Result: Exited 0 with no errors.

Decompiled DTB inspection (`dtc -I dtb -O dts arch/arm64/boot/dts/exynos/google/gs101-raven.dtb`):
```dts
touchscreen@0 {
    compatible = "samsung,s6sy791";
    spi-max-frequency = <0x989680>;
    reg = <0x00>;
    pinctrl-names = "default";
    pinctrl-0 = <0x53 0x54 0x55 0x56>;
    vdd-supply = <0x57>;
    avdd-supply = <0x58>;
    spi-cpol;
    spi-cpha;
    interrupt-parent = <0x59>;
    interrupts = <0x00 0x08>;
    reset-gpios = <0x5a 0x00 0x01>;
    touchscreen-size-x = <0x5a0>;
    touchscreen-size-y = <0xc30>;
    sec,irq_gpio = <0x59 0x00 0x01>;
    sec,reset_gpio = <0x5a 0x00 0x01>;
    sec,firmware_name = "s6sy79x.bin";
    sec,max_coords = <0x5a0 0xc30>;
    sec,mm2px = [14];
    sec,mis_cal_check = <0x01>;
    phandle = <0x120>;
};
```

Hex verification:
- `0x5a0` = 1440
- `0xc30` = 3120
- Compatible string matches `s6sy761_spi` module alias `of:N*T*Csamsung,s6sy791`.

This eliminates any manual binding or driver override requirement for touch functionality in Issue #10.
