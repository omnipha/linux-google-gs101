# Candidate 26 Debug-Shell Recovery Runbook (Owner Fastboot Window — STEER 87)

**Date**: 2026-11-30  
**Target Hardware**: Google Pixel 6 Pro (`raven`, Google Tensor GS101 SoC)  
**Host Controller**: USB CDC-NCM (`172.16.42.2/24` -> device `172.16.42.1`) / USB CDC-ACM (`/dev/ttyACM0`)  
**Guarded Flash Script**: [`Documentation/gs101/tests/flash-cand26-debug-shell.sh`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/flash-cand26-debug-shell.sh)  
**Armed Supervisor Watcher**: `steer86-debug-shell-watch.service` (polls fastboot every 20s, max 8h)  
**Companion Triage Reference**: [`cand26-debug-session-triage.md`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue10-image/cand26-debug-session-triage.md)  
**Prior Offline Triage**: [`cand26-initramfs-hang-triage.md`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue10-image/cand26-initramfs-hang-triage.md)

---

## 1. Operational Context & Empirical Justification

1. **Why `cand14 + cand18` rollback failed (19:03:52–19:04:00 CET):**  
   During the owner's previous fastboot window, the armed `steer84` watcher flashed `cand14-boot-rollback.img` + `cand18-vendor_boot-rollback.img` (`OKAY`, rebooted cleanly; host log `/tmp/opencode/gs101/steer84-recover-watch.log`). Post-reboot state remained identical: USB CDC-NCM `18d1:d001` enumerated, host acquired `172.16.42.2`, ICMP Echo to `172.16.42.1` passed, and **TCP/22 remained unreachable**. This empirically confirmed STEER 85 Rank #1: `cand14` (`#14`) shares the `0x4c0` (1216 B) `struct module` ABI and netfilter core symbols, so rolling back the kernel/DTB still loads the STEER 83 `nf_tables.ko` modules and hits the same persistent rootfs blocker.
2. **Why `cand26-debug-shell` is the single authorized recovery flash:**  
   `cand26-debug-shell` uses the exact `cand26` kernel `#17` (`4c172f54...`), exact DTB (`324d4fde...`), and exact `vendor_ramdisk00` (`e8198d3b...`), adding only `pmos.debug-shell` to `vendor_cmdline`. It pauses boot inside `pmOS-rd` **before** `mount_root_partition`, `switch_root`, `systemd`, and `nftables.service`, exposing root access over TCP/23 (`telnetd`) and USB CDC-ACM (`/dev/ttyACM0`), mounting `/sys/fs/pstore` (`ramoops@fd3ff000`), and supporting `pmos_continue_boot` straight into full userspace in the same boot.

---

## 2. Explicit Safety Invariants (Non-Negotiable)

> [!CAUTION]
> - **Partitions Written**: **ONLY `boot_a` and `vendor_boot_a`** (with `fastboot set_active a`). **NEVER** touch `bootloader`, `modem`, `efs`, `persist`, `vbmeta`, AVB, `super`, or lock/relock the bootloader.
> - **Single Flash Owner**: `steer86-debug-shell-watch.service` owns the fastboot flash during automated monitoring. **Do NOT invoke `fastboot`, `adb`, or `flash-cand26-debug-shell.sh` manually while the watcher is active**, and **do NOT restart `gs101-rollback-watch` or `cand14-rollback.service`**.
> - **SHA256 Pre-Gates Mandatory**: Zero fastboot I/O may occur if any target or rollback SHA256 check fails.
> - **Bounded Timeouts & Loops**: Every network, SSH, telnet, or serial command MUST enforce a timeout `<= 30s`. Every poll loop MUST have a strict upper bound (max 3 min for debug shell; max 5 min for post-containment SSH).
> - **Minimal Reversible Rootfs Containment Only**: Inside the debug shell, do **NOT** modify anything until root cause is confirmed with captured evidence. Only modify paths under `/sysroot/etc` (or `/sysroot/lib/modules/7.3.0-rc6-gs101/kernel/net/{,ipv4/,ipv6/}netfilter/` as fallback). **NEVER delete files** — move/rename into `/sysroot/root/debug-backup-<TS>/` and record `sha256sum` + symlink targets beforehand.
> - **Honest Verification Hierarchy**: **Flash != Boot != SSH != Visible Display**. A registered `/dev/fb0` or `simpledrm` node (or `cat /sys/class/graphics/fb0/...` sysfs probe) is **NOT** proof of a visible display.
> - **Public Repository Hygiene**: NEVER record or commit hardware serial numbers, private keys, Wi-Fi PSKs (`MINDSTORMS.nmconnection`), `/etc/shadow` hashes, or proprietary firmware blobs.

