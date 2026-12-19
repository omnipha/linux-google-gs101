# Issue #27: guarded live load of the gs101 display modules on slot_b (2026-12-19)

Status: **all four modules PASS (load + bind) under the armed watchdog; display output blocked by 16 MiB CMA.**

Precondition: gate 2 PASS ([issue27-watchdog-proof-20261219.md](issue27-watchdog-proof-20261219.md)):
an un-petted s3c2410 watchdog resets the SoC and slot_b comes back unattended; pstore is
**not** preserved across a watchdog reset, so the harness keeps the kernel log on disk.

## 1. Harness

[`wdt-harness.py`](../tests/wdt-harness.py) (root, `setsid nohup`):

- disables systemd's runtime watchdog, opens `/dev/watchdog0`; requested 120 s, the driver
  rejects it with `EINVAL`; the largest accepted value is **87 s** (binary search, self-test
  06:02:33), which is used. 87 s = 65535 / (24.576 MHz / 256 / 128), the 16-bit WTCNT limit.
- pets every 10 s from one thread; a second thread appends new `/dev/kmsg` records to
  `kmsg-stream.log`, writes `dmesg` atomically to `dmesg-snap.txt`, fsyncs and `sync()`s
  every 5 s.
- `STOP` file: final snapshot, magic close, `RuntimeWatchdogUSec=30s` restored.
- `DEADLINE` file (epoch): when exceeded, final snapshot and starve the watchdog (bounds a
  hang in which the scheduler still runs, e.g. `insmod` stuck in D state). Once starving,
  `STOP` is ignored.
- A real freeze stops the pet thread -> hardware reset within 87 s.
- Runtime sysctl `kernel.panic=8`, `kernel.panic_on_oops=1`
  (`/etc/sysctl.d/90-mb010-selfreset.conf`): an Oops becomes a panic and a reboot after 8 s
  even before the watchdog.

Self-tests on 2026-12-19 (clean path only): 06:02:01-06:02:19 (timeout fell back to 30 s,
before the search was added) and 06:02:33-06:02:58 (87 s); both magic-closed and restored
`RuntimeWatchdogUSec` to `t 30000000`, no reset.

[`live-insmod-step.sh`](../tests/live-insmod-step.sh) does one load: arms `DEADLINE`
(+240 s), `insmod`, 90 s settle with fsynced heartbeats, dmesg delta, lsmod, backlight/drm/phy
sysfs, `devices_deferred`, clears the deadline.

## 2. Modules (cand27b build, identical to the 2026-12-17 staged ones)

| Module | Source | SHA-256 |
|---|---|---|
| `drm_dma_helper.ko` (dependency of gs101-drm, not in the running kernel) | `/home/user/cand27b-images/` | `b411c46d6e5f0cdb0ed575faf820ba2ab6b7869f91926ad670ee960ead311f20` |
| `gs101-drm.ko` | `/usr/local/lib/gs101-drm-staging/7.3.0-rc6-gs101/*.ko.zst` (decompressed) | `1d751f04204287c7756874aa3ae0f44009f7edf8f4bf0ec5767650e7745fc57e` |
| `panel-samsung-s6e3hc3.ko` | same | `6149aef8c4e6d18cd32f812a2c61474ccdeea26de997d77247687d70d6922931` |
| `phy-gs101-mipi-dsim.ko` | same | `82f8edf5475acd37891660f4dd0e3af5a40ab2192cd0d65b8ec9f4b154981b97` |

Pre-check against the running kernel (`7.3.0-rc6-gs101 #39`, Ubuntu clang 21.1.8;
`/proc/config.gz` sha256 `80ad30f9...` equals
`kernel-config/gs101-cand32-thermal-running-7.3.0-rc6-gs101-39.config`): vermagic
`7.3.0-rc6-gs101 SMP preempt mod_unload aarch64` matches, `MODVERSIONS` and `MODULE_SIG` are
off; every undefined symbol of the four modules is in the running kernel's `__ksymtab_*`
except four `drm_gem_dma_*`/`drm_fb_dma_*` symbols that `drm_dma_helper` provides. KCFI type
ids cannot be compared offline (the running kernel's build tree is not on the device; same
clang 21.1.8 version, `CFI_PERMISSIVE` off): a mismatch would show up as a CFI panic, which
the panic sysctl and the harness turn into a reset.

Insertion goes through `insmod` of the explicit files; the `install ... /bin/false`
blacklist in `/etc/modprobe.d/99-gs101-drm-defer.conf` and the quarantine stay in place, so
nothing loads these modules at boot.

