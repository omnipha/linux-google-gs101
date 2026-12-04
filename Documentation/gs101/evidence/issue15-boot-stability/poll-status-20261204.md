# Issue #15 Bounded Device Poll Status (2026-12-04)

**Date**: 2026-12-04  
**Target Hardware**: Google Pixel 6 Pro (`raven`, Tensor GS101 SoC, hostname `mb010`)  
**Issue**: [#15](https://github.com/omnipha/linux-google-gs101/issues/15)  
**Result**: `PACKAGE_BLOCKED` — Device remained halted in `cand26-debug-shell` initramfs `fsck` keywait throughout the bounded 300 s poll window (no physical `Volume-Up` or `Power + Volume-Down` input observed).

---

## 1. Bounded Poll Parameters & Output

- **Script**: `/home/gregor/phone-second-life-data/mb010/flash-scripts/poll-issue15-20261204.sh`
- **Log**: `/home/gregor/phone-second-life-data/mb010/flash-scripts/poll-issue15-20261204.log`
- **Max window**: `300 s` (`5 s` probe cadence for `fastboot devices`, `172.16.42.1:22`, `172.16.42.1:23`, `/dev/ttyACM*`; `60 s` summary log interval with ICMP check)
- **Window**: `2026-12-04T12:14:46+01:00` – `2026-12-04T12:20:05+01:00`

```text
=== Poll start: 2026-12-04T12:14:46+01:00 (max=300s, check=5s, log_interval=60s) ===
[2026-12-04T12:14:46+01:00] t+0s/300s: usb='Bus 001 Device 032: ID 18d1:d001 Google Inc. Nexus 4 (fastboot)' ping=ok ssh=closed telnet23=closed fastboot=none
[2026-12-04T12:15:50+01:00] t+60s/300s: usb='Bus 001 Device 032: ID 18d1:d001 Google Inc. Nexus 4 (fastboot)' ping=ok ssh=closed telnet23=closed fastboot=none
[2026-12-04T12:16:54+01:00] t+120s/300s: usb='Bus 001 Device 032: ID 18d1:d001 Google Inc. Nexus 4 (fastboot)' ping=ok ssh=closed telnet23=closed fastboot=none
[2026-12-04T12:17:58+01:00] t+180s/300s: usb='Bus 001 Device 032: ID 18d1:d001 Google Inc. Nexus 4 (fastboot)' ping=ok ssh=closed telnet23=closed fastboot=none
[2026-12-04T12:19:01+01:00] t+240s/300s: usb='Bus 001 Device 032: ID 18d1:d001 Google Inc. Nexus 4 (fastboot)' ping=ok ssh=closed telnet23=closed fastboot=none
[2026-12-04T12:20:05+01:00] EVENT=TIMEOUT after 300s
```

- `cand14-rollback.service`: `inactive`
- USB device `001/032` (`18d1:d001`) remained stable with zero USB disconnect/reset across the entire window.
- Repo overlay (`Documentation/gs101/rootfs/`) remains untouched until boot verification completes.

---

## 2. Second Bounded Poll + One-Shot Fastboot Watcher (`12:27:20` – `12:32:40 CET`)

- **Script**: `/home/gregor/phone-second-life-data/mb010/flash-scripts/watcher-issue15-20261204.sh`
- **Log**: `/home/gregor/phone-second-life-data/mb010/flash-scripts/watcher-issue15-20261204.log`
- **Hard Cap**: `300 s` (`5 s` probe cadence for `fastboot devices`, `172.16.42.1:22`, `172.16.42.1:23`, `/dev/ttyACM*`, and ICMP; `60 s` summary log interval; one-shot SHA256- and identity-gated `flash-cand28-debug-shell.sh` trigger on `fastboot` detection)
- **Window**: `2026-12-04T12:27:20+01:00` – `2026-12-04T12:32:40+01:00`

```text
=== Watcher start: 2026-12-04T12:27:20+01:00 (max=300s, check=5s, log_interval=60s) ===
[2026-12-04T12:27:20+01:00] t+0s/300s: usb='Bus 001 Device 032: ID 18d1:d001 Google Inc. Nexus 4 (fastboot)' ping=ok ssh=closed telnet23=closed ttyACM=none fastboot=none
[2026-12-04T12:28:24+01:00] t+60s/300s: usb='Bus 001 Device 032: ID 18d1:d001 Google Inc. Nexus 4 (fastboot)' ping=ok ssh=closed telnet23=closed ttyACM=none fastboot=none
[2026-12-04T12:29:28+01:00] t+120s/300s: usb='Bus 001 Device 032: ID 18d1:d001 Google Inc. Nexus 4 (fastboot)' ping=ok ssh=closed telnet23=closed ttyACM=none fastboot=none
[2026-12-04T12:30:32+01:00] t+180s/300s: usb='Bus 001 Device 032: ID 18d1:d001 Google Inc. Nexus 4 (fastboot)' ping=ok ssh=closed telnet23=closed ttyACM=none fastboot=none
[2026-12-04T12:31:36+01:00] t+240s/300s: usb='Bus 001 Device 032: ID 18d1:d001 Google Inc. Nexus 4 (fastboot)' ping=ok ssh=closed telnet23=closed ttyACM=none fastboot=none
[2026-12-04T12:32:40+01:00] EVENT=TIMEOUT after 300s
```

Watcher exited cleanly at the `300 s` cap with zero flash attempted (`PACKAGE_BLOCKED`).

---

## 3. Ready-to-Run Next Steps on Operator Unblock

1. **Path (a) — Press `Volume-Up` on the Pixel 6 Pro**:
   - Advances past the `cand26-debug-shell` `check_filesystem` keywait into the already-patched `/sysroot` boot (`gs101-wifi-load.service`, normalized permissions, `sec_touch.ko` removed, cleaned `90-mb010-selfreset.conf`).
   - Verify SSH `user@172.16.42.1`, `systemd-udev-settle`, `gs101-wifi-load`, `wlan0`, `hci0`, Phosh/`fb0`, and observe `>= 30 min` (target `60 min`) uptime before mirroring verified changes into `Documentation/gs101/rootfs/`.
2. **Path (b) — Hold `Power + Volume-Down` to enter Fastboot (`18d1:4ee0`)**:
   - Run the guarded script prepared offline in [cand28-debug-shell-prep-20261204.md](cand28-debug-shell-prep-20261204.md):
     ```bash
     ./Documentation/gs101/tests/flash-cand28-debug-shell.sh --check
     ./Documentation/gs101/tests/flash-cand28-debug-shell.sh
     ```
   - Flashes **only** `boot_a` (`4c172f54...`) and `vendor_boot_a` (`0b7a2ea6...`), enforces `product=raven` and `serialno` SHA256 gates, logs before/after `getvar`, runs zero `set_active` / `erase`, and prevents the `pmos_continue_boot` `fsck` keywait on future debug-shell sessions.