---

## 3. Pre-Checks (Offline, Before Owner Fastboot Window)

Verify watcher exclusivity, artifact integrity, and dry-run gates with zero device I/O:

```bash
# 3.1 Confirm only steer86 watcher is armed (gs101-rollback-watch & cand14-rollback stopped; gs101-wlan-watch stays)
systemctl --user status steer86-debug-shell-watch.service --no-pager
systemctl --user is-active gs101-rollback-watch.service cand14-rollback.service 2>&1 || true

# 3.2 Verify SHA256 checksums of cand26-debug-shell images
(cd /home/gregor/phone-second-life-data/mb010/cand-images/cand26-debug-shell && sha256sum -c SHA256SUMS)

# 3.3 Verify rollback reference artifacts exist and match expected hashes
sha256sum \
  /home/gregor/phone-second-life-data/mb010/cand-images/cand14-boot-rollback.img \
  /home/gregor/phone-second-life-data/mb010/cand-images/cand18-vendor_boot-rollback.img

# 3.4 Run guarded flash script in strictly offline --check mode (zero device I/O)
bash Documentation/gs101/tests/flash-cand26-debug-shell.sh --check
```

### Verified Artifact SHA256 Table

| Role | Partition | File Path | Verified SHA256 |
| :--- | :--- | :--- | :--- |
| **Target (active recovery)** | `boot_a` | `/home/gregor/phone-second-life-data/mb010/cand-images/cand26-debug-shell/boot.img` | `4c172f54ef5280c3bd63337613fd909f6695ab1d2c777f9913e658f05ca3fcf9` |
| **Target (active recovery)** | `vendor_boot_a` | `/home/gregor/phone-second-life-data/mb010/cand-images/cand26-debug-shell/vendor_boot.img` | `c0fca4c2ca3df4059c1f864387979222850dbbcb9037ed810f0768e097dc2996` |
| **Rollback reference** | `boot_a` | `/home/gregor/phone-second-life-data/mb010/cand-images/cand14-boot-rollback.img` | `84323d06a8df3b2cdcc9e05ccba802951e123d4cf2bc28ba781358f69020de36` |
| **Rollback reference** | `vendor_boot_a` | `/home/gregor/phone-second-life-data/mb010/cand-images/cand18-vendor_boot-rollback.img` | `8a6840fbbc2035862a46123f5b25539d1085903a16d38a8904bb2966142ac818` |
| **Post-recovery restore** *(after SSH verified)* | `vendor_boot_a` | `/home/gregor/phone-second-life-data/mb010/cand-images/cand26-vendor_boot.img` | `1d3f3a7e2fa2759d656651673b2ea0c84d0f92c53ff9d3a2e4766d19f0424c9d` |

---

## 4. Single Flash Sequence (Owner Physical `Power + VolDown` Window)

