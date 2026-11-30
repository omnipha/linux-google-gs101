# GS101 Linux Reboot Hang Root Cause & Analysis

**Date**: 2026-11-30  
**Target**: Google Pixel 6 Pro (`raven`, Tensor GS101 SoC)  
**Kernel**: Linux `7.3.0-rc6-gs101 #17` (cand23 DTB / cand22 Kernel)  
**Status**: Root Cause Identified & Mitigations Defined

---

## 1. Problem Statement

When executing `sync; reboot` (or `systemctl reboot`) from userspace on the live device:
1. Filesystems flush and system services terminate cleanly.
2. The USB NCM interface unregisters (`cdc_ncm ... unregister 'cdc_ncm'`).
3. Host kernel detects transmit queue timeout and enters error state: `usb 1-1: can't set config #1, error -110`.
4. The device does not complete hardware reboot, does not enter the bootloader or fastboot, and remains completely uncommunicative over USB until a physical button hard reset (Power + Volume Down) is performed by the operator.

---

## 2. Technical Root Cause Analysis

### 2.1 The Restart Handler Race & Misconfiguration in `syscon-reboot.c`

In Linux, when `machine_restart()` is invoked:
- It calls the registered restart handlers in priority order (`restart_handler_list`).
- The standard ARM64 PSCI restart handler is registered at **priority 129** ([`drivers/firmware/psci/psci.c:329`](file:///home/gregor/github_repos/linux-google-gs101/drivers/firmware/psci/psci.c#L329)).
- On GS101, the `syscon-reboot` driver ([`drivers/power/reset/syscon-reboot.c`](file:///home/gregor/github_repos/linux-google-gs101/drivers/power/reset/syscon-reboot.c#L85-L122)) registers a restart handler at **priority 192**.
- Because `192 > 129`, **`syscon-reboot` runs first and intercepts every reboot call before PSCI can execute.**

### 2.2 `REBOOT_COLD` Fallback to Poweroff Register in `gs101_reboot_data`

Examining [`drivers/power/reset/syscon-reboot.c`](file:///home/gregor/github_repos/linux-google-gs101/drivers/power/reset/syscon-reboot.c#L125-L145):
```c
static const struct reboot_data gs101_reboot_data = {
	.mode_bits = {
		[REBOOT_WARM] = {
			.offset = 0x3a00, /* SYSTEM_CONFIGURATION */
			.mask = 0x00000002, /* SWRESET_SYSTEM */
			.value = 0x00000002,
			.valid = true,
		},
		[REBOOT_SOFT] = {
			.offset = 0x3a00, /* SYSTEM_CONFIGURATION */
			.mask = 0x00000002, /* SWRESET_SYSTEM */
			.value = 0x00000002,
			.valid = true,
		},
	},
	.catchall = {
		.offset = 0x3e9c, /* PAD_CTRL_PWR_HOLD */
		.mask = 0x00000100,
		.value = 0x00000000,
	},
};
```

1. **Reboot Mode Default**: In the Linux kernel, default system reboot without specific mode flags runs with `reboot_mode = REBOOT_COLD` (`0`).
2. **Missing `REBOOT_COLD` Entry**: In `gs101_reboot_data.mode_bits`, only `[REBOOT_WARM]` and `[REBOOT_SOFT]` are marked `.valid = true`. `mode_bits[REBOOT_COLD].valid` evaluates to `false`.
3. **Fallthrough to Catchall**: When `mode_bits[mode].valid` is false, `syscon_restart_handle()` falls through to `mode_bits = &ctx->rd->catchall`.
4. **Power Hold Drop Instead of Reset**:
   - `catchall` specifies offset `0x3e9c` (`PAD_CTRL_PWR_HOLD`), mask `0x00000100`, value `0x00000000`.
   - This register write clears the PMIC **Power Hold** line.
   - Dropping Power Hold is the exact sequence used by `syscon-poweroff` ([`arch/arm64/boot/dts/exynos/google/gs101.dtsi:1860`](file:///home/gregor/github_repos/linux-google-gs101/arch/arm64/boot/dts/exynos/google/gs101.dtsi#L1860)) to cut power and shut down the device.
5. **The Hung State**:
   - Because the phone is connected via USB cable (VBUS active), the PMIC cuts primary core rails but VBUS keeps auxiliary charging/alive rails powered.
   - The Exynos PMU and cores freeze halfway between power-down and restart.
   - The Synopsys DWC3 USB controller hardware drops link but cannot re-enumerate or handle control transfers (`usb 1-1: can't set config #1, error -110`).
   - `syscon_restart_handle()` enters `mdelay(1000)` and returns `NOTIFY_DONE`, leaving the SoC permanently wedged without reaching PSCI `SYSTEM_RESET`.

---

## 3. Safe Next Live Proposals & Mitigations

### 3.1 Kernel In-Tree Fix for `syscon-reboot.c`
Populate `[REBOOT_COLD]` and replace the `.catchall` with `SWRESET_SYSTEM`:
```c
static const struct reboot_data gs101_reboot_data = {
	.mode_bits = {
		[REBOOT_COLD] = {
			.offset = 0x3a00, /* SYSTEM_CONFIGURATION */
			.mask = 0x00000002, /* SWRESET_SYSTEM */
			.value = 0x00000002,
			.valid = true,
		},
		[REBOOT_WARM] = {
			.offset = 0x3a00, /* SYSTEM_CONFIGURATION */
			.mask = 0x00000002, /* SWRESET_SYSTEM */
			.value = 0x00000002,
			.valid = true,
		},
		[REBOOT_SOFT] = {
			.offset = 0x3a00, /* SYSTEM_CONFIGURATION */
			.mask = 0x00000002, /* SWRESET_SYSTEM */
			.value = 0x00000002,
			.valid = true,
		},
	},
	.catchall = {
		.offset = 0x3a00, /* SYSTEM_CONFIGURATION */
		.mask = 0x00000002, /* SWRESET_SYSTEM */
		.value = 0x00000002,
	},
};
```
This guarantees that regardless of reboot mode argument, `syscon-reboot` triggers an immediate hardware `SWRESET_SYSTEM`.

### 3.2 Live Commandline / Userspace Workaround (Zero-Flash)
Until a recompiled kernel is flashed:
1. **Force Warm Reboot in Userspace**:
   Call `reboot -f warm` or `systemctl reboot --arg=warm` or run:
   ```bash
   python3 -c "import ctypes, os; ctypes.CDLL(None).reboot(0x1234567, 0x28121969, 0xa1b2c3d4, b'warm')"
   ```
2. **Kernel Parameter**:
   Add `reboot=w` (warm reset) to the kernel cmdline or set via sysctl if writable: `sysctl -w kernel.reboot_mode=warm`.
3. **Graceful Subsystem Teardown**:
   Prior to rebooting, unbind the USB NCM gadget and shut down wireless interfaces cleanly:
   ```bash
   systemctl stop wlan0-up.service
   systemctl stop bluetooth.service
   modprobe -r bcmdhd
   modprobe -r hci_uart
   ```
   This prevents any remaining in-flight DMA or IRQ loops from stalling the CPU during shutdown notifier execution.
