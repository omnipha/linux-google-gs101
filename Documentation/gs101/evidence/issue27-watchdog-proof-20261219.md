# Issue #27 gate 2: hardware watchdog reset proof on slot_b (2026-12-19)

Status: **test planned, not yet executed** (this section is committed before the test, the
results are appended afterwards). Device `mb010`, slot_b `cand31-final` (kernel
`7.3.0-rc6-gs101 #39`), up since 00:59, battery 94 %, 50-51 C.

Purpose: prove that an un-petted `s3c2410-wdt` (`10060000.watchdog`) resets the SoC and that
BL1/ABL then boots slot_b again with exactly one retry consumed. Without that, a frozen
slot_a attempt is unbounded (see
[issue27-abl-fallback-proof-20261219.md](issue27-abl-fallback-proof-20261219.md)).

## 1. Who pets the watchdog

| Fact | Evidence |
|---|---|
| Holder of `/dev/watchdog0` | `/proc/1` (`systemd`), the only process with an fd on `/dev/watchdog*` (scan of `/proc/*/fd`) |
| Config | `/etc/systemd/system.conf.d/watchdog.conf`: `RuntimeWatchdogSec=30s`, `RebootWatchdogSec=10min`; no other `system.conf` drop-in |
| Open time | journal `01:00:34 systemd[1]: Using hardware watchdog /dev/watchdog0: 'S3C2410 Watchdog', version 0` / `Watchdog running with a hardware timeout of 30s`, i.e. about 62 s after kernel start (systemd starts only after the 60 s pmOS debug-shell wait) |
| Driver state at probe | `s3c2410-wdt 10060000.watchdog: watchdog inactive, reset disabled, irq disabled` (so nothing arms it before userspace) |
| DT | `google,gs101-wdt`, `samsung,cluster-index = 0`, `samsung,syscon-phandle`, `timeout-sec = 30`, no `status` override |
| Kernel | `CONFIG_S3C2410_WATCHDOG=y`, `CONFIG_WATCHDOG_NOWAYOUT` not set, `CONFIG_WATCHDOG_HANDLE_BOOT_ENABLED=y` |
| Persistent store | `ramoops@fd3ff000` 4 MiB registered (`console-ramoops` expected after a reset if DRAM is preserved) |

## 2. Pre-state

| Item | Value |
|---|---|
| `gs101-bootctrl status` | `active_slot=_b`; slot_a `retry=2 successful=0 raw=02080000`; slot_b `retry=3 successful=1 raw=03060000` |
| devinfo sha256 (whole partition) | `19d2f0c3e19ca08e5cd911fbbb3f5978e50618b1472283470ca0e5b13c1721a7` |
| devinfo bytes `0x30..0x37` | `02080000 03060000` |
| boot_id | `6e1bf8ad-a712-4981-8a47-939648341129` |
| `/sys/fs/pstore` | empty |
| Observation supporting gate 1 | the boot at 00:59 consumed one retry on slot_b (`gs101-mark-boot-successful` log: `slot_b: updated 02040000 -> 03060000 (retry=3 successful=1)`, i.e. BL1 had decremented 3 -> 2 and set no successful bit before the heal) |

## 3. Test plan

1. Commit and push this document (done before step 2).
2. Stop the petter cleanly: `busctl set-property org.freedesktop.systemd1
   /org/freedesktop/systemd1 org.freedesktop.systemd1.Manager RuntimeWatchdogUSec t 0`
   (systemd disables the card and closes the device). Verify with a `/proc/*/fd` scan that
   nobody holds `/dev/watchdog0`.
3. A detached helper (`setsid`, root) opens `/dev/watchdog0`, issues `WDIOC_GETSUPPORT`,
   `WDIOC_SETTIMEOUT` = 15 s (reads back `WDIOC_GETTIMEOUT`), writes a marker to `/dev/kmsg`,
   `sync`s and logs to `/home/user/wdt-proof/`. It never writes to the device again and does
   not close it (no magic close).
4. Expected: reset about 15 s later; BL1 runs, slot_b boots, retry decremented once and
   healed by `gs101-mark-boot-successful.service`.
5. Safety net inside the helper: if the SoC is still running 60 s after the timeout it writes
   the magic close `V`, restores `RuntimeWatchdogUSec=30s` and logs `NO_RESET`
   (=> PACKAGE_BLOCKED, slot_a stays forbidden).
6. After the reset: collect `journalctl -b -1`, `/sys/fs/pstore`, devinfo before/after,
   boot_id change, and complete this document.

## 4. Known risk (accepted by the supervisor)

No fastboot host is attached. If a watchdog reset makes the ABL stop in fastboot/upload mode
instead of continuing the boot, the device needs the operator. That is part of what the test
establishes; the retry bytes show only a slot_b boot, which has no downside on its own.

## 5. Results

(pending)