1. **Owner enters fastboot mode** via physical `Power + VolDown` key hold while connected to the host over USB.
2. **Automated execution by `steer86-debug-shell-watch.service`:**  
   Within <= 20s, the watcher detects `18d1:4ee0` and runs [`Documentation/gs101/tests/flash-cand26-debug-shell.sh`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/flash-cand26-debug-shell.sh), which validates all 4 SHA256 gates, checks that `cand14-rollback.service` is inactive, and executes the exact single-shot sequence:
   ```bash
   fastboot set_active a
   fastboot flash boot_a /home/gregor/phone-second-life-data/mb010/cand-images/cand26-debug-shell/boot.img
   fastboot flash vendor_boot_a /home/gregor/phone-second-life-data/mb010/cand-images/cand26-debug-shell/vendor_boot.img
   fastboot reboot
   ```
   It then performs a 60s TCP/23 availability check against `172.16.42.1:23` and records outcomes to:
   - Result JSON: `/tmp/opencode/gs101/steer86-debug-shell-result.json`
   - Watcher log: `/tmp/opencode/gs101/steer86-debug-shell-watch.log`
   - Per-run flash logs: `/home/gregor/phone-second-life-data/mb010/flash-scripts/flash-cand26-debug-shell-<TS>.{log,json}`
3. **Manual fallback ONLY if watcher is stopped by supervisor:**  
   Only if `steer86-debug-shell-watch.service` is explicitly stopped first, the operator may run:
   ```bash
   bash Documentation/gs101/tests/flash-cand26-debug-shell.sh
   ```
   Never run retry loops if a flash step fails.

---

## 5. Post-Flash Debug-Shell Connection Paths (Bounded Wait: Max 3 min)

After the watcher completes `fastboot reboot`, wait in a bounded loop (**max 3 minutes = 12 iterations × 15s**, every probe timeout `<= 5s`) for either TCP/23 or `/dev/ttyACM0`:

```bash
# 5.1 Bounded wait for debug shell (max 3 min, 15s interval)
for i in $(seq 1 12); do
  date -Iseconds
  if timeout 5 nc -z -w 3 172.16.42.1 23 2>/dev/null; then
    echo "READY: TCP/23 reachable at 172.16.42.1:23"
    break
  fi
  if [ -e /dev/ttyACM0 ]; then
    echo "READY: USB CDC-ACM /dev/ttyACM0 present"
    break
  fi
  sleep 15
done
```

### Access Methods
- **Primary (USB CDC-NCM Telnet, root login shell):**
  ```bash
  # Interactive
  telnet 172.16.42.1 23
  # Scripted bounded read/command (timeout <= 30s) via python3/nc/expect
  ```
  `telnetd` invokes `/sbin/pmos_getty` -> `/bin/sh -l`, which sources `/etc/profile` -> `. /init_functions.sh` automatically.
- **Secondary (USB CDC-ACM Serial, root login shell):**
  ```bash
  screen /dev/ttyACM0 115200
  ```
  Enabled automatically by `debug_shell()` (`setup_usb_acm_configfs` + `run_getty ttyGS0`) alongside NCM.

> [!WARNING]
> **Stop Condition**: If **neither** `172.16.42.1:23` **nor** `/dev/ttyACM0` appears within **3 minutes** of the watcher's flash reboot, capture `steer86-debug-shell-result.json`, `steer86-debug-shell-watch.log`, and `dmesg | tail -n 60`, and **STOP (`PACKAGE_BLOCKED`)**.

---

## 6. Root-Cause Confirmation Checklist (Read-Only, BEFORE Any Change)

Execute these read-only checks inside the initramfs debug shell and save timestamped outputs into the session evidence log **before modifying a single byte**:

