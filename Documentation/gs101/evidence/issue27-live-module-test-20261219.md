# Issue #27: guarded live load of the gs101 display modules on slot_b (2026-12-19)

Status: **plan and pre-state committed before the test**; results are appended per module.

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
