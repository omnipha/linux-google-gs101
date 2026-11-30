# GS101 Cold-Reboot Fix & In-Tree Implementation

**Date**: 2026-11-30  
**Target Platform**: Google Pixel 6 Pro (`raven`, Tensor GS101 SoC)  
**Kernel Tree**: `linux-google-gs101` (Branch `main`)  
**Commit**: `7bb4776fb` (`power: reset: syscon-reboot: fix GS101 cold reboot hang via SWRESET_SYSTEM`)  
**Status**: In-Tree Kernel Fix Implemented & Build Artifacts Generated

---

## 1. Root Cause Recap

1. **Restart Handler Priority Inversion**:
   - `drivers/power/reset/syscon-reboot.c` registers a restart handler at **priority 192**.
   - Standard ARM64 PSCI restart registers at **priority 129** (`drivers/firmware/psci/psci.c`).
   - Because `192 > 129`, `syscon-reboot` executes first and intercepts every system reboot request before PSCI `SYSTEM_RESET` can run.

2. **The Missing `REBOOT_COLD` Entry**:
   - Standard Linux userspace reboot (`reboot`, `systemctl reboot`) defaults to `reboot_mode = REBOOT_COLD` (`0`).
   - In `gs101_reboot_data`, only `[REBOOT_WARM]` and `[REBOOT_SOFT]` were marked `.valid = true`.
   - `mode_bits[REBOOT_COLD].valid` evaluated to `false`, causing `syscon_restart_handle()` to fall through to `.catchall`.

3. **Power-Off Sequence Instead of Hardware Reset**:
   - The unpatched `.catchall` targeted offset `0x3e9c` (`PAD_CTRL_PWR_HOLD`), mask `0x00000100`, value `0x00000000`.
   - Clearing bit 8 of `PAD_CTRL_PWR_HOLD` cuts the PMIC **Power Hold** line—the exact sequence utilized by `syscon-poweroff` to shut down power rails.
   - When USB VBUS is connected, the PMIC drops core digital voltage rails while auxiliary/alive rails remain powered. The Exynos PMU freezes halfway between power-down and reboot, and the DWC3 USB controller stalls into an unresponsive state (`usb 1-1: error -71` / `error -110`).
   - `syscon_restart_handle()` stalled in `mdelay(1000)` and returned `NOTIFY_DONE`, leaving the device permanently hung.

---

## 2. In-Tree Patch Diff

Applied to `drivers/power/reset/syscon-reboot.c` (Commit `7bb4776fb`):

```diff
--- a/drivers/power/reset/syscon-reboot.c
+++ b/drivers/power/reset/syscon-reboot.c
@@ -122,8 +122,26 @@ static int syscon_reboot_probe(struct platform_device *pdev)
 	return err;
 }
 
+/*
+ * Google Tensor GS101 reboot configuration:
+ * Writing SWRESET_SYSTEM (bit 1) to SYSTEM_CONFIGURATION (0x3a00) triggers
+ * a full SoC hardware reset. Default Linux reboot invokes REBOOT_COLD (0).
+ * Previously, missing REBOOT_COLD fell through to a catchall that cleared
+ * PAD_CTRL_PWR_HOLD (0x3e9c), dropping the PMIC power-hold line. While
+ * connected to USB VBUS, dropping power-hold powers down core rails while
+ * keeping auxiliary rails alive, wedging the SoC into an unrecoverable state
+ * instead of restarting. Map REBOOT_COLD, REBOOT_WARM, REBOOT_SOFT, and
+ * any catchall mode to SWRESET_SYSTEM so every reboot path performs a real
+ * hardware reset.
+ */
 static const struct reboot_data gs101_reboot_data = {
 	.mode_bits = {
+		[REBOOT_COLD] = {
+			.offset = 0x3a00, /* SYSTEM_CONFIGURATION */
+			.mask = 0x00000002, /* SWRESET_SYSTEM */
+			.value = 0x00000002,
+			.valid = true,
+		},
 		[REBOOT_WARM] = {
 			.offset = 0x3a00, /* SYSTEM_CONFIGURATION */
 			.mask = 0x00000002, /* SWRESET_SYSTEM */
@@ -138,9 +156,10 @@ static const struct reboot_data gs101_reboot_data = {
 		},
 	},
 	.catchall = {
-		.offset = 0x3e9c, /* PAD_CTRL_PWR_HOLD */
-		.mask = 0x00000100,
-		.value = 0x00000000,
+		.offset = 0x3a00, /* SYSTEM_CONFIGURATION */
+		.mask = 0x00000002, /* SWRESET_SYSTEM */
+		.value = 0x00000002,
+		.valid = true,
 	},
 };
```

---

## 3. Offline Verification Actually Run

1. **Targeted C Compilation**:
   ```bash
   make ARCH=arm64 LLVM=1 -j$(nproc) drivers/power/reset/syscon-reboot.o
   ```
   *Result*: Built cleanly (`CC drivers/power/reset/syscon-reboot.o`) with exit code 0, zero warnings, zero errors.

2. **Full Kernel & DTB Build**:
   ```bash
   make ARCH=arm64 LLVM=1 -j$(nproc) Image.lz4 exynos/google/gs101-raven.dtb > /tmp/opencode/gs101/build-cold-reboot-fix.log 2>&1
   ```
   *Result*: Clean build exit code 0.
   - Built Image: `arch/arm64/boot/Image.lz4` (14,511,658 bytes)
     - SHA256: `f374d5937b665396b5f133a779fb86c4a621e5c9f600a213c920fbcf6f83bcd5`
   - Built DTB: `arch/arm64/boot/dts/exynos/google/gs101-raven.dtb` (96,522 bytes)
     - SHA256: `8238d1ea2b32bd02ee0234d424ebb5ca85893eb4067dc6420bad68c0de6a8789`
   - Log Location: `/tmp/opencode/gs101/build-cold-reboot-fix.log`
   - Artifact reference documented in [`cold-reboot-build-artifacts.md`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue10-image/cold-reboot-build-artifacts.md).

---

## 4. Live Test Requirements (A Build is NOT Proof of Boot)

As established in the agent instructions:
> *"Record reproducible kernel configuration, build inputs, artifact hashes and evidence. A successful compile is not proof of boot, SSH or hardware support."*

### Explicit Live Test Requirement:
1. **Plain `sudo reboot` (Cold Reboot)**:
   - Once operator authorizes and deploys this build to `boot_a`, the first post-flash reboot must be executed with standard userspace cold reboot:
     ```bash
     sudo reboot
     ```
   - **Acceptance Criterion**:
     - The device must cleanly terminate userspace and trigger hardware reset via `SYSTEM_CONFIGURATION` register (`SWRESET_SYSTEM`).
     - USB must disconnect without host controller `error -71` / `error -110`.
     - Device must re-enumerate over USB within 15–25 seconds and return fully reachable over SSH (`172.16.42.1`) without physical button reset.
2. **Fallback**:
   - On the current unfixed booted kernel (`#17`), `sudo reboot -f warm` remains the mandatory operational fallback.
