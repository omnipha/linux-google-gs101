# Issue #30: `bcmdhd` PCIe `rmmod` / shutdown SoC panic & reboot stall fix

## Root cause captured on `mb010` (`7.3.0-rc6-gs101 #31`)

Before the fix, reproducing `ip link set wlan0 down && rmmod bcmdhd` over USB SSH (`172.16.42.1`) immediately panicked and rebooted the device in 8 seconds. `/var/lib/systemd/pstore/console-ramoops-0` captured the exact fault:

1. `dhdpcie_bus_release()` (`dhd_pcie.c`) called `dhdpcie_advertise_bus_cleanup()` -> `dhdpcie_fw_trap()` (`send DB7 trap!!!`) + `OSL_DELAY(100 * 1000)` **before** disabling PCIe interrupts or killing the DPC tasklet.
2. ~27 ms later, BCM4389 raised an IRQ (`dhdpcie_bus_isr`), queuing `dhd->tasklet` (`dhd_dpc`).
3. `dhd_dpc()` (`dhd_linux.c`, running in **softirq tasklet context**) saw `dongle_trap_occured == TRUE` / `busstate == DHD_BUS_DOWN` and executed its `else` branch:
   ```text
   tasklet_action_common
   dhd_dpc -> dhd_bus_stop -> dhd_dpc_kill -> tasklet_kill(&dhd->tasklet)
   softirq: Attempt to kill tasklet from interrupt
   BUG: scheduling while atomic: swapper/0/0/0x00000102
   Unable to handle kernel paging request at virtual address 0000000020400015
   Kernel panic - not syncing: Oops: Fatal exception
   Rebooting in 8 seconds..
   ```
4. Additional teardown ordering hazards on reboot / hot `rmmod` (when `wlan0` is `IFF_UP`):
   - `dhd_module_cleanup()` (`dhd_linux.c`) left active netdevs (`wlan0`) UP until `dhd_detach()`, *after* `dhdpcie_advertise_bus_cleanup()` (DB7 FW trap) and `dhdpcie_free_irq()`, forcing `dev_close()` -> `wl down` / disassoc IOCTLs to wait for `IOCTL_RESP_TIMEOUT` against an already-trapped/IRQ-disabled dongle (`~52s` reboot stall / S3C2410 watchdog reset).
   - `dhdpcie_bus_release()` (`dhd_pcie.c`) did not call `dhd_dpc_kill(bus->dhd)` after `dhdpcie_free_irq(bus)` before tearing down locks and freeing `bus->dhd`.
   - `dhdpcie_pci_stop()` (`dhd_pcie_linux.c`) called `pci_save_state(pdev)` *after* `dhdpcie_bus_release()` already disabled `bus->dev`.
   - `dhdpcie_pci_shutdown()` (`dhd_pcie_linux.c`) lacked a NULL guard on `pch`/`bus`/`bus->dhd` and disabled IRQs / killed DPC *before* calling `dhdpcie_busbusy_wait()`.

## Fix implemented (`bcmdhd-next-src`, patch saved in `bcmdhd-teardown-fix.patch`)

- **`dhd_linux.c`**:
  - `dhd_dpc()`: never call `dhd_bus_stop()` -> `dhd_dpc_kill()` from softirq tasklet context; report `dhd_plat_report_bh_sched(..., 0)` and return cleanly.
  - `dhd_module_cleanup()`: bring down any `IFF_UP` `iflist[]` netdevs under `rtnl_lock()` *before* `dhd_bus_unregister()`, while firmware and PCIe IRQs still respond cleanly.
  - `dhd_free()`: clear `g_dhd_pub = NULL` when freeing `g_dhd_pub`.
- **`dhd_pcie.c`**:
  - `dhdpcie_bus_release()`: invoke `dhd_dpc_kill(bus->dhd)` immediately after disabling/freeing IRQs and before deinitializing locks or detaching/freeing `bus->dhd`.
- **`dhd_pcie_linux.c`**:
  - `dhdpcie_pci_stop()`: save PCI config state while `pci_is_enabled(pdev)` is still true, before `dhdpcie_bus_release(bus)`.
  - `dhdpcie_pci_shutdown()`: add `!pch || !pch->bus || !pch->bus->dhd` guard, drain RPM timer / `dhdpcie_busbusy_wait()` if not `DHD_BUS_DOWN` *before* disabling IRQ and killing DPC.

## Build & Artifact Verification

- Built out-of-tree against `linux-google-gs101` (`7.3.0-rc6-gs101`, `ARCH=arm64 LLVM=1`):
  - `vermagic`: `7.3.0-rc6-gs101 SMP preempt mod_unload aarch64`
  - `depends`: `cfg80211,rfkill`
  - `bcmdhd.ko` SHA-256: `99d8eedc4981eb1518cc630c9fe846d48d7588fb3fa40880778afc4e17575c55`
- Staged in `/home/gregor/phone-second-life-data/mb010/cand-images/cand31-modules/extra/bcmdhd.ko`.
- Repacked & audited `endimage-cand31-final-4k.img` (`repack-endimage-4k.sh` + `audit-endimage.sh` -> `PASS=24 WARN=1 FAIL=0`, `flash-cand31-final.sh --check` PASS):
  - `endimage-cand31-final-4k.img` SHA-256: `927b56f41f479fdaa7e3fc5b1f9903792655d07e1240b36adb0e2f54a543b3a6`

## Live `mb010` Verification (over USB SSH `172.16.42.1`)

1. **Cold-booted live system running fixed `bcmdhd.ko` (`99d8eedc...`)**:
   - `wlan0` auto-connected to `MINDSTORMS` after boot.
2. **Cycle 1 (`ip link set wlan0 down && rmmod bcmdhd` + `modprobe bcmdhd`)**:
   - `RMMOD_RC=0`, unloaded in ~0.19 s (`dhdpcie_pci_remove` `96.149s` -> `disable pcie dev` `96.341s`), zero warnings/oops.
   - `modprobe bcmdhd` + NetworkManager reconnected `wlan0:wifi:connected:MINDSTORMS` and BT `hci0` stayed operational.
3. **Cycle 2 (hot `rmmod bcmdhd` with `wlan0` UP & connected + `modprobe bcmdhd`)**:
   - `dhd_module_cleanup: closing wlan0 before unregister` (`113.076s`) -> `dhdpcie_bus_release: disable pcie dev` (`113.586s`, 0.51 s total), `CYCLE2_RMMOD_RC=0`.
   - `modprobe bcmdhd` reconnected `wlan0:wifi:connected:MINDSTORMS`.
4. **Clean `systemctl reboot` (`13:23:17`)**:
   - `/var/lib/systemd/pstore/console-ramoops-0` verified `dhd_module_cleanup: closing wlan0 before unregister` (`141.055s`) -> `dhdpcie_bus_release` -> `reboot: Restarting system` (`141.749s`, **0.69 s** teardown) with `RST_STAT: 0x80 - SYSTEM_SWRESET_SYSTEM` and zero kernel panic/oops/watchdog timeout.
   - `wlan0` reconnected automatically to `MINDSTORMS` on the following boot (`13:25:00`).
