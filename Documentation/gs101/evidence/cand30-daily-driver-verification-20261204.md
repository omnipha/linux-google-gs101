# Pixel 6 Pro (`raven` / `mb010`) Daily-Driver `cand30` Final Verification (2026-12-04)

## 1. Scope & Verified Image Artifacts

Final cold-boot verification performed after flashing guarded `cand30` (`flash-cand30-all.sh`, `PASS: SSH up after 76s!`) on Google Pixel 6 Pro (`raven`, hostname `mb010`, Linux `7.3.0-rc6-gs101 #22 SMP PREEMPT`):

- `boot_a` (`cand30-debug-shell/boot.img`): `12882bd2c96034536d577869c16fd2122ead828538ec26ebc99938ace352de0d`
- `vendor_boot_a` (`cand30-debug-shell/vendor_boot.img`, retaining 60 s auto-continue `pmos.debug-shell` and 2-FDT `gs101-raven.dtb`): `c271ba3c4aeeb61ea23a1e4a8095ea68fef5e57ad74a278867c384143c961c30`
- `userdata` (`endimage-cand30-4k.img`, 4K GPT `5,368,709,120` B): `de8764ef61503c3324b96f7736e660aea7f9f65272992e93055290bc7e60cd79`
- Offline image audit (`audit-endimage.sh`): `PASS=8 WARN=1 FAIL=0` (4K primary/backup GPT valid, `e2fsck -n` clean on both partitions, UUIDs matched, overlay diff `0`, root `0:0` directory/file permissions clean).

Key commits on `main` included in this verified build:
- `8ee59047e`: `gs101-pixel-common.dtsi` + `max77759_charger.c` + `tcpci_maxim_core.c` Type-C VBUS / charger supply probe sync.
- `19a559d8d`: `exynos-acpm.c` TX/RX ring drain & non-blocking DVFS handling ported from `soc-gs` + `CONFIG_CPU_FREQ_DEFAULT_GOV_PERFORMANCE=y`.
- `080deb21b`: `cand30` daily-driver rootfs overlay (`mb010` hostname/mDNS, fixed WLAN MAC, `wireless-regdb`, PulseAudio/ALSA tools, display helper, `text-scaling-factor=1.5`, US OSK).
- `47e631293`: Removed legacy `/ 16` BT baudrate divisor from `hci_bcm.c` / `hci_serdev.c` (matching 196.608 MHz APM UART clock) and ensured `0755` permissions for `etc/pulse/default.pa.d`, `etc/systemd/resolved.conf.d`, and `etc/udev/rules.d`.
- `c2d4c4bd5` & `ef950e6ae`: Updated `gs101-bt-init.sh` to reload `hci_uart`/`btbcm` on cold boot whenever `hciconfig` shows an unpatched `00:00:00:00:00:00` or `AA:AA:AA:AA:AA:AA` controller address after firmwareless initramfs probe.

---

## 2. Live Post-Flash Verification Results (`ef950e6ae`)

| Area | Related Issues | Observed Evidence (post-flash cold boot) |
| :--- | :--- | :--- |
| **System & Boot** | `#10`, `#15` | `systemctl is-system-running` -> `running`, `systemctl --failed` -> `0 loaded units`, CPUFreq governors `performance performance performance`. |
| **Bluetooth Cold-Boot & BlueZ** | `#14`, `#19` | `gs101-bt-init.service` detected `bd_addr=AA:AA:AA:AA:AA:AA` and reloaded `hci_uart`/`btbcm` automatically; `BCM4389C1 ES1PX_GG_R4` patched (`3038` chunks); `hci0` `UP RUNNING PSCAN` (`43:89:00:00:76:93`); `bluetoothctl show` reports `Controller 43:89:00:00:76:93 Google Pixel 6 Pro [default]`, `Powered: yes`, A2DP Sink/Source & HFP UUIDs; `/org/bluez/hci0` active on D-Bus; live inquiry scan detected nearby BT devices (`Withings Aura F2`, `[TV] 65" QLED`, `65" Neo QLED`). |
| **WLAN, mDNS, RegDB & ACPM** | `#16`, `#18` | `wlan0` `UP` (`00:90:4c:8f:c6:85`), `SSID: MINDSTORMS` (`5620.0` MHz, `288.0/272.0` MBit/s, IP `192.168.178.151/24`), `resolvectl` `+DefaultRoute +LLMNR +mDNS`, `cfg80211: Loading compiled-in X.509 certificates for regulatory database`, `ACPM errors count: 0`, `curl -I https://example.com` -> `HTTP/2 200`, host->`192.168.178.151` SSH succeeds, UDP `5353` mDNS query answered by `('192.168.178.151', 5353)`. (Note: dynamic `ondemand` under `bcmdhd` load remains unsafe and caused a reset in pre-final testing; `performance` default stays active.) |
| **Charger & VBUS** | `#17` | `VBUS errors: 0` (`Failed to get vbus regulator handle` eliminated). `tcpm-source-psy-1-0025` `ONLINE=1` (`5000000` uV, `1500000` uA). `1-0066-charger` regmap confirms `0xb9=0x05` (`CHG_BUCK_ON`), `0xc2=0x3b` (`1500000` uA ILIM), `0xc5=0x2a` (`CHGINSEL=1`), `0xb5=0x60` (`VBUS_VALID`), transitioning from `STATUS=Charging` / `CHARGE_TYPE=Fast` / `ONLINE=1` (at `95%`) to `CHG_DTLS=DONE` (`STATUS=Full`, `CAPACITY=96`, `4.268` V). |
| **Audio & Display** | `#19` | PulseAudio `17.0` running with `module-bluez5-discover` & `module-switch-on-connect`; `snd-usb-audio.ko.zst` present in `/lib/modules/7.3.0-rc6-gs101/kernel/sound/usb/`; `/etc/pulse/default.pa.d` mode `0755`. `gs101-display status` reports `fb0_blank=0 drm_status=connected drm_enabled=enabled backlight_nodes=none`. (Internal speakers use AoC DSP and OLED continuous brightness requires DSI panel driver; USB-C audio, BlueZ audio, and `fb0/blank` wake/blank are active.) |
| **Phosh Desktop & Touch** | `#10` | `spi0.0` bound natively to `s6sy761`, `panfrost` loaded (`in use 3`), `phoc`, `phosh`, `squeekboard`, `pulseaudio` running; `text-scaling-factor=1.5`, `input-sources=[('xkb', 'us')]`, `screen-keyboard-enabled=true`; visual screenshot captured at `Documentation/gs101/evidence/issue10-image/phosh-cand30-scaling15.png` (`52` KiB, visually verified). |

