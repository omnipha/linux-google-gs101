# Issue #14: Bluetooth `hci0` DOWN at Boot — Root Cause Analysis, Fix, and Verification

**Date**: 2026-12-02  
**Target**: Google Pixel 6 Pro (`raven`, Tensor GS101 SoC, hostname `mb010`)  
**Running Kernel**: `7.3.0-rc6-gs101 #17 SMP PREEMPT Sat Nov 28 06:45:21 CET 2026 aarch64` (`cand26` normal boot pair, untouched — zero flash)  
**Status**: RESOLVED & VERIFIED ACROSS UNATTENDED POST-REBOOT BRING-UP

---

## 1. Root Cause Analysis (Regression vs. Issue #8)

### 1.1 Git Diff Check (`374176780..fb772fa5b`)

Comparing the verified Issue #8 Bluetooth bring-up commit (`374176780`) against `HEAD` (`fb772fa5b`) showed **zero changes** in:
- `drivers/bluetooth/` (`hci_bcm.c`, `hci_serdev.c`, `btbcm.c`)
- `arch/arm64/boot/dts/exynos/` (`gs101*.dts*`)
- `drivers/clk/samsung/clk-gs101.c`
- `drivers/tty/serial/` and `drivers/regulator/`

Only three non-documentation source files changed after `374176780`: `README.md`, `drivers/input/touchscreen/s6sy761_core.c`, and `drivers/power/reset/syscon-reboot.c`.

### 1.2 Live Device & Initramfs Forensics

Inspecting the running kernel's loaded module `srcversion` values against on-disk rootfs modules and the `cand26-vendor_boot.img` LZ4 initramfs ramdisk pinpointed the exact cause:

| Module | Loaded at Boot (`/sys/module/*/srcversion`) | Inside `cand26-vendor_boot.img` Initramfs | Patched Rootfs `/lib/modules/7.3.0-rc6-gs101/extra/` |
| :--- | :--- | :--- | :--- |
| `hci_uart` | `C55C12CE4270B1760C51541` (unpatched) | `C55C12CE4270B1760C51541` (`hci_uart.ko.zst`) | `0A7A137871D151204D9ACAF` (`hci_uart.ko`, `374176780`) |
| `btbcm` | `9E18E1C9330754575A977EB` (unpatched) | `9E18E1C9330754575A977EB` (`btbcm.ko.zst`) | `6BF58F86DEFE3C03A706A07` (`btbcm.ko`, `374176780`) |
| `bluetooth` | `560081F5B23EBE409876657` | `560081F5B23EBE409876657` (`bluetooth.ko.zst`) | `560081F5B23EBE409876657` (`bluetooth.ko`) |

### 1.3 Causal Mechanism

