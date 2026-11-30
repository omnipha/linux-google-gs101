# Candidate 26 Debug-Shell Session Findings & Recovery Verification (STEER 88)

**Date**: 2026-11-30  
**Target Hardware**: Google Pixel 6 Pro (`raven`, Google Tensor GS101 SoC)  
**Booted Kernel**: `7.3.0-rc6-gs101 #17 SMP PREEMPT Sat Nov 28 06:45:21 CET 2026 aarch64` (`cand26-debug-shell`)  
**Flash Evidence**: `/tmp/opencode/gs101/steer86-debug-shell-watch.log`, `/tmp/opencode/gs101/steer86-debug-shell-result.json` (`status: flash_executed`, `rc: 0`, `2026-11-30T19:43:39+01:00`)  
**Companion Documents**:
- [`cand26-debug-shell-recovery-runbook.md`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue10-image/cand26-debug-shell-recovery-runbook.md)
- [`cand26-debug-session-triage.md`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue10-image/cand26-debug-session-triage.md)
- [`nft-next-deploy-20261130.md`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue10-image/nft-next-deploy-20261130.md)

---

## 1. Executive Summary & Root-Cause Verdict

- **Confirmed Root Cause (H1 — refined to `nftables.service` in `sysinit.target.wants`)**:
  `nftables.service` was enabled under **`/etc/systemd/system/sysinit.target.wants/nftables.service`** (not `multi-user.target.wants/`, where earlier quick checks looked), pointing to `/usr/lib/systemd/system/nftables.service` (`WantedBy=sysinit.target`). Its `ExecStart` runs `/usr/sbin/nft 'flush ruleset; include "/etc/nftables.nft"'`, which installs `table inet filter { chain input { type filter hook input priority 0; policy drop; ... } }` allowing `lo`, `established/related`, ICMPv4 (`echo-request`, etc.), ICMPv6, and DHCPv6 — **with zero accept rule for inbound TCP/22 or `iifname "usb0"`**.
- **Exact Causality Chain**:
  1. `nftables.service` was enabled at `2026-11-30 11:00 UTC` (`12:00 CET`).
  2. On every boot **before** STEER 83 (verified in `journalctl -b -4` at `13:56:25 CET`), `nftables.service` **failed** (`Error: Could not process rule: Not supported`, exit status `1/FAILURE`) because the legacy Nov 23 `.ko.zst` netfilter modules had the mismatched `0x500` `struct module` ABI. That accidental failure left no `input` drop chain active, so SSH worked.
  3. At `15:52 CET` (STEER 83), 41 working `0x4c0` uncompressed `.ko` netfilter modules were deployed to `/lib/modules/7.3.0-rc6-gs101/kernel/net/{,ipv4/,ipv6/}netfilter/`.
  4. On the very next boot (`16:26:27 CET`, `boot -3`) and every subsequent boot (`16:37:12 CET` `boot -2`, and `19:04:20 CET` `boot -1` after the `cand14 + cand18` rollback), `nftables.service` **succeeded for the first time** (`Finished nftables static rule set`), immediately enforcing `input policy drop`. `sshd.service` started and listened on `0.0.0.0:22` / `:::22` in all three boots, ICMP Echo continued passing due to the explicit ICMPv4 accept rule, `unudhcpd` continued leasing `172.16.42.2` over raw `AF_PACKET` sockets, and all inbound TCP/22 SYNs were silently dropped.
  5. `gs101-nat.service` itself does **not** drop TCP/22: `/etc/nftables.d/gs101-nat.nft` only creates `table inet gs101_nat` with `postrouting` (`policy accept`) and `forward` (`policy accept`), and `/etc/iptables/rules.v4` uses `INPUT ACCEPT`.