## 3. Post-5-Minute Idle Thermal Guard & `schedutil` Verification (`2b4affe10`)

Following commit `2b4affe10` (`7.3.0-rc6-gs101 #23`), the permanent `performance`-governor lock was removed from kernel `.config` (`CONFIG_CPU_FREQ_DEFAULT_GOV_SCHEDUTIL=y`) and rootfs (`gs101-cpufreq-performance.service` deleted), journald size was capped (`SystemMaxUse=128M`, trimming live journals to `112M`), and `gs101_acpm_tmu` (`drivers/thermal/samsung/gs101_acpm_tmu.c`) exposed all 6 SoC die thermal zones over ACPM channel `9`:

- `boot_a` (`cand30-debug-shell/boot.img`): `58e7f8097117b86cc5990f5af39b027b7e389a87dece71b0458fa4fb1f9a84f4`
- `vendor_boot_a` (`cand30-debug-shell/vendor_boot.img`): `40aa55cc3747edac5641da94efd9a35e16f0bcde20d5ef9993b7814f22cf14f5`
- `userdata` (`endimage-cand30-4k.img`): `9572cfb7ce95e7d5ebda5eddab2c8fa3010c2eccdebfea4b095c5eb39d340e0e`
- Image audit with thermal guard (`audit-endimage.sh --thermal-log Documentation/gs101/evidence/thermal-guard-20261204.log`): `PASS=10 WARN=1 FAIL=0` (confirms `PERF_LOCK_PRESENT=false` and `7 reading(s) <= 65C`).
- At `UPTIME=300.79` (5 min idle), `LOADAVG=0.26 0.20 0.10`, `95%` idle, `ACPM errors: 0`, `hci0` `UP RUNNING PSCAN`, governors `schedutil` (`policy0=1197000`, `policy4=400000`, `policy6=984000` kHz):
  - `big-thermal`: `50000` m°C (`50.0` °C)
  - `max170xx_battery`: `22000` m°C (`22.0` °C)
  - `mid-thermal`: `51000` m°C (`51.0` °C)
  - `little-thermal`: `51000` m°C (`51.0` °C)
  - `g3d-thermal`: `50000` m°C (`50.0` °C)
  - `isp-thermal`: `49000` m°C (`49.0` °C)
  - `tpu-thermal`: `50000` m°C (`50.0` °C)

## 4. Final `cand30` Verification: Issues #20, #21, 3x Reboot & 30-Min Thermal Soak (`6e05dcb87`)

Deployed guarded `cand30` end-image (`flash-cand30-all.sh`, `boot_a` `58e7f8097117b86cc5990f5af39b027b7e389a87dece71b0458fa4fb1f9a84f4`, `vendor_boot_a` `5400e318390a2e6c9bba73d7039e9dcd2fdae6b0f16b0c4636ffcb6dd906432a`, `userdata` `c4ebaf90a5e9f9509091bdddd4853f86e00871beb181cb148d4ef08c761b4885`) and verified every daily-driver subsystem, 3-cycle reboot behavior, and 30-minute continuous thermal/stability soak:

1. **Dynamic Phosh + Panfrost DRM/Render & Console Silence (#20, #21)**:
   - `phosh-session.service` (`gs101-phosh-launch`) automatically selects whichever `/dev/dri/card[0-9]*` holds connector `Unknown-1` (`WLR_DRM_DEVICES=/dev/dri/card0` or `/dev/dri/card1` across boots) alongside `WLR_RENDER_DRM_DEVICE=/dev/dri/renderD128` (`Panfrost` mapped in `/proc/$(pgrep -n phoc)/maps`).
   - `wlr-randr`: `Unknown-1` `1440x3120 px, 60.000000 Hz`, `Scale: 2.500000`.
   - `glmark2-es2-wayland -b shading:duration=2.0`: `GL_VENDOR: Mesa`, `GL_RENDERER: Mali-G68 MC20 (Panfrost)`, `GL_VERSION: OpenGL ES 3.1 Mesa 26.3.1`, `FPS: 405 FrameTime: 2.474 ms`, `glmark2 Score: 404`.
   - Text scaling `1.5`, `screen-keyboard-enabled=true`, `squeekboard` running, D-Bus `sm.puri.OSK0.SetVisible true` -> `(<true>,)` -> `false` verified; fresh `grim` screenshot visually verified at `Documentation/gs101/evidence/issue10-image/phosh-cand30-scaling15.png`.
   - `gs101-display status`/`off`/`on` verified `fb0_blank=0` -> `1` -> `0` (`backlight_nodes=none` on `simpledrm`).
   - Touch & keys verified (`/proc/bus/input/devices`: `s6sy761` `event1`, `gpio-keys` `event0`; `touchmon.service` active); BT `hci0 UP RUNNING PSCAN`, `Powered: yes`; `wlan0` `192.168.178.151/24` (`ping 8.8.8.8` 2/2 0% loss); PulseAudio `module-bluez5-discover` & `auto_null` active (`aplay -l` no hardware soundcards — AoC DSP not in mainline, `#19`).
   - `/proc/sys/kernel/printk = 4 4 1 4`, `dhd_msg_level = 1`, `DHCP ACK` / `PACKET COUNT` / `wdev null` `dmesg` spam lines = `0`.

2. **3x Reboot Verification (`Documentation/gs101/evidence/reboot-3x-verification-20261204.log`)**:
   - **Cycle 1/3** (`sudo reboot`): USB disconnect `+15s`, re-enumerated `+36s` (`18d1:d001`), SSH `+102s`; `phosh=active` (`WLR_DRM_DEVICES=/dev/dri/card0`, `WLR_RENDER_DRM_DEVICE=/dev/dri/renderD128`), `squeekboard=running`, `TEXT_SCALE=1.5`, `GOVERNOR=schedutil`, `PRINTK=4 4 1 4`, `DHD_MSG_LEVEL=1`, `SPAM_COUNT=0`, `ACPM_TIMEOUT=0`, `WLAN0=192.168.178.151/24`, `THERMAL_MAX_C=60.0`.
   - **Cycle 2/3** (`sudo reboot`): USB disconnect `+15s`, re-enumerated `+37s` (`18d1:d001`), SSH `+102s`; identical verified post-boot state (`THERMAL_MAX_C=58.0`, `SPAM_COUNT=0`, `ACPM_TIMEOUT=0`).
   - **Cycle 3/3** (`sudo reboot`): Confirmed Pixel A/B retry exhaustion tracked in **Issue #22** (`enter-reason: BL1 requested | slot-retry-count:a: 1 | slot-successful:a: no`; `devinfo` intentionally untouched for safety). Guarded recovery via `boot_a` flash (`slot-retry-count:a` restored to `3`) + `fastboot reboot` returned to Linux SSH in `+85s`, verifying identical post-boot state (`THERMAL_MAX_C=61.0`, `SPAM_COUNT=0`, `ACPM_TIMEOUT=0`).

3. **30-Minute Stability & Thermal Soak (`Documentation/gs101/evidence/stability-30m-20261204.log`) & Final Audit**:
   - 7 samples across `t=0m..30m` (`UPTIME=31 min`, `PROC_UPTIME=1915.76s`, `load average: 0.02, 0.04, 0.06`):
     - `schedutil` active throughout (`t=30m`: `c0:1803000 c4:1663000 c6:1582000` kHz).
     - All 7 thermal zones stayed between `22.0` °C (`max170xx_battery`) and `50.0` °C (`mid-thermal` / `little-thermal` at `t=0m` & `t=30m`; `t=5m..25m` `46.0–49.0` °C), well below the `65.0` °C guard.
     - `PHOSH=active running 0` restarts, `SQUEEKBOARD=running`, `WLAN0=192.168.178.151/24`, `HCI0=UP RUNNING PSCAN POWERED=yes` (`t=5m..30m`), `SPAM_COUNT=0`, `ACPM_ERR=0`, `CHARGER=1/Full/4286093`.
   - Offline audit (`audit-endimage.sh --img .../endimage-cand30-4k.img --vendor-boot .../cand30-debug-shell/vendor_boot.img --thermal-log Documentation/gs101/evidence/stability-30m-20261204.log`): **`PASS=12 WARN=1 FAIL=0`** (`49 reading(s) <= 65C`).