```sh
# 6.1 Confirm initramfs environment, kernel, cmdline, and pstore/ramoops (16:36:43 reset cause)
date -Iseconds
uname -a
cat /proc/cmdline
cat /proc/mounts
ls -la /sys/fs/pstore/
for f in /sys/fs/pstore/*; do [ -f "$f" ] && echo "=== $f ===" && tail -n 80 "$f"; done

# 6.2 Attach subpartitions and check ext4 integrity read-only BEFORE rw mount
mount_subpartitions
blkid
ls -la /dev/loop0* 2>/dev/null || true
e2fsck -n /dev/loop0p2

# 6.3 Mount real rootfs at /sysroot and verify mount points
mount_root_partition
cat /proc/mounts | grep sysroot
chroot /sysroot findmnt 2>/dev/null || mount

# 6.4 Confirm Hypothesis #1 (rootfs nftables ruleset + enabled unit)
ls -la /sysroot/etc/systemd/system/multi-user.target.wants/ | grep -i -E 'nft|ssh|nat|unudhcpd'
ls -la /sysroot/etc/nftables* /sysroot/etc/nftables.d/ 2>/dev/null
cat /sysroot/etc/nftables.nft 2>/dev/null || true
for f in /sysroot/etc/nftables.d/*.nft; do [ -f "$f" ] && echo "=== $f ===" && cat "$f"; done
chroot /sysroot systemctl is-enabled nftables.service sshd.service gs101-nat.service 2>&1 || true

# 6.5 Inspect previous boot journals (16:26 / 16:37 / 19:04) for sshd + nftables + gs101-nat
ls -la /sysroot/var/log/journal/*/ 2>/dev/null || true
chroot /sysroot journalctl --list-boots --no-pager 2>&1 | tail -n 10
chroot /sysroot journalctl -b -1 -u nftables.service -u sshd.service -u gs101-nat.service --no-pager 2>&1 | tail -n 80
chroot /sysroot journalctl -b -1 -p err..emerg --no-pager 2>&1 | tail -n 40
```

> [!NOTE]
> Inside `pmos.debug-shell` (initramfs, pre-`switch_root`), live runtime checks like `nft list ruleset`, `iptables-save`, `systemctl status nftables`, and `ss -tlnp` reflect the **initramfs** kernel (where `nftables` has not run yet and only `telnetd:23` listens). Confirm the **rootfs configuration & prior boot logs** via `/sysroot` above first; then verify live `nft list ruleset`, `iptables-save`, `systemctl status nftables`, `ss -tlnp` (`:22` LISTEN), and `journalctl -b` immediately after `pmos_continue_boot` restores SSH.

### Quick Read-Only Falsification Checks (If Hypothesis #1 Is NOT Confirmed)

If `nftables.service` is NOT enabled OR `/sysroot/etc/nftables.nft` does NOT drop inbound TCP/22:

```sh
# Check sshd enablement, host keys, machine-id, rootfs /etc integrity, unudhcpd/gadget
ls -la /sysroot/etc/ssh/ /sysroot/etc/machine-id
cat /sysroot/etc/machine-id 2>/dev/null | wc -c
stat /sysroot/etc/passwd /sysroot/etc/shadow /sysroot/etc/fstab
ls -la /sysroot/etc/systemd/system/multi-user.target.wants/
cat /sysroot/etc/NetworkManager/conf.d/90-mb010.conf 2>/dev/null || true
dmesg | tail -n 60
```

> [!CAUTION]
> **NEVER** print `/sysroot/etc/shadow` contents or `/sysroot/etc/NetworkManager/system-connections/MINDSTORMS.nmconnection` contents.  
> **Stop Condition**: If Hypothesis #1 is **falsified**, **STOP rootfs surgery immediately**. Do NOT improvise deeper changes; leave `/sysroot` untouched (`umount /sysroot`), capture outputs, and end **`PACKAGE_BLOCKED`**.

---

## 7. Minimal Reversible Containment (Only If Hypothesis #1 Confirmed)

Once `/sysroot` evidence confirms that `nftables.service` loads a ruleset dropping inbound TCP/22 on `usb0`:

1. **Create timestamped backup directory on the real rootfs** (persists as `/root/debug-backup-<TS>/` after `switch_root`):
   ```sh
   TS="$(date +%Y%m%d-%H%M%S)"
   BK="/sysroot/root/debug-backup-${TS}"
   mkdir -p "$BK"
   ```