## 3. Pre-state

| Item | Value |
|---|---|
| boot_id | `9a2a5c1d-dda4-4ec9-94b2-9dd76ab35c70` (boot started 05:45:41 by the gate 2 watchdog reset) |
| `gs101-bootctrl` | `active_slot=_b`; slot_a `retry=2 successful=0`; slot_b `retry=3 successful=1` |
| lsmod (gs101/s6e3hc3/dsim/drm_dma) | none |
| `/sys/class/backlight` | empty |
| `/sys/class/drm` | `card0 card0-Unknown-1 card1 renderD128` |
| `/sys/class/phy` | `phy-11100000.phy.1 phy-11100000.phy.2 phy-14704000.phy.0` |
| `devices_deferred` | empty |
| battery / thermals | 94 % / 52-55 C |

## 4. Order and pass criteria

Order (one at a time, harness armed throughout): `drm_dma_helper` -> `gs101_drm` ->
`panel_samsung_s6e3hc3` -> `phy_gs101_mipi_dsim`. Pass for a step = `insmod` rc 0, system
alive through the 90 s settle, no Oops/panic/`timed out`/`-110`/CFI lines in the dmesg delta.
Expected: `gs101_drm` defers (DSI PHY absent), the panel binds only once the DSI host exists,
the component bind happens at the last step. On a reset: read `harness.log`,
`kmsg-stream.log`, `dmesg-snap.txt`, `step-*.log` in `/home/user/wdt-proof/live-20261219/`.

## 5. Results

Harness armed 06:03:49 (pid 13633, `GETTIMEOUT=87`, `pet_every=10`, `--max 2400`), output in
`/home/user/wdt-proof/live-20261219/`.

| Step | Time | insmod rc | Settle | dmesg delta | Bad markers | State after | Verdict |
|---|---|---|---|---|---|---|---|
| `drm_dma_helper` | 06:03:53 | 0 | 30 s alive | 1 line (own marker) | 0 | loaded, refcount 0; drm/phy sysfs unchanged, no deferred devices | **PASS** |
| `gs101_drm` | 06:04:40 | 0 | 90 s alive | 1 line (own marker) | 0 | loaded (uses `drm_dma_helper`); `devices_deferred`: `1c2c0000.dsi` (waits for the DSI PHY, as expected); no new DRM card, no backlight | **PASS** |
| `panel_samsung_s6e3hc3` | 06:06:23 | 0 | 90 s alive | own marker + 1 unrelated wlan line | 0 | loaded, refcount 0; driver registered but not bound (no DSI host yet); `/sys/class/backlight` still empty (expected before the DSI host exists); `1c2c0000.dsi` still deferred | **PASS** (load only; backlight check moves to after the PHY step) |
| `phy_gs101_mipi_dsim` | 06:08:05 | 0 | 150 s alive | 18 lines, see below | 0 | full component bind; `card2` + `card2-DSI-1` (`connected`, `enabled=disabled`), `/sys/class/backlight/panel-s6e3hc3` `brightness=1023 max_brightness=2047 bl_power=0`, `phy-phy-mipi-dsim0.3`, no deferred devices | **PASS** (probe/bind); display output not yet functional (fbdev `-ENOMEM`) |

dmesg delta of the PHY step (complete, timestamps are seconds since the 05:45:41 boot):

```
[ 1343.916645] live-insmod-step: insmod phy-gs101-mipi-dsim
[ 1343.926067] gs101-drm gs101-drm: bound 1c0b0000.dpp (ops gs101_dpp_comp_ops [gs101_drm])
  ... 1c0b1000 .. 1c0b5000.dpp bound likewise ...
[ 1343.926220] gs101-drm gs101-drm: bound 1c2c0000.dsi (ops gs101_dsim_comp_ops [gs101_drm])
[ 1343.926277] gs101-drm gs101-drm: bound 1c300000.display-controller (ops gs101_decon_comp_ops [gs101_drm])
[ 1343.926296] gs101-drm gs101-drm: components bound (dpps=6)
[ 1343.950470] Console: switching to colour dummy device 80x25
[ 1343.954675] gs101-drm gs101-drm: conflicting aperture cleared
[ 1343.954984] gs101-drm-decon 1c300000.display-controller: quiesced active bootloader DECON0 (ret=0)
[ 1343.955321] [drm] Initialized gs101-drm 1.0.0 for gs101-drm on minor 2
[ 1343.955329] gs101-drm gs101-drm: drm device registered, setting up fbdev client
[ 1343.955505] gs101-drm gs101-drm: [drm] *ERROR* fbdev: Failed to setup emulation (ret=-12)
[ 1343.955523] gs101-drm gs101-drm: drm client setup complete
[ 1354.132675] gs101-drm gs101-drm: [drm] *ERROR* fbdev: Failed to setup emulation (ret=-12)
```