- **Containment Applied & End-to-End Result**:
  - Minimal 1-symlink reversible containment moved `/sysroot/etc/systemd/system/sysinit.target.wants/nftables.service` to `/root/debug-backup-20261130-190141/nftables.service.wants-symlink` (zero deletions; `gs101-nat.service`, `/etc/nftables.nft`, and all 41 `.ko` modules preserved).
  - After clean `/sysroot` unmount and `pmos_continue_boot` (`20:03:00 CET`), **SSH (`user@172.16.42.1`) returned immediately** (`20:03:21 CET`), `sshd.pam` is listening on `0.0.0.0:22` and `:::22`, `nftables.service` is `disabled / inactive (dead)`, and `gs101-nat.service` is `active (exited)` with `table inet gs101_nat` loaded cleanly.
  - **Display Status**: Registered framebuffer (`/dev/fb0`, `simpledrmdrmfb`, `1440x3120`), DRM nodes (`card0` `simple-framebuffer`, `card1` `panfrost`), and compositor processes (`seatd`, `phoc`, `phosh`, `/run/user/10000/wayland-0`) are present, with `/sys/class/backlight/` empty. **A registered framebuffer or running compositor is NOT proof of a visible display**; physical AMOLED visual output is **not verified** (`UNCONFIRMED_PHYSICALLY`).

---

## 2. Timestamped Evidence Captured

### 2.1 Pre-Session Flash Baseline (Read-Only Verification)

- Watcher log `/tmp/opencode/gs101/steer86-debug-shell-watch.log` & result `/tmp/opencode/gs101/steer86-debug-shell-result.json`:
  - `2026-11-30T19:43:17+01:00` – `2026-11-30T19:43:39+01:00`: Verified SHA256 gates passed (`boot.img` `4c172f54...`, `vendor_boot.img` `c0fca4c2...`), `fastboot set_active a`, `fastboot flash boot_a`, `fastboot flash vendor_boot_a`, `fastboot reboot` — all `OKAY`, `rc: 0`.
  - Post-flash 60s check confirmed `172.16.42.1:23` reachable.

### 2.2 Initramfs Debug-Shell Read-Only Capture (`172.16.42.1:23`, `2026-11-30T18:59:14Z` – `19:02:55Z`)

All commands were executed via a bounded-timeout (`<= 25s`) TCP/23 helper script. Device initramfs clock ran in UTC (`+00:00`), corresponding to `19:59:14` – `20:02:55 CET`.

#### A. Environment, Kernel, Command Line, and Mounts (`2026-11-30T18:59:14Z` – `18:59:30Z`)
- `uname -a`: `Linux (none) 7.3.0-rc6-gs101 #17 SMP PREEMPT Sat Nov 28 06:45:21 CET 2026 aarch64 Linux`
- `id`: `uid=0 gid=0`
- `/proc/cmdline`: contains `pmos.debug-shell`, `pmos_boot_uuid=dcca49fa-fc71-498e-9f4f-09f2b80edaf1`, `pmos_root_uuid=0bcaadf4-9a11-4422-9a03-e297f1e97aaf`, `exynos_drm.panel_name=samsung-s6e3hc3`.
- `/proc/mounts`: `/dev/loop1p2 /sysroot ext4 rw,relatime 0 0` (backed by `/dev/loop1 -> /dev/sda27`, `LABEL="pmOS_root"`), `none /sys/fs/pstore pstore rw,relatime 0 0`.
- `/sys/fs/pstore/`: empty (`total 0`, no panic/oops artifacts).

#### B. Systemd Units, Firewall Rules, `modules-load.d`, and `sysctl.d` (`2026-11-30T19:00:30Z` – `19:01:01Z`)
- `/sysroot/etc/systemd/system/multi-user.target.wants/`:
  - Contains `NetworkManager.service`, `apk-inhibit.path`, `gs101-nat.service`, `machines.target`, `remote-*.target`, `resolv-conf-stub-link.service`, `rtkit-daemon.service`, `seatd.service`, `sshd.service`, `systemd-oomd.service`, `touchmon.service`, `unudhcpd@usb0.service`, `wlan0-up.service`, `wpa_supplicant.service`.
  - Does **not** contain `nftables.service`.
