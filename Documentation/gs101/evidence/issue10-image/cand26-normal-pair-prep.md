# Candidate 26 Normal-Pair Switch Preparation & Armed Watcher Evidence (STEER 89)

**Date**: 2026-11-30  
**Target Hardware**: Google Pixel 6 Pro (`raven`, Google Tensor GS101 SoC)  
**Status**: `PACKAGE_WAITING_FOR_FASTBOOT` (SHA256 gates verified, guarded flash script adapted, bounded 8h host-side watcher armed; awaiting owner physical `Power + VolDown` fastboot entry)  
**Flash Script**: [`Documentation/gs101/tests/flash-cand26.sh`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/flash-cand26.sh)  
**Prior Evidence**: [`cand26-debug-session-findings.md`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue10-image/cand26-debug-session-findings.md) (commit `7a0bd0919`)

---

## 1. Honest Verification Hierarchy (Flash != Boot != Visible Display)

- **Normal-Pair Flash Status**: **NOT YET EXECUTED** (`WAITING_FOR_FASTBOOT` — device currently remains booted on the `19:43` `cand26-debug-shell` pair; owner physical fastboot entry is required and SSH auto-reboot into bootloader is intentionally disabled).
- **Normal-Pair Boot / SSH Status**: **PENDING** (current live boot at `20:39:23 CET` still has `pmos.debug-shell` in `/proc/cmdline`).
- **Normal-Pair Visible Display Status**: **PENDING** (will be verified after normal-pair flash + reboot by capturing a Wayland `grim` screenshot, copying it to the host via `scp`, and opening/inspecting the rendered image — a registered `/dev/fb0` framebuffer device alone is NOT proof).

---

## 2. Verified Artifact SHA256 Table

| Role | Partition | File Path | Verified SHA256 |
| :--- | :--- | :--- | :--- |
| **Target (normal pair)** | `boot_a` | `/home/gregor/phone-second-life-data/mb010/cand-images/cand26/boot.img` | `4c172f54ef5280c3bd63337613fd909f6695ab1d2c777f9913e658f05ca3fcf9` |
| **Target (normal pair)** | `vendor_boot_a` | `/home/gregor/phone-second-life-data/mb010/cand-images/cand26/vendor_boot.img` | `1d3f3a7e2fa2759d656651673b2ea0c84d0f92c53ff9d3a2e4766d19f0424c9d` |
| **Rollback reference** | `boot_a` | `/home/gregor/phone-second-life-data/mb010/cand-images/cand14-boot-rollback.img` | `84323d06a8df3b2cdcc9e05ccba802951e123d4cf2bc28ba781358f69020de36` |
| **Rollback reference** | `vendor_boot_a` | `/home/gregor/phone-second-life-data/mb010/cand-images/cand18-vendor_boot-rollback.img` | `8a6840fbbc2035862a46123f5b25539d1085903a16d38a8904bb2966142ac818` |

*Note*: `cand26/boot.img` (`4c172f54...`) is bit-for-bit identical to `cand26-boot.img` and `cand26-debug-shell/boot.img`; `cand26/vendor_boot.img` (`1d3f3a7e...`) removes `pmos.debug-shell` from `vendor_cmdline` (replacing debug variant `c0fca4c2...`).

---

## 3. Flash Script Adaptation & Offline `--check` Verification

[`Documentation/gs101/tests/flash-cand26.sh`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/flash-cand26.sh) was updated to enforce STEER 89 invariants:
- Defaults to `cand26/boot.img` and `cand26/vendor_boot.img` with strict 4-way SHA256 pre-flash gates.
- Removed automatic `ssh ... sudo reboot bootloader` so the script **never** reboots the device into fastboot without owner physical action.
- Single-shot fastboot poll bounded to max `60s` (`timeout 10 fastboot devices`), writing ONLY `set_active a` + `flash boot_a` + `flash vendor_boot_a` (or `boot_a` only when invoked with `--boot-only`) + `reboot`. Zero writes to `bootloader`, `vbmeta`, `AVB`, `modem`, `efs`, `persist`, or `super`; no relock.
- Active concurrency guards refuse live fastboot I/O if `cand14-rollback.service` or `gs101-vendor-normal-watch.service` is active.
- Post-reboot SSH wait bounded to max `600s` (`40 × 15s`, `BatchMode=yes`, `ConnectTimeout=5`).