2. **Record cryptographic hashes and symlink targets BEFORE moving anything:**
   ```sh
   ls -la /sysroot/etc/systemd/system/multi-user.target.wants/nftables.service
   readlink /sysroot/etc/systemd/system/multi-user.target.wants/nftables.service > "$BK/nftables.service.symlink_target"
   sha256sum /sysroot/etc/nftables.nft /sysroot/usr/lib/systemd/system/nftables.service 2>/dev/null | tee "$BK/original.sha256"
   ```
3. **Apply minimal 1-file containment (move/rename only — ZERO deletions):**
   ```sh
   mv /sysroot/etc/systemd/system/multi-user.target.wants/nftables.service \
      "$BK/nftables.service.wants-symlink"
   # Verify symlink is gone from multi-user.target.wants and preserved in backup
   ls -la "$BK/"
   ls -la /sysroot/etc/systemd/system/multi-user.target.wants/ | grep -i nft || echo "nftables.service symlink removed from wants"
   ```
   - **Scope guarantee**: Touches ONLY `/sysroot/etc/systemd/system/multi-user.target.wants/nftables.service`. Leaves `/sysroot/etc/nftables.nft`, `/sysroot/etc/nftables.d/gs101-nat.nft`, `gs101-nat.service`, and `/sysroot/lib/modules/` intact.
   - **Exact rollback of containment** (once ruleset is fixed or to undo):
     ```sh
     mv /root/debug-backup-<TS>/nftables.service.wants-symlink \
        /etc/systemd/system/multi-user.target.wants/nftables.service
     ```

---

## 8. Clean Unmount & `pmos_continue_boot`

> [!IMPORTANT]
> **`umount /sysroot` is MANDATORY before `pmos_continue_boot`!**  
> Inspection of `vendor_ramdisk00` (`init_2nd.sh:52` -> `init_functions_2nd.sh:121`) proves that after `debug_shell()` exits, `init_2nd.sh` runs `resize_root_filesystem` -> `check_filesystem` (`e2fsck`) **before** `mount_root_partition`. Leaving `/sysroot` mounted read-write during `e2fsck` risks filesystem check failure or corruption.

```sh
# 8.1 Flush writes and cleanly unmount /sysroot (and any chroot bind mounts if used)
sync
umount /sysroot
mountpoint -q /sysroot && echo "ERROR: /sysroot STILL MOUNTED!" || echo "OK: /sysroot cleanly unmounted"

# 8.2 Continue normal initramfs -> switch_root -> systemd boot
pmos_continue_boot
```

`pmos_continue_boot` touches `/tmp/continue_boot` and terminates `telnetd:23`; the telnet session will close as PID 1 completes `e2fsck`, mounts `/sysroot`, and executes `switch_root /sysroot /sbin/init`.

---

## 9. Post-Containment Verification (Bounded Wait: Max 5 min)

### 9.1 Bounded SSH Wait (Host Side)

```bash
# Max 5 min = 20 iterations x 15s; BatchMode, ConnectTimeout=5
for i in $(seq 1 20); do
  date -Iseconds
  if timeout 15 ssh -o BatchMode=yes -o ConnectTimeout=5 -o StrictHostKeyChecking=yes \
       user@172.16.42.1 'echo SSH_OK' 2>/dev/null; then
    echo "PASS: SSH reachable at iteration $i"
    break
  fi
  sleep 15
done
```

> [!WARNING]
> **Stop Condition**: If SSH does **NOT** return within **5 minutes** of `pmos_continue_boot`, **STOP immediately**. Do not improvise deeper rootfs surgery; record host `dmesg`, ping, and TCP/22 probe results and end **`PACKAGE_BLOCKED`**.

### 9.2 Success Criteria Verification (SSH + Firewall + Listener + Display)