- **`/sysroot/etc/systemd/system/sysinit.target.wants/`**:
  - **Smoking gun**: `lrwxrwxrwx 1 0 0 40 Nov 30 11:00 nftables.service -> /usr/lib/systemd/system/nftables.service`
- `/sysroot/usr/lib/systemd/system/nftables.service`:
  - `Wants=network-pre.target`, `Before=network-pre.target shutdown.target`, `ConditionPathExists=/etc/nftables.nft`
  - `ExecStart=/usr/sbin/nft 'flush ruleset; include "/etc/nftables.nft"'`
  - `[Install] WantedBy=sysinit.target`
- `/sysroot/etc/nftables.nft` (`2348` bytes, SHA256 `1a1fac08dfba46f2754fb7de4258fd9f3d68b1e131419bc79d25746bf9aec62c`):
  - Runs `flush ruleset`.
  - Defines `table inet filter` with `chain input { type filter hook input priority 0; policy drop; }` accepting ONLY: `iifname lo`, `ct state { established, related }`, `tcp dport 113 reject with tcp reset`, ICMPv4 (`echo-reply`, `destination-unreachable`, `echo-request`, `time-exceeded`, `parameter-problem`), ICMPv6 basic/SLAAC/MLD, and link-local DHCPv6 replies.
  - **Contains NO rule allowing `tcp dport 22` or `iifname "usb0"`.**
  - Includes `/var/lib/nftables/*.nft` (directory empty) and `/etc/nftables.d/*.nft`.
- `/sysroot/etc/nftables.d/gs101-nat.nft` (`659` bytes, SHA256 `6ba458c4f1284a40e189bb46e9723d243c51da59b6c30da553bce63b95e66618`):
  - Defines `table inet gs101_nat` with `chain postrouting` (`policy accept`, masquerade `172.16.42.0/24`) and `chain forward` (`policy accept`, allow established/related and `172.16.42.0/24`). **Does not hook `input`.**
- `/sysroot/etc/systemd/system/gs101-nat.service` (`552` bytes, SHA256 `119b2cf4b2b468c07ddd9aa395268d74e64642330f6c2d7ddb8a5d57a3f62de4`):
  - `Type=oneshot`, `RemainAfterExit=yes`, `WantedBy=multi-user.target`.
  - `ExecStart`: sets `net.ipv4.ip_forward=1`, then loads `/etc/nftables.d/gs101-nat.nft` via `nft -f` (fallback `/etc/iptables/rules.v4`).
- `/etc/iptables/rules.v4` (`438` bytes, SHA256 `7713ac5449679e1f98f623a3d420fb994764a56f8516127b2df48824caf67a7a`, verified post-boot): `*nat` `POSTROUTING MASQUERADE` for `172.16.42.0/24`; `*filter` policies `INPUT ACCEPT`, `FORWARD ACCEPT`, `OUTPUT ACCEPT`.
- `/sysroot/etc/modules-load.d/`: `bluetooth.conf` (`hci_uart`), `gs101-gpu.conf` (`gpu-sched`, `panfrost`), `gs101-touch.conf` (`s6sy761_core`, `s6sy761_spi`), `gs101-wifi.conf` (`pci_exynos`, `cfg80211`, `bcmdhd`).
- `/sysroot/etc/sysctl.d/`: `90-mb010-selfreset.conf` (`kernel.panic=8`, `panic_on_rcu_stall=1`, `softlockup_panic=1`, `hung_task_panic=1`, `hung_task_timeout_secs=30`, `panic_on_oops=1`) and `99-gs101-nat.conf` (`net.ipv4.ip_forward = 1`).
- No `ufw` or `firewalld` configs/units exist.