The `gs101_dsim_bind` NULL dereference of 2026-12-05 (`issue27-drm-probe-20261205.log`, kernel
`#37`) does not recur. No DSI command was sent yet (no modeset; `crtc=(null)` on all planes in
`/sys/kernel/debug/dri/2/state`), so the 12-05 DSI `-110` / `flip_done timed out` / freeze
path has **not** been exercised.

Harness stopped cleanly at 06:12:13 (`STOP`, 101 snapshots, magic close,
`RuntimeWatchdogUSec` back to `t 30000000`). System alive 4 min after the bind, 50 C, slot
flags unchanged. The four modules stay loaded in this boot; systemd's 30 s hardware watchdog
covers a later hard freeze.

Side effects in this boot: `simpledrm` (`card0`) was replaced by the aperture takeover and
DECON0 was quiesced, so the bootloader framebuffer that phoc used is gone (screen dark until
the next boot; phoc/phosh still running). Nothing persistent changed.

## 6. Findings and next #27 blocker

1. All three display modules (plus `drm_dma_helper`) load and bind on the **unchanged,
   known-good slot_b kernel** `#39` under the watchdog harness. Their undefined symbols are
   all exported by that kernel, so no new kernel image is needed for the drivers.
2. Display output is blocked by **CMA**: `CmaTotal 16384 kB`, `CmaFree 3992 kB` after the
   bind, while one 1440x3120 XRGB8888 framebuffer needs 17 971 200 bytes; hence
   `fbdev: Failed to setup emulation (ret=-12)`, and compositor dumb buffers (GEM DMA) would
   fail the same way. The DT `linux,cma` node is rejected on this device (RCA section 3), so
   the fix is a cmdline `cma=` (e.g. `cma=96M` for fbdev plus double buffering), which needs a
   vendor_boot write and a reboot.
3. Consequence for the gate plan: the slot_a attempt with the cand27b Alpine-built kernel
   (gate 4) was the vehicle to get the DRM modules loadable; that goal is reached on slot_b.
   The useful next boot test is a **cmdline-only** change (`cma=96M` + watchdog arming) on top
   of the known-good kernel, not the cand27b kernel. Not flashed in this session, see
   section 7.

## 7. Gate 3 images (offline, not flashed)

Built with [`build-cand27b-boot.sh`](../tests/build-cand27b-boot.sh) from
`/home/user/backup-parts-20261219/vendor_boot_b.bin` (sha256 `4151d4ef...`, equals the live
`vendor_boot_b`), `open_timeout` reduced from 300 to 90 s (systemd opens `/dev/watchdog0`
at ~62 s; the core pets the boot-armed watchdog until then; the watchdog then resets within
<=87 s after the last pet if the boot hangs). Script checks passed: `pmos.debug-shell`, 60 s
auto-continue, no `pmos_hold_boot`, drm install-block present, DTB region identical.

| Dir | `boot.img` | `vendor_boot.img` | extra cmdline |
|---|---|---|---|
| `/home/user/cand27b-images-wdt90/` | `319f46b3bf4c95bb99a38ad9de857b3e97f45941b6c2372113278b8c427a106c` (cand27b, unchanged) | `205f0d2be96175b3693d59f253d81564d6e60080270e40956e1ecd0a50e28886` | `s3c2410_wdt.tmr_atboot=1 watchdog.open_timeout=90` |
| `/home/user/cand27b-images-wdt90-cma96/` | same | `d38ab61574e6c79a217a2c189e70654422207290a1e976c3c9753f86b810f667` | `... watchdog.open_timeout=90 cma=96M` |

The vendor_boot images carry only DTB + ramdisk + cmdline, so either can be paired with the
known-good slot_b kernel (`boot_b`, whole-partition sha256 `a8002dff...`) instead of the
cand27b `boot.img`. That pairing (slot_a = copy of `boot_b` + `wdt90-cma96` vendor_boot) is
the recommended next attempt; it changes only the cmdline relative to slot_b. It differs from
the images authorised for gate 4 (cand27b `boot.img`), so it was not written in this session.

