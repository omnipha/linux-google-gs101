# Issue #24 — GS101 `s2idle` / Suspend-Resume Root-Cause Analysis & WIP Patch Plan (2026-12-04)

## 1. Frozen-Device Recovery Attempts (Step 1)

Device `mb010` entered `sudo rtcwake -m freeze -s 5` (`s2idle`) at `22:07:43 CET` on `2026-12-04` and did not wake when the 5-second `s2mpg10-pmic` `rtc-alarm0` timer expired (`USB 1-1: USB disconnect, device number 126`, no re-enumeration).

Host-side recovery attempts executed before leaving the device untouched on USB:

| Attempt | Target / Mechanism | Observed Result |
|---|---|---|
| `ping` / SSH check | `172.16.42.1` (USB CDC-NCM), `192.168.178.151` (WLAN) | 100% packet loss (`NO_PING_USB`, `NO_PING_WLAN`) |
| USB enumeration check | `lsusb`, `fastboot devices`, `/sys/bus/usb/devices/usb1/1-0:1.0/usb1-port1/state` | No `18d1:*` device; port state `not attached` |
| Wake-on-LAN MagicPacket | UDP port 9 (`0xff*6 + 00904c8fc685*16`) to `192.168.178.151` & `192.168.178.255` | No wake / no ARP or ICMP response |
| Host USB port reset / power wakeup | `power/control=on` on `usb1-port1`, `disable` `1 -> sleep 1 -> 0` (leaving `usb1` root hub untouched) | Re-checked `lsusb`, `usb1-port1/state`, and `ping`: still `not attached` / unresponsive |

Per operator constraints, no physical button press was requested and hardware resume testing is deferred until manual reset into `fastboot` or reboot.

---

## 2. Mainline vs Reference (`~/github_repos/gs101-reference`) Diff Findings

Comparing mainline drivers against `soc-gs` (`drivers/soc/google/exynos-pm.c`, `drivers/pinctrl/gs/pinctrl-exynos.c`, `drivers/usb/dwc3/dwc3-exynos.c`, `drivers/pci/controller/dwc/pcie-exynos-rc.c`) and `android-kernel-gs/arch/arm64/boot/dts/google/gs101.dtsi` identified five gaps:

1. **Missing `EINT_TYPE_WKUP_MUX` handling in `drivers/pinctrl/samsung/pinctrl-exynos.c`**
   - Reference `soc-gs/drivers/pinctrl/gs/pinctrl-exynos.c` handles both `EINT_TYPE_WKUP` and `EINT_TYPE_WKUP_MUX` in `exynos_pinctrl_suspend()` and `exynos_pinctrl_resume()`.
   - Mainline `gs101_pinctrl_suspend()` and `gs101_pinctrl_resume()` only checked `bank->eint_type == EINT_TYPE_WKUP`, skipping `exynos_set_wakeup(bank)` and EINT filter switching (`EXYNOS_FLTCON_ANALOG` / `EXYNOS_FLTCON_DIGITAL`) for any muxed wakeup bank.

2. **Missing GS101 PMU wakeup enable/status handling and `s2idle` C2 gating in `drivers/soc/samsung/exynos-pmu.c`**
   - Reference `android-kernel-gs/arch/arm64/boot/dts/google/gs101.dtsi` (`exynos-pm` node) defines:
     - `wakeup_stat_offset = <0x3950>, <0x3954>;` (`GS101_WAKEUP_STAT`, `GS101_WAKEUP2_STAT`)
     - `wakeup_int_en_offset = <0x3944>, <0x3964>;` (`GS101_TOP_INT_EN`, `GS101_WAKEUP2_INT_EN`)
     - `wakeup_int_en = <0x100BF>, <0x0>;` (`RTC_ALARM | RTC_TICK | TRTC_ALARM | TRTC_TICK | EINT | EINT_FAR | MAILBOX_AOC2AP | USB_REWA`)
     - `eint_wakeup_mask_offset = <0x3a80>, <0x3a84>, <0x3a88>;` (`GS101_EINT_WAKEUP_MASK..MASK3`)
   - Reference `soc-gs/drivers/soc/google/exynos-pm.c` (`exynos_set_wakeupmask()`) clears `wakeup_stat` (`0x3950`/`0x3954`), writes `wakeup_int_en` (`0x3944`/`0x3964`), and logs wakeup status registers on resume (`exynos_show_wakeup_reason()`).
   - Mainline `exynos_cpupm_suspend_noirq()` unconditionally sets `pmu_context->sys_insuspend = true` without programming `GS101_TOP_INT_EN` / clearing `GS101_WAKEUP_STAT`, AND `gs101_cpu_pmu_offline()` skips `__gs101_cpu_pmu_offline()` whenever `sys_insuspend` is true — preventing CPU C2 (`GS101_CPU_INFORM` + `GS101_GRP2_INTR_BID_ENABLE`) programming during `s2idle` idle entry.