#### C. `sshd` Configuration & User Login Capability (`2026-11-30T19:01:01Z`)
- Unit: `/sysroot/usr/lib/systemd/system/sshd.service` (`ExecStart=/usr/sbin/sshd.pam -D`, `Wants=sshdgenkeys.service`, `After=sshdgenkeys.service network.target`, enabled in `multi-user.target.wants/sshd.service`).
- Host keys in `/sysroot/etc/ssh/`: `ecdsa`, `ed25519`, `mldsa44_ed25519`, `rsa` all present with mode `0600` (`root:root`).
- Active `sshd_config` + `sshd_config.d/` directives:
  - Default `Port` (22) and default `ListenAddress` (all interfaces).
  - `AuthorizedKeysFile .ssh/authorized_keys`, `AllowTcpForwarding no`, `GatewayPorts no`, `X11Forwarding no`, `Subsystem sftp internal-sftp`.
  - `50-postmarketos-ui-policy.conf`: `UsePAM yes`.
  - `60-issue1-key-only.conf`: `PasswordAuthentication no`, `KbdInteractiveAuthentication no`, `PubkeyAuthentication yes`, `PermitRootLogin prohibit-password`.
- Account login capability check (no password hashes read or logged):
  - `root` (`uid=0`): shadow `LOCKED`, `/root/.ssh/authorized_keys` has `1` key (`0600`, `97` B).
  - `sshd` (`uid=22`): shadow `LOCKED`, `/sbin/nologin`.
  - `user` (`uid=10000`, shell `/bin/ash`): shadow `HASH_PRESENT`, `/home/user/.ssh/authorized_keys` has `1` key (`0644`, `97` B, owned `10000:10000`).

#### D. Network Configuration & Netfilter Module Tree (`2026-11-30T19:01:16Z`)
- `unudhcpd@usb0.service`: `UNUDHCPD_IF=usb0`, `UNUDHCPD_SERVER=172.16.42.1`, `UNUDHCPD_CLIENT=172.16.42.2`, `ExecStart=/usr/bin/unudhcpd -i $UNUDHCPD_IF -s $UNUDHCPD_SERVER -c $UNUDHCPD_CLIENT`.
- `/sysroot/etc/network/interfaces`: absent (NetworkManager + `unudhcpd` managed).
- `/sysroot/etc/NetworkManager/NetworkManager.conf`: `[main] dhcp=internal`.
- `/sysroot/etc/NetworkManager/conf.d/90-mb010.conf`: `unmanaged-devices=interface-name:usb0;interface-name:wlan1;interface-name:aware_nmi0;interface-name:radiotap0`. *(Wi-Fi connection profile intentionally not read.)*
- Netfilter module inventory under `/sysroot/lib/modules/7.3.0-rc6-gs101/kernel/net/`:
  - **41** working uncompressed `.ko` files (Nov 30 14:52 UTC, deployed in STEER 83): 30 in `netfilter/`, 9 in `ipv4/netfilter/`, 2 in `ipv6/netfilter/` (including `nf_tables.ko`, `nf_conntrack.ko`, `nft_ct.ko`, `nft_masq.ko`, `nft_chain_nat.ko`, `nft_reject*.ko`, `nf_defrag_ipv{4,6}.ko`).
  - **46** older Nov 23 `.ko.zst` files remain under `*netfilter*` subdirs (`724` `.ko.zst` files across the entire `7.3.0-rc6-gs101` module tree).
  - `/sysroot/root/nft-rollback-20261130/` backup (`ipv4_netfilter/`, `ipv6_netfilter/`, `netfilter/`) intact.

#### E. Initramfs Kernel State & Logs (`2026-11-30T19:01:36Z` – `19:02:29Z`)
- `/proc/net/nf_conntrack`: `0` lines (netfilter modules not loaded in initramfs).
- `/proc/net/tcp`: only `172.16.42.1:23` (`012A10AC:0017`) listening (`0A`) and active telnet session (`01`).
- `dmesg`: zero netfilter/nf_tables/EXT4/panic/hung-task errors; only Bluetooth `hci0` baudrate/reset timeouts (`-110`) and `regulator: Not disabling unused regulators`. `EXT4-fs (loop1p2): recovery complete` -> mounted rw cleanly.
- `/pmOS_init.log`: normal Stage 1 -> Stage 2 -> configfs USB gadget -> `unudhcpd` (`172.16.42.1` / `172.16.42.2` on `usb0`) -> `Entering debug shell`.
- `/sysroot/etc/machine-id`: `33` bytes (valid); `/sysroot/etc/fstab`: valid UUID entries for `/` (`ext4`) and `/boot` (`ext2`).
- Note on initramfs `chroot /sysroot journalctl`: returned `Function not implemented` inside initramfs chroot; persistent journals were subsequently inspected natively after `pmos_continue_boot` (Section 2.3).

