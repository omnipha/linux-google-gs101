# GS101 reference sources (Pixel 6 / 6 Pro, raven)

Local clones live in `~/github_repos/gs101-reference/` (read-only references, never commit them here). Use them to compare against our tree before writing or fixing a driver.

| Local path | Upstream | Branch | Use |
|---|---|---|---|
| `android-kernel-gs` | https://android.googlesource.com/kernel/gs | `android-gs-raviole-5.10-android14-qpr3` | Full Google Pixel 6 kernel: DTS (`arch/arm64/boot/dts/google/gs101-*`), defconfig, core drivers. Ground truth for what runs on the real device. |
| `soc-gs` | https://android.googlesource.com/kernel/google-modules/soc/gs | `android-gs-raviole-6.1-android16` | Google SoC modules: ACPM (`exynos_acpm*`, `gs-devfreq`, `gs_tmu_v3`), PMIC `s2mpg10/12/15-core`, clocks, PCIe, pinctrl, power domains. First stop for resets/timeouts around ACPM/DVFS. |
| `bcmdhd-bcm4389` | https://android.googlesource.com/kernel/google-modules/wlan/bcmdhd/bcm4389 | `android-gs-raviole-5.10-android14-qpr3` | BCM4389 WLAN driver as shipped. Compare `dhd_open`, `dhd_bus_devreset`, `dhd_gpio.c`, PCIe power-on sequence. |
| `bluetooth-broadcom` | https://android.googlesource.com/kernel/google-modules/bluetooth/broadcom | `android-gs-raviole-5.10-android14-qpr3` | Nitrous BT driver (dev_wake, power management, patchram). |
| `raviole-device` | https://android.googlesource.com/kernel/devices/google/raviole | `android-gs-raviole-6.1-android16` | Board config/Kconfig/defconfig fragments for raviole (raven/oriole). |

Other already-local sources:

- Our mainline-style tree: `~/github_repos/linux-google-gs101` (remote `upstream` = Nura `tensor-master`, mainline GS101 DTS + ACPM in `drivers/firmware/samsung`, `arch/arm64/boot/dts/exynos/google/gs101-raven.dts`).
- postmarketOS packaging: `~/github_repos/pmaports-mirror` (`device/*/device-google-raven`, `device-google-oriole`, `soc-google-gs101`, `linux-postmarketos-gs101`).
- Older bcmdhd/soc archives: `~/phone-second-life-data/mb010/bcmdhd-src` (5.10 + 6.1), `~/phone-second-life-data/mb010/gs-soc-src/soc-gs`.
- Mainline kernel: https://github.com/torvalds/linux (Exynos/Tensor drivers upstream: `drivers/firmware/samsung/exynos-acpm*.c`, `drivers/clk/samsung`, `drivers/soc/samsung`).
- Other projects to read: https://github.com/GrapheneOS/kernel_gs (Pixel kernel with patches).

Naming note: Tensor GS101 is a Google SoC built on Samsung Exynos IP, so upstream drivers keep the `exynos` prefix (ACPM = Alive Clock and Power Manager firmware that controls power, clocks, resets).

Workflow: `grep -rn <symbol> ~/github_repos/gs101-reference/<repo>`, then diff against our tree and port the missing sequence (regulator/clock/ACPM calls) instead of guessing.
