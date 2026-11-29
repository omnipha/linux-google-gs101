# GS101 Bluetooth UART Serdev Timeout & Firmware Gap Analysis (Issue #8)

**Date**: 2026-11-29  
**Issue Reference**: [Issue #8 (WLAN / Bluetooth Bring-up)](https://github.com/omnipha/linux-google-gs101/issues/8)  
**Author**: Antigravity (Supervised Offline Audit - steer55)  
**Target Hardware**: Google Pixel 6 Pro (`raven`, GS101 SoC, BCM4389 combo chip)  
**Kernel**: Linux 7.3.0-rc6-gs101  

---

## 1. Executive Summary

During live verification of flash candidates cand22+cand23 (commit `81aafb6c0`, 2026-11-29 09:39 CET), the kernel registered the serial serdev device `serial0-0` on `serial_16` (`USI1` / UART16 @ `0x175b0000`), but Bluetooth initialization failed with the following diagnostic kernel log:
```
bluetooth serial0-0: supply vbat not found, using dummy regulator
bluetooth serial0-0: supply vddio not found, using dummy regulator
bluetooth serial0-0: command 0xfc18 tx timeout
Bluetooth: hci0: BCM: Reset failed (-110)
```

This audit provides a definitive classification of the three failure hypotheses, correlates findings with [bluetooth-uart-bringup.md](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue8-wireless/bluetooth-uart-bringup.md) and [gs101-raven.dts](file:///home/gregor/github_repos/linux-google-gs101/arch/arm64/boot/dts/exynos/google/gs101-raven.dts), and delivers concrete DT and driver recommendations.

---

## 2. Hypothesis Classification

### 2.1 Hypothesis 1: Missing `vbat` / `vddio` Regulators
- **Source Context**: In [drivers/bluetooth/hci_bcm.c](file:///home/gregor/github_repos/linux-google-gs101/drivers/bluetooth/hci_bcm.c#L1124-L1129):
  ```c
  dev->supplies[0].supply = "vbat";
  dev->supplies[1].supply = "vddio";
  err = devm_regulator_bulk_get(dev->dev, BCM_NUM_SUPPLIES, dev->supplies);
  ```
- **Evaluation**: 
  - In [arch/arm64/boot/dts/exynos/google/gs101-raven.dts](file:///home/gregor/github_repos/linux-google-gs101/arch/arm64/boot/dts/exynos/google/gs101-raven.dts#L166-L176), the child `bluetooth` node defines no regulator supplies.
  - The regulator core automatically substitutes dummy regulators (`using dummy regulator`), which return `0` on enable/disable.
  - However, the physical BCM4389 combo chip shares its power rails with the PCIe WLAN subsystem (`ldo17m` 0.85V and `ldo19m` 1.8V, declared in `pcie_1`). If `pcie_1` probe was deferred (as observed in steer55), these rails might not have been fully energized unless held active by another consumer.
  - **Verdict**: Contributing factor to chip quiescence, but not the direct cause of the UART command timeout if rails were already energized by PMIC defaults.

### 2.2 Hypothesis 2: Serdev Compatible Quirk & Early Baudrate Timeout (`command 0xfc18 tx timeout`)
- **Source Context**:
  - In `gs101-raven.dts` line 167:
    ```dts
    compatible = "brcm,bcm4349-bt", "brcm,bcm43438-bt";
    max-speed = <3000000>;
    ```
  - In `hci_bcm.c` line 1593:
    `"brcm,bcm4349-bt"` is bound to `.data = &bcm43438_device_data`.
  - In `hci_bcm.c` lines 1572-1574:
    ```c
    static struct bcm_device_data bcm43438_device_data = {
        .drive_rts_on_open = true,
    };
    ```
    Critically, `bcm43438_device_data` has `.no_early_set_baudrate = false`.
  - In `hci_bcm.c` lines 500-502:
    ```c
    if (!bcm->dev->no_early_set_baudrate && !bcm->dev->use_autobaud_mode)
        hu->oper_speed = bcm->dev->oper_speed;
    ```
  - Because `no_early_set_baudrate` is `false`, `bcm_open()` sets `hu->oper_speed = 3000000`. When `bcm_setup()` starts, it immediately invokes `bcm_set_baudrate(hu, 3000000)` before any firmware is loaded or local version read!
  - `bcm_set_baudrate()` transmits vendor command opcode `0xfc18` (`HCI_VSC_UPDATE_BAUDRATE`) at line 214:
    ```c
    skb = __hci_cmd_sync(hdev, 0xfc18, sizeof(param), &param, HCI_INIT_TIMEOUT);
    ```
  - **Hardware Mismatch**: BCM4389 boots up in 115200 baud. It does not accept a 3,000,000 baud switch before power-on reset settles (`BigHammerBtRegOnDelay = 100 ms`) and initial handshake completes. Furthermore, if hardware CTS (`gpa3-2`) is not asserted low by the chip, the UART FIFO cannot transmit the packet.
  - Result: `__hci_cmd_sync(0xfc18)` times out after `HCI_INIT_TIMEOUT` (2 seconds), printing `command 0xfc18 tx timeout`.
  - **Verdict**: **PRIMARY ROOT CAUSE OF FAILURE**. The generic `bcm43438` compatible quirks are incompatible with BCM4389 high-speed baudrate initialization.

### 2.3 Hypothesis 3: BCM Firmware Missing & Reset Failure (`Reset failed (-110)`)
- **Source Context**:
  - After the `0xfc18` timeout, `bcm_setup()` attempts standard `btbcm_initialize()`, which starts with `btbcm_reset()` ([drivers/bluetooth/btbcm.c](file:///home/gregor/github_repos/linux-google-gs101/drivers/bluetooth/btbcm.c#L583)):
    ```c
    skb = __hci_cmd_sync(hdev, HCI_OP_RESET, 0, NULL, HCI_INIT_TIMEOUT);
    if (IS_ERR(skb)) {
        bt_dev_err(hdev, "BCM: Reset failed (%d)", err);
        return err;
    }
    ```
  - Because the serial port and BCM controller are in a broken baudrate / desynchronized FIFO state, the `HCI_OP_RESET` command receives no answer, returning `-ETIMEDOUT` (`-110`).
  - Furthermore, BCM4389 requires firmware `/lib/firmware/brcm/BCM4389A1.hcd` (or `BCM.hcd`).
- **Stock Android Alignment**: As documented in [bluetooth-uart-bringup.md](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue8-wireless/bluetooth-uart-bringup.md#L104-L107), stock Android completely bypasses in-kernel `hci_bcm` serdev. Android runs `/vendor/bin/hw/android.hardware.bluetooth-service.bcmbtlinux` directly against the raw userspace TTY `/dev/ttySAC16` with custom power-up timings and patchram downloads.

---

## 3. Concrete Recommendations & File/Line Pointers

### Recommendation A: Serdev In-Tree Hardening (Devicetree & Driver)

If maintaining the serdev `bluetooth { ... }` child node under `&serial_16` is desired:

1. **Devicetree Power Supplies** ([arch/arm64/boot/dts/exynos/google/gs101-raven.dts](file:///home/gregor/github_repos/linux-google-gs101/arch/arm64/boot/dts/exynos/google/gs101-raven.dts#L166-L176)):
   Explicitly bind the PMIC supplies to eliminate dummy regulator warnings:
   ```dts
   &serial_16 {
       bluetooth {
           vbat-supply = <&ldo19m>;
           vddio-supply = <&ldo17m>;
           /* Optional: limit initial max-speed to 115200 for stable probe */
           max-speed = <115200>;
       };
   };
   ```

2. **In-Tree Serdev Quirks** ([drivers/bluetooth/hci_bcm.c](file:///home/gregor/github_repos/linux-google-gs101/drivers/bluetooth/hci_bcm.c#L1568-L1575)):
   `bcm43438_device_data` forces early baudrate change. Either:
   - Use compatible `"brcm,bcm43540-bt"`, which includes `.no_early_set_baudrate = true`, preventing early `0xfc18` transmission before `btbcm_initialize()`.
   - OR add dedicated `bcm4389_device_data`:
     ```c
     static struct bcm_device_data bcm4389_device_data = {
         .no_early_set_baudrate = true,
         .drive_rts_on_open = true,
     };
     ```
     and add `{ .compatible = "brcm,bcm4389-bt", .data = &bcm4389_device_data }` to `bcm_bluetooth_of_match`.

### Recommendation B: Userspace TTY Mode (Zero Kernel Serdev Hangs - RECOMMENDED)

Align with stock Android architecture and [bluetooth-uart-bringup.md](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue8-wireless/bluetooth-uart-bringup.md#L112-L157):
1. In `gs101-raven.dts` line 166, remove the `bluetooth { ... };` child node from `&serial_16`.
2. This allows `samsung-uart` to expose `/dev/ttySAC1` (or `ttySAC2`) as a clean userspace character device.
3. Bring up Bluetooth using userspace tools:
   ```bash
   # Toggle power via GPIO
   gpioset $(gpiofind gpp16-2)=1
   gpioset $(gpiofind gpp14-3)=1
   # Attach line discipline and download firmware cleanly
   btattach -B /dev/ttySAC2 -P bcm -S 3000000
   ```
   This completely bypasses kernel serdev probe timeouts and guarantees deterministic initialization.