### 2.3 Post-Boot Native Verification & Historical Journal Proof (`2026-11-30T20:03:21` – `20:04:28 CET`)

Once userspace systemd booted cleanly, `journalctl` provided direct proof across the entire pre- and post-STEER 83 boot timeline:

| Boot Index | Window (CET) | `nftables.service` Outcome | `sshd.service` Outcome | Observed SSH |
| :---: | :--- | :--- | :--- | :--- |
| **`-4`** | `13:56:25 – 16:25:49` *(pre-STEER 83)* | **FAILED** (`nft: Error: Could not process rule: Not supported`, `status=1/FAILURE`) | Started, listening `0.0.0.0:22` & `:::22` | **Working** (no drop chain loaded) |
| **`-3`** | `16:26:26 – 16:36:42` *(1st boot post-STEER 83)* | **SUCCEEDED** (`16:26:27 Finished nftables static rule set.`) | Started (`16:26:45`), listening `0.0.0.0:22` & `:::22` | **Locked out** (TCP/22 SYN dropped) |
| **`-2`** | `16:37:11 – 19:02:42` *(post-reset)* | **SUCCEEDED** (`16:37:12 Finished nftables static rule set.`) | Started (`16:37:31`), listening `0.0.0.0:22` & `:::22` | **Locked out** (TCP/22 SYN dropped) |
| **`-1`** | `19:04:20 – 19:42:28` *(post `cand14+cand18` rollback)* | **SUCCEEDED** (`19:04:20 Finished nftables static rule set.`) | Started (`19:04:52`), listening `0.0.0.0:22` & `:::22` | **Locked out** (TCP/22 SYN dropped) |
| **`0`** | `20:03:00 – present` *(post-containment)* | **DISABLED / INACTIVE** (`sysinit.target.wants` symlink moved to backup) | Started (`20:03:20`), listening `0.0.0.0:22` & `:::22` | **RESTORED (`SSH_OK`)** |

---

## 3. Hypothesis Ranking & Falsification Matrix

| ID | Hypothesis | Verdict | Decisive Evidence |
| :---: | :--- | :---: | :--- |
| **H1** | `gs101-nat` / netfilter rules block inbound TCP/22 to `172.16.42.1` (ICMP works, TCP/22 dies) | **CONFIRMED** *(exact unit: `nftables.service` in `sysinit.target.wants`, NOT `gs101-nat.service`)* | `/etc/systemd/system/sysinit.target.wants/nftables.service` loaded `/etc/nftables.nft` (`chain input { policy drop; }` allowing ICMPv4 but NOT TCP/22 or `usb0`). `journalctl` proves `nftables.service` failed in boot `-4` (SSH worked) and succeeded in boots `-3`, `-2`, `-1` (SSH dropped). `gs101-nat.service` (`table inet gs101_nat`) only hooks `postrouting`/`forward` with `policy accept`. Moving the single `nftables.service` symlink immediately restored SSH in boot `0`. |
| **H2** | `sshd.service` fails or crashes on the real rootfs | **FALSIFIED** | Enabled in `multi-user.target.wants/sshd.service`; valid `0600` host keys; `journalctl` confirms `Started OpenSSH Daemon` and `Server listening on 0.0.0.0 port 22` / `:: port 22` in boots `-3`, `-2`, `-1`, and `0`. |
| **H3** | `sshd` binds wrong interface/port or no usable user credential | **FALSIFIED** | Default Port 22 and wildcard listen addresses (`0.0.0.0:22`, `:::22` confirmed via `netstat -ltnp` and `/proc/net/tcp{,6}`); `user` (`uid=10000`) has password hash + `authorized_keys` (1 key), `root` has `PermitRootLogin prohibit-password` + `authorized_keys` (1 key); `user@172.16.42.1` key auth succeeded. |
| **H4** | Broken `.ko.zst` netfilter modules fail to load and trigger a fallback DROP | **FALSIFIED** *(exact inverse)* | STEER 83's 41 `.ko` modules load cleanly (`lsmod` shows `nf_tables`, `nf_conntrack`, `nft_ct`, `nft_masq`, `nft_chain_nat`, `nf_nat`, `nf_defrag_ipv{4,6}` active in boot `0`). It was their *successful* loading (fixing the pre-STEER 83 `Not supported` failure) that allowed `/etc/nftables.nft` to enforce `input policy drop`. |
| **H5** | Rootfs ext4 or `pmos_continue_boot` handoff never completes | **FALSIFIED** | `/dev/loop1p2` (`pmOS_root`) mounted cleanly rw; `journalctl` logs complete systemd userspace boots `-3`, `-2`, `-1`, and `0`; `pmos_continue_boot` -> `switch_root` -> `systemd` completed cleanly in ~20s. |
| **H6** | USB gadget NCM re-enumeration / transient interface-down artifact | **FALSIFIED** | `unudhcpd@usb0.service` ran cleanly in all boots, `90-mb010.conf` keeps `usb0` unmanaged by NetworkManager, ICMP was stable across all locked-out boots, and disabling `nftables.service` alone deterministically restored SSH. |