```bash
# 9.2.1 Core system, firewall, listener, and unit verification (timeout <= 30s each)
timeout 30 ssh -o BatchMode=yes -o ConnectTimeout=5 user@172.16.42.1 '
  echo "=== UPTIME & KERNEL ==="
  uptime
  uname -a
  cat /proc/version
  echo "=== FIREWALL (nft & iptables) ==="
  sudo nft list ruleset 2>&1 || true
  sudo iptables-save 2>&1 || true
  echo "=== TCP/22 LISTENER ==="
  ss -tlnp 2>&1 | grep -E "State|:22" || netstat -tlnp 2>&1 | grep ":22"
  echo "=== UNITS ==="
  systemctl status sshd.service nftables.service gs101-nat.service --no-pager 2>&1 || true
  echo "=== JOURNAL (current boot) ==="
  journalctl -b -u sshd.service -u nftables.service -u gs101-nat.service --no-pager 2>&1 | tail -n 60
  echo "=== BACKUP VERIFICATION ==="
  sudo ls -la /root/debug-backup-* 2>&1 || true
'
```

### 9.3 Mandatory Display Verification (Boot != Visible Display)

> [!IMPORTANT]
> Checking `/sys/class/graphics/fb0/*` or seeing `simpledrm` registered in `dmesg` is **NOT** sufficient proof of a visible display. Report only what is empirically proven:

```bash
# 9.3.1 Userspace compositor & framebuffer telemetry (necessary, NOT sufficient alone)
timeout 30 ssh -o BatchMode=yes -o ConnectTimeout=5 user@172.16.42.1 '
  systemctl status phosh.service --no-pager 2>&1 | head -n 20
  pgrep -a -E "phosh|phoc" || echo "NO_COMPOSITOR"
  ls -la /sys/class/graphics/fb0 /dev/dri/card* 2>&1 || true
  cat /sys/class/backlight/*/brightness /sys/class/backlight/*/max_brightness 2>&1 || true
'
```
- **Required for full visual-display PASS**: `phosh`/`phoc` active + non-blank Wayland `grim` screenshot capture **AND** operator physical visual confirmation that the Pixel 6 Pro AMOLED screen renders visibly. Without physical visual confirmation, report compositor/capture status truthfully and mark visual AMOLED output as `UNCONFIRMED_PHYSICALLY`.

---

## 10. Post-Recovery Follow-Up & Rollback References

1. **Permanent `nftables` fix (separate step after containment SSH verified):**  
   Once SSH is stable, audit `/etc/nftables.nft` and add an explicit accept rule for USB gadget SSH (`iifname "usb0" tcp dport 22 accept`, plus `iifname "usb0" accept` if appropriate per postmarketOS `postmarketos-config-nftables` policy), validate with `nft -c -f /etc/nftables.nft`, restore `nftables.service` from `/root/debug-backup-<TS>/`, and verify across a warm reboot.
2. **Remove `pmos.debug-shell` from `vendor_boot_a` (only after rootfs fix is reboot-verified):**  
   Restore stock `cand26-vendor_boot.img` (`1d3f3a7e2fa2759d656651673b2ea0c84d0f92c53ff9d3a2e4766d19f0424c9d`) so normal boots do not pause in initramfs debug shell.
3. **Kernel/DTB Rollback Reference (`cand14` + `cand18` — kernel/DTB fallback ONLY):**
   ```bash
   # NOTE: Already empirically shown at 19:03:52 NOT to bypass a rootfs nftables lockout
   # (cand14 shares 0x4c0 module ABI and loads nf_tables.ko). Use ONLY to revert kernel/DTB.
   fastboot set_active a
   fastboot flash boot_a /home/gregor/phone-second-life-data/mb010/cand-images/cand14-boot-rollback.img
   # SHA256: 84323d06a8df3b2cdcc9e05ccba802951e123d4cf2bc28ba781358f69020de36
   fastboot flash vendor_boot_a /home/gregor/phone-second-life-data/mb010/cand-images/cand18-vendor_boot-rollback.img
   # SHA256: 8a6840fbbc2035862a46123f5b25539d1085903a16d38a8904bb2966142ac818
   fastboot reboot
   ```