Both offline gate checks passed at `2026-11-30T20:40:15+01:00` with zero device I/O:
- `bash Documentation/gs101/tests/flash-cand26.sh --check` -> `rc=0` (`gates_and_sequence_verified`)
- `bash Documentation/gs101/tests/flash-cand26.sh --check --boot-only` -> `rc=0` (`gates_and_sequence_verified`)

---

## 4. Armed Host-Side Watcher & Foreign Watcher Coordination

- **Systemd user unit**: `steer89-normal-pair-watch.service` (started `2026-11-30T20:41:04+01:00`, hard deadline `8h` = `28800s`, until `2026-12-01T04:41:05+01:00`).
- **Script**: `/tmp/opencode/gs101/steer89-normal-pair-watch.sh`
- **Log**: `/tmp/opencode/gs101/steer89-normal-pair-watch.log`
- **Result JSON**: `/tmp/opencode/gs101/steer89-normal-pair-result.json` (`{"status":"armed_waiting_for_fastboot","at":"2026-11-30T20:41:05+01:00","deadline_secs":28800,...}`)
- **Foreign watcher safety**: `gs101-vendor-normal-watch.service` (`/tmp/opencode/gs101/flash-vendor-normal-watch.sh`, active since `20:20:31 CET`, ends `~21:20:32 CET`) was **NOT** stopped or killed. `steer89-normal-pair-watch.service` defers USB fastboot polling while `gs101-vendor-normal-watch.service` is active so two processes never contend on fastboot; once it exits, `steer89-normal-pair-watch.service` inspects `/tmp/opencode/gs101/evidence/flash-vendor-normal-*.log`:
  - If `gs101-vendor-normal-watch.service` already flashed `vendor_boot_a` (`1d3f3a7e...`, `OKAY`, `geflasht+reboot`), our watcher flashes only `boot_a` (`--boot-only`) if fastboot is present, or proceeds straight to bounded 10-minute post-reboot SSH + health + `grim` verification (since `boot_a` already holds `4c172f54...`).
  - If `gs101-vendor-normal-watch.service` exits on timeout without flashing, our watcher polls single-shot for fastboot (`15s` interval up to `8h`), flashes the full normal pair (`boot_a` + `vendor_boot_a`) via `flash-cand26.sh`, and runs full post-reboot verification including `grim` screenshot capture (`/tmp/opencode/gs101/steer89-postflash-grim.png`).

---

## 5. Pre-Flash Live Baseline Verified (`2026-11-30T20:39:23+01:00`)

Confirmed read-only over SSH (`user@172.16.42.1`) before arming the watcher:
- **Kernel / Uptime**: `Linux mb010 7.3.0-rc6-gs101 #17 SMP PREEMPT Sat Nov 28 06:45:21 CET 2026 aarch64`, `up 30 min`.
- **`/proc/cmdline`**: still contains `pmos.debug-shell` (confirming debug-shell `vendor_boot_a` is still active).
- **Systemd health**: `systemctl --failed` = `0 loaded units`; `nftables.service` = `inactive`; `gs101-nat.service`, `sshd.service`, `touchmon.service`, `unudhcpd@usb0.service`, `wpa_supplicant.service` = all `active`.
- **Firewall (`nft list ruleset`)**: only `table inet gs101_nat` (`postrouting` + `forward`, `policy accept`).
- **Userspace / Input / Wi-Fi**: `seatd`, `phoc`, `phosh` running, `/run/user/10000/wayland-0` present, `/dev/input/event1` = `s6sy761`, `wlan0` connected.