---

## 4. Minimal Reversible Containment Applied

During the shared `cand26-debug-shell` session (at `2026-11-30T19:01:41Z` / `20:01:41 CET`, concurrently with STEER 88's read-only rootfs audit identifying the exact same unit), minimal single-symlink containment was applied and subsequently verified end-to-end by STEER 88:

- **Backup directory on device**: `/root/debug-backup-20261130-190141/` (written to `/sysroot/root/debug-backup-20261130-190141/` prior to `switch_root`)
- **Single touched path (moved, NOT deleted)**:
  - Original path: `/etc/systemd/system/sysinit.target.wants/nftables.service` (symlink -> `/usr/lib/systemd/system/nftables.service`)
  - Moved to: `/root/debug-backup-20261130-190141/nftables.service.wants-symlink`
- **Backup metadata verified inside `/root/debug-backup-20261130-190141/`**:
  - `nftables.service.symlink_target`: `/usr/lib/systemd/system/nftables.service`
  - `original.sha256`: `1a1fac08dfba46f2754fb7de4258fd9f3d68b1e131419bc79d25746bf9aec62c  /sysroot/etc/nftables.nft`
- **Verified SHA256 hashes of preserved original files (untouched)**:
  - `/etc/nftables.nft`: `1a1fac08dfba46f2754fb7de4258fd9f3d68b1e131419bc79d25746bf9aec62c`
  - `/usr/lib/systemd/system/nftables.service`: `ff989646e2bdb68525655e28e5a536470b2c70cc817de682096f17deb46ddb56`
  - `/etc/nftables.d/gs101-nat.nft`: `6ba458c4f1284a40e189bb46e9723d243c51da59b6c30da553bce63b95e66618`
  - `/etc/systemd/system/gs101-nat.service`: `119b2cf4b2b468c07ddd9aa395268d74e64642330f6c2d7ddb8a5d57a3f62de4`
  - `/etc/iptables/rules.v4`: `7713ac5449679e1f98f623a3d420fb994764a56f8516127b2df48824caf67a7a`
- **Clean transition**: `/sysroot` unmounted at `t=1137.97s` (`20:02:35 CET`), followed by `pmos_continue_boot` (`~20:03:00 CET`). Zero partition writes, zero bootloader/AVB/modem/efs/persist modifications, zero files deleted.

### Exact Rollback of Containment

```sh
# Run as root on the device (ONLY AFTER adding an explicit TCP/22 or usb0 accept rule
# to /etc/nftables.nft or /etc/nftables.d/ and validating with `nft -c -f /etc/nftables.nft`!):
mv /root/debug-backup-20261130-190141/nftables.service.wants-symlink \
   /etc/systemd/system/sysinit.target.wants/nftables.service
systemctl daemon-reload
```

---

## 5. End-to-End Post-Containment Verification (`2026-11-30T20:03:21` – `20:04:28 CET`)

- **SSH Reachability**: **YES (`PASS`)** — `ssh -o BatchMode=yes -o ConnectTimeout=5 user@172.16.42.1` succeeded on poll 1 (`20:03:21 CET`).
- **Kernel**: `Linux mb010 7.3.0-rc6-gs101 #17 SMP PREEMPT Sat Nov 28 06:45:21 CET 2026 aarch64 Linux`
- **Uptime (at `20:03:32 CET`)**: `up 19 min, 0 users, load average: 1.58, 0.38, 0.12` (continuous uptime since `19:43:35 CET` cand26-debug-shell boot through `switch_root`).
- **TCP/22 Listener (`netstat -ltnp`, `ss` not installed on rootfs)**:
  - `tcp 0 0 0.0.0.0:22 0.0.0.0:* LISTEN 10452/sshd.pam -D`
  - `tcp 0 0 :::22 :::* LISTEN 10452/sshd.pam -D`
- **Active Firewall (`sudo nft list ruleset` & `sudo iptables-save`)**:
  - `iptables-save`: empty.
  - `nft list ruleset`: ONLY `table inet gs101_nat` (`chain postrouting { type nat hook postrouting priority srcnat; policy accept; ip saddr 172.16.42.0/24 masquerade }`, `chain forward { type filter hook forward priority filter; policy accept; ct state established,related accept; ip saddr 172.16.42.0/24 accept }`). No `table inet filter` drop rules loaded.
- **Unit States**:
  - `nftables.service`: `disabled; preset: enabled`, `Active: inactive (dead)`
  - `sshd.service`: `enabled`, `Active: active (running)`
  - `gs101-nat.service`: `enabled`, `Active: active (exited)` (`status=0/SUCCESS`)
  - `unudhcpd@usb0.service`: `enabled`, `Active: active (running)` (`172.16.42.1` / `172.16.42.2` on `usb0`)
- **Display Status (Honest Verification Hierarchy: Framebuffer != Visible Display)**:
  - Observed userspace/DRM telemetry: `/sys/class/graphics/fb0` (`simpledrmdrmfb`, `1440x3120`), `/dev/dri/card0` (`simple-framebuffer`, `card0-Unknown-1: connected`), `/dev/dri/card1` (`panfrost`), `/dev/dri/renderD128`, `/run/user/10000/wayland-0`, and running `seatd`, `phoc`, and `phosh` processes; `/sys/class/backlight/` is empty.
  - **Explicit caveat**: A registered framebuffer (`simpledrmdrmfb`) and running Wayland compositor are **NOT** proof of a physically visible display on the Pixel 6 Pro AMOLED panel. Physical visual display output is **not verified** (`UNCONFIRMED_PHYSICALLY`).

---

## 6. Recommended Next Steps (Separate Authorized Action)

1. **Permanent `nftables` fix**: Add an explicit `/etc/nftables.d/10-usb-ssh.nft` (or rule in `/etc/nftables.nft`) accepting inbound SSH on `usb0` (`iifname "usb0" tcp dport 22 accept`), validate with `nft -c -f /etc/nftables.nft`, re-enable `nftables.service` from `/root/debug-backup-20261130-190141/`, and verify live SSH + warm reboot before removing `pmos.debug-shell`.
2. **Restore non-debug `vendor_boot_a`**: Only after the permanent `nftables` rule is verified across a warm reboot, restore stock `cand26-vendor_boot.img` (`1d3f3a7e2fa2759d656651673b2ea0c84d0f92c53ff9d3a2e4766d19f0424c9d`) under explicit operator authorization so normal boots no longer pause in initramfs debug shell.