3. **Unconditional `dwc3` USB shutdown during `s2idle` in `drivers/usb/dwc3/dwc3-exynos.c`**
   - Mainline `dwc3_exynos_suspend()` unconditionally disables all `usbdrd31` clocks (`bus_early`, `susp_clk`, `link_aclk`, `link_pclk`) and `vdd33`/`vdd10` regulators even during `PM_SUSPEND_TO_IDLE`, immediately disconnecting USB CDC-NCM when `rtcwake -m freeze` is invoked.
   - Reference `soc-gs/drivers/usb/dwc3/dwc3-exynos.c` gates/guards based on `pm_runtime_suspended(dev)` and tracks active gadget/OTG state separately via `dwc3-exynos-otg.c`.

4. **Unconditional GS101 PCIe link/regulator teardown in `drivers/pci/controller/dwc/pci-exynos.c`**
   - Reference `soc-gs/drivers/pci/controller/dwc/pcie-exynos-rc.c` coordinates `pcieon_sleep` / `STATE_LINK_DOWN` PHY isolation and MSI enable bits across suspend/resume.
   - Mainline `exynos_pcie_suspend_noirq()` unconditionally drops `reset_gpio`, disables `GS101_PCIE_APP_LTSSM_ENABLE`, and cuts `supplies` without preserving link state for `s2idle` (`bcmdhd` Wi-Fi attached), and `exynos_pcie_resume_noirq()` does not re-enable `GS101_PCIE_IRQ0_EN..IRQ2_EN` after full power-down.

5. **`s2mpg10` PMIC IRQ propagation (`drivers/mfd/sec-common.c` / `sec-irq.c` / `drivers/rtc/rtc-s5m.c`)**
   - `s2mpg10-rtc` (`rtc-s5m.c`) calls `enable_irq_wake(info->irq)` -> `regmap_irq_set_wake()` propagates wake count to `sec_pmic->irq` (`gpa0-6`), and `sec_pmic_suspend()` calls `enable_irq_wake(sec_pmic->irq)` + `disable_irq(sec_pmic->irq)`.
   - Thus `eint_wake_mask_values` keeps `gpa0-6` unmasked in `GS101_EINT_WAKEUP_MASK`, meaning wakeup delivery into AP depends on GS101 PMU `GS101_TOP_INT_EN` (`EINT` + `RTC_ALARM`), `s2idle` C2 / ACPM handshake, and PSCI idle exit rather than missing `regmap-irq` `.wake_base`.

---

## 3. WIP/Experimental Mainline Patch Plan & Remaining Hardware Blocker

Implemented as a compile-verified WIP/experimental series on `main`:
- `drivers/pinctrl/samsung/pinctrl-exynos.c`: add `EINT_TYPE_WKUP_MUX` to `gs101_pinctrl_suspend()` and `gs101_pinctrl_resume()`.
- `drivers/soc/samsung/exynos-pmu.c`: in `exynos_cpupm_suspend_noirq()` / `resume_noirq()`, avoid blocking `CPU_PM_ENTER` when `pm_suspend_target_state == PM_SUSPEND_TO_IDLE`, clear `GS101_WAKEUP_STAT` / `GS101_WAKEUP2_STAT` and write `GS101_TOP_INT_EN = 0x100BF` / `GS101_WAKEUP2_INT_EN = 0x0` for `"google,gs101-pmu"`, and log `WAKEUP_STAT` / `WAKEUP2_STAT` on resume.
- `drivers/usb/dwc3/dwc3-exynos.c`: retain clocks and `vdd33`/`vdd10` regulators during `PM_SUSPEND_TO_IDLE` or `device_may_wakeup(dev)` and track `suspended_in_s2idle` cleanly for balanced resume.
- `drivers/pci/controller/dwc/pci-exynos.c`: retain GS101 PCIe link/supplies across `PM_SUSPEND_TO_IDLE` (`suspended_keep_link`) and restore `exynos_pcie_enable_irqs(ep)` in `exynos_pcie_resume_noirq()` after full teardown.

### Explicit Unverified Scope / Remaining Hardware Blocker
- Deep suspend (`SYS_SLEEP` / `mem`) still requires vendor `PMUCAL` / `cal_pm_enter` sequences or PSCI `SYSTEM_SUSPEND` firmware support not present in mainline `gs101`.
- **No live resume test has been run yet** with these patches because `mb010` remains frozen in pre-patch `s2idle` until physically reset; this series is **WIP/experimental — requires hardware resume test**.