1. **Early initramfs probe before `switch_root`**: In `cand26-vendor_boot.img` (`1d3f3a7e...`, identical ramdisk to `cand18`/`cand23`), `init` invokes `setup_mdev` (`mdev -d`) before mounting `EXT4-fs (loop0p2)` and before `Switching root`.
2. **DT modalias triggers unpatched initramfs modules**: The DT serdev node `/soc@0/usi@175b00c0/serial@175b0000/bluetooth` carries `compatible = "brcm,bcm4349-bt"` and `max-speed = <3000000>`. `mdev` matches `of:NbluetoothT(null)Cbrcm,bcm4349-bt` and loads the **unpatched** `hci_uart.ko.zst` (`C55C12CE4270B1760C51541`) and `btbcm.ko.zst` (`9E18E1C9330754575A977EB`) from the initramfs.
3. **16× UART clock mismatch + early `0xfc18` baud update timeout**:
   - Kernel `#17` (built Nov 28, prior to `374176780`'s `clk-gs101.c` mux fix) reports `gout_apm_apm_usi1_uart_ipclk` (`175b0000.serial clk_uart_baud0`) as `12,288,000 Hz` in `/sys/kernel/debug/clk/clk_summary`, whereas hardware runs at `196,608,000 Hz` (16×).
   - The unpatched initramfs `hci_uart.ko.zst` maps `brcm,bcm4349-bt` to `bcm43438_device_data` (`no_early_set_baudrate = false`, no `max_speed = 115200` cap, no `gs101_scale_baud(speed / 16)`), so it attempts `HCI_OP_BCM_SET_BAUDRATE` (`0xfc18`) at 16× wrong wire speed and times out:
     ```
     Bluetooth: hci0: command 0xfc18 tx timeout
     Bluetooth: hci0: BCM: failed to write update baudrate (-110)
     Bluetooth: hci0: Failed to set baudrate
     Bluetooth: hci0: command 0xfc18 tx timeout
     Bluetooth: hci0: BCM: Reset failed (-110)
     ```
   - Additionally, unpatched `btbcm.ko.zst` lacks BCM4389 Fast Download patchram streaming (`__hci_cmd_send` with pacing before `0xfc4e`).
   - Note: Dummy `vbat`/`vddio` regulator messages are expected on GS101 (present in both failing and working Issue #8 boots) and are **not** the cause.
4. **Rootfs module load becomes a no-op**: After `switch_root`, `systemd-modules-load` sees `hci_uart` already present in the kernel and skips `/lib/modules/7.3.0-rc6-gs101/extra/hci_uart.ko` and `/lib/modules/7.3.0-rc6-gs101/extra/btbcm.ko`.
5. **Why Issue #8 Boot `-16` (Nov 30 07:26) passed**: `journalctl -b -16` confirms that the exact same initramfs `0xfc18` timeout happened at `07:26:31`, and Bluetooth only came up after a manual `rmmod hci_uart; rmmod btbcm; modprobe btbcm; modprobe hci_uart` at `07:29:44`. No persistent reload unit existed across subsequent reboots.

---

## 2. Implemented Fix (Zero-Flash, Rootfs-Persistent)

Added an idempotent systemd oneshot service mirroring the `touch-bind.service` pattern used on `cand26`:

- **Script**: [`Documentation/gs101/rootfs/usr/local/bin/gs101-bt-init.sh`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/rootfs/usr/local/bin/gs101-bt-init.sh) -> deployed to `/usr/local/bin/gs101-bt-init.sh` (`0755 root:root`)
  - Compares `/sys/module/{hci_uart,btbcm}/srcversion` against `modinfo -F srcversion {hci_uart,btbcm}`.
  - If loaded and on-disk `srcversion` match (e.g., on future initramfs images shipping patched modules, or when re-invoked manually), exits `0` immediately (idempotent no-op).
  - If mismatched or unloaded, cleanly unloads stale initramfs `hci_uart` and `btbcm` (with bounded retry loop) and runs `modprobe btbcm && modprobe hci_uart` to load the patched modules from `/lib/modules/7.3.0-rc6-gs101/extra/`.
- **Systemd Unit**: [`Documentation/gs101/rootfs/etc/systemd/system/gs101-bt-init.service`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/rootfs/etc/systemd/system/gs101-bt-init.service) -> deployed to `/etc/systemd/system/gs101-bt-init.service` (`0644 root:root`)
  - Ordered `After=local-fs.target systemd-modules-load.service` and `Before=bluetooth.service`.
  - Enabled in both `multi-user.target.wants` and `bluetooth.target.wants`.
  - Validated with `systemd-analyze verify` (0 warnings/errors).

---

## 3. Artifact & Module Hashes (Verified on Live Device)

| Path | Size / Role | SHA256 |
| :--- | :--- | :--- |
| `/lib/modules/7.3.0-rc6-gs101/extra/hci_uart.ko` | Patched BT UART serdev (`srcversion=0A7A137871D151204D9ACAF`) | `4ce8175bc883a8f3f8e447947b9cceaf88cdae06b9385340b540ad964e442da4` |
| `/lib/modules/7.3.0-rc6-gs101/extra/btbcm.ko` | Patched BCM4389 Fast Download (`srcversion=6BF58F86DEFE3C03A706A07`) | `7eb5979a7d9c26318a020cd1e5bcc6b80fa0fc42ee36b17f85386ccac4c23274` |
| `/lib/modules/7.3.0-rc6-gs101/extra/bluetooth.ko` | Bluetooth core (`srcversion=560081F5B23EBE409876657`) | `321ec87a16000414b389bdf0534b9e50e2445e529b2d9ab183e82d37a420e923` |
| `/lib/modules/7.3.0-rc6-gs101/extra/btqca.ko` | QCA helper dependency | `130dd738c7c6d5496fb3dec7a1e4993f0247eb9cc0c18eeadc29001a04e7fb66` |
| `/lib/firmware/brcm/BCM.hcd` | BCM4389C1 patchram (474,858 B) | `33124cc86e78563c3c730c76f1630ec2790be63cadc441bcda352c44b07c223c` |
| `/usr/local/bin/gs101-bt-init.sh` | Persistent BT reload helper (matches repo) | `96113d4b8b312ff6f88b39acca5db435d1035b14de453e7a3d837c7e838904ff` |
| `/etc/systemd/system/gs101-bt-init.service` | Persistent systemd unit (matches repo) | `bddfbee5adf83500620ba016cf51e3961b2c2bbcedf4c9e7b83f46d3d47b1905` |

---

## 4. Pre-Reboot Safety & Recovery Documentation

Prior to the single verification reboot (owner Linux-test authorization confirmed, zero partition flashing):

1. **cand26 recovery script check**: `bash Documentation/gs101/tests/flash-cand26.sh --check` exited `rc=0`, verifying:
   - `cand26/boot.img`: `4c172f54ef5280c3bd63337613fd909f6695ab1d2c777f9913e658f05ca3fcf9`
   - `cand26/vendor_boot.img`: `1d3f3a7e2fa2759d656651673b2ea0c84d0f92c53ff9d3a2e4766d19f0424c9d`
   - `cand14-boot-rollback.img`: `84323d06a8df3b2cdcc9e05ccba802951e123d4cf2bc28ba781358f69020de36`
   - `cand18-vendor_boot-rollback.img`: `8a6840fbbc2035862a46123f5b25539d1085903a16d38a8904bb2966142ac818`
2. **Live rootfs backup snapshot**: `/home/gregor/phone-second-life-data/mb010/image-snapshots/rootfs-live-20261201.tar.gz` (726,492,569 B / ~693 MiB), verified SHA256:
   - `f3826af1e7f439256c15991ae1b1ad5bef4f1910a380b9b40309937f93c3cc13`
3. **Warm reboot execution**: `/sys/kernel/reboot/mode` was set to `warm` (ensuring `SWRESET_SYSTEM` on kernel `#17` instead of `PAD_CTRL_PWR_HOLD` drop) followed by `sync && systemctl reboot`. Bootloader entered fastboot (`product: raven`, `current-slot: a`); `fastboot reboot` (zero flash / zero partition writes) booted Linux cleanly into `boot_id=001019f8-772f-4c28-b768-2f179035e1b4`.

---

## 5. Verification Results (Unattended Post-Reboot)

Full verbatim sanitized log: [`post-reboot-verification-20261202.log`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue14-bluetooth/post-reboot-verification-20261202.log).

| Check | Target | Measured Result (`boot_id=001019f8-772f-4c28-b768-2f179035e1b4`) | Status |
| :--- | :--- | :--- | :--- |
| **`gs101-bt-init.service`** | Auto-run at boot | `active (exited)`, `status=0/SUCCESS` (`00:25:54–00:25:55`, 94ms CPU); reloaded `hci_uart`/`btbcm` from `extra/` | **PASS** |
| **Loaded `srcversion` match** | `loaded == disk` | `hci_uart=0A7A137871D151204D9ACAF`, `btbcm=6BF58F86DEFE3C03A706A07` | **PASS** |
| **Patchram download** | 3,038 chunks + `0xfc4e` | Completed automatically at `00:26:41` (`BCM4389C1 ES1PX_GG_R4 FW:a13e154d3f CFG:6874aff84e [Baseline: 0395] build 0203`) | **PASS** |
| **`hci0` interface state** | `UP RUNNING` + BD addr | `UP RUNNING PSCAN`, BD `43:89:00:00:76:93`, ACL MTU `1021:12`, SCO MTU `254:1`, HCI/LMP `5.2 (0xb)` rev `0x20cb` subver `0x6209`, 0 RX/TX errors | **PASS** |
| **`bluetoothctl show`** | Powered controller | `Controller 43:89:00:00:76:93 (public)`, `Powered: yes`, `PowerState: on` | **PASS** |
| **Over-the-air scan** | Discover nearby peers | 13 devices discovered (`Withings Aura F2` RSSI `-76 dBm`, `ET-2820 Series`, 11 BLE peers) | **PASS** |
| **Over-the-air radio LMP query** | `hcitool info 00:24:E4:22:AE:F3` | Succeeded: `Withings Aura F2`, LMP 4.0 (`0x6`) subver `0x4103`, full feature pages 0–1 | **PASS** |
| **Pairing & LinkKey persistence** | Intact across reboot | `Paired: yes`, `Bonded: yes`, `Trusted: yes`; `/var/lib/bluetooth/43:89:00:00:76:93/00:24:E4:22:AE:F3/info` preserved untouched (`[LinkKey] Type=4 PINLength=0`) | **PASS** |
| **WLAN coexistence** | `wlan0` link + Internet | `192.168.178.45/24`, `MINDSTORMS` 5620 MHz (`-72 dBm`), `ping -c 5 -I wlan0 1.1.1.1` 5/5 (0% loss, avg `20.608 ms`) | **PASS** |
| **Touchscreen** | `touch-bind.service` + `s6sy761` | `touch-bind.service` active; `spi0.0` bound to `s6sy761` | **PASS** |
| **Phosh / Display** | Compositor + framebuffer | `phoc` + `phosh` active; `/sys/class/graphics/fb0/blank = 0` | **PASS** |
| **USB-SSH** | `usb0` + `sshd` | `172.16.42.1/16`, `sshd.service` active, SSH responsive | **PASS** |

*Operational notes observed during reboot (unrelated to Bluetooth, logged for transparency)*:
- On USB gadget re-enumeration, `nftables` `inet filter input` (`policy drop`) does not include an explicit `udp dport 67` accept rule on `usb0`, so host NetworkManager DHCPv4 timed out; assigning static `172.16.42.2/24` on the host USB interface gave immediate SSH access (`3.85 ms` RTT).
- After boot, `wlan0-up.service` obtained `192.168.178.45` at `00:26:05`, after which `NetworkManager` transiently competed on `wlan0` (`no-secrets`) and flushed the IPv4 address while keeping link association; restarting `wlan0-up.service` restored `192.168.178.45/24` and 5/5 Internet ping with `hci0` unaffected.

---

## 6. Rollback Procedure

The change is strictly confined to two rootfs files and two systemd `.wants` symlinks (zero boot/vendor_boot/kernel partition writes). To roll back cleanly:

```bash
sudo systemctl disable --now gs101-bt-init.service
sudo rm -f /etc/systemd/system/gs101-bt-init.service /usr/local/bin/gs101-bt-init.sh
sudo systemctl daemon-reload
```
