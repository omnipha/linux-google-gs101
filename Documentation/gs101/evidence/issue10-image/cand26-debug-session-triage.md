# Candidate 26 Debug-Shell Session Triage & Rootfs Repair Matrix (STEER 87)

**Date**: 2026-11-30  
**Target Hardware**: Google Pixel 6 Pro (`raven`, Google Tensor GS101 SoC)  
**Scope**: Strictly offline preparation of the debug-shell capture plan, ranked rootfs repair options (with falsification criteria and reversibility notes), and read-only audit of `cand26-rootfs.tar.gz` vs. live rootfs state.  
**Companion Runbook**: [`cand26-debug-shell-recovery-runbook.md`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue10-image/cand26-debug-shell-recovery-runbook.md)  
**Prior Offline Triage**: [`cand26-initramfs-hang-triage.md`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue10-image/cand26-initramfs-hang-triage.md)

---

## 1. What Changed Since STEER 85 (Confirmed Empirical Anchor)

At `19:03:52–19:04:00 CET`, the armed `steer84` watcher flashed `cand14-boot-rollback.img` (`84323d06...`) + `cand18-vendor_boot-rollback.img` (`8a6840fb...`) during the owner's fastboot window (`OKAY`, clean reboot; `/tmp/opencode/gs101/steer84-recover-watch.log`). The result — **NCM `18d1:d001` enumerated, DHCP `172.16.42.2`, ICMP `172.16.42.1` alive, TCP/22 still dead** — independently eliminates kernel `#14 -> #17` and DTB `cand18 -> cand23` as the root cause and confirms the blocker resides on the persistent **`pmOS_root` filesystem** (`/dev/loop0p2`).

---

## 2. Debug-Shell Capture Protocol (Ordered, Timestamped, Read-Only First)

All items below MUST be captured and saved to a timestamped evidence log **before** any modification is made to `/sysroot`.

| Step | Subsystem | Exact Debug-Shell Command(s) | What It Proves / Captures | Redaction / Safety Rule |
| :---: | :--- | :--- | :--- | :--- |
| **C1** | Initramfs & kernel baseline | `date -Iseconds; uname -a; cat /proc/cmdline; cat /pmOS_init.log \| tail -n 80` | Confirms `pmos.debug-shell` kernel `#17`, UDC/NCM/ACM setup, initrd version. | No secrets. |
| **C2** | `pstore` / `ramoops` (`16:36:43` reset) | `ls -la /sys/fs/pstore/; for f in /sys/fs/pstore/*; do [ -f "$f" ] && echo "=== $f ===" && tail -n 100 "$f"; done` | Captures any panic/oops/console buffer preserved across warm resets (`ramoops@fd3ff000`). | Check for any leaked serials before committing. |
| **C3** | Storage & ext4 health (pre-mount) | `mount_subpartitions; blkid; e2fsck -n /dev/loop0p2` | Read-only filesystem check before rw mount; directly tests Hypothesis #4. | Read-only (`-n`); never run `-y` blindly. |
| **C4** | Real rootfs mount verification | `mount_root_partition; cat /proc/mounts \| grep sysroot; chroot /sysroot findmnt` | Confirms `/dev/loop0p2` (`pmOS_root`) mounted cleanly at `/sysroot`. | Remember `umount /sysroot` before `pmos_continue_boot`. |
| **C5** | Firewall config & unit enablement (Hypothesis #1) | `ls -la /sysroot/etc/systemd/system/multi-user.target.wants/ \| grep -i -E 'nft\|ssh\|nat\|unudhcpd'`; `ls -la /sysroot/etc/nftables* /sysroot/etc/nftables.d/`; `cat /sysroot/etc/nftables.nft`; `cat /sysroot/etc/nftables.d/*.nft` | Proves whether `nftables.service` is enabled and whether an `inet filter input { policy drop; ... }` chain drops TCP/22 on `usb0`. | No secrets in nftables configs. |
| **C6** | Systemd boot journals (`16:26`, `16:37`, `19:04`) | `chroot /sysroot journalctl --list-boots --no-pager \| tail -n 10`; `chroot /sysroot journalctl -b -1 -u nftables.service -u sshd.service -u gs101-nat.service -u unudhcpd@usb0.service --no-pager \| tail -n 100`; `chroot /sysroot journalctl -b -1 -p err..emerg --no-pager \| tail -n 50` | Proves `switch_root` succeeded, shows exact `nftables.service` load output (`nf_tables` succeeding for the first time since STEER 83), and shows whether `sshd.service` started cleanly or failed. | Redact any hostnames/serials if present. |
| **C7** | Netfilter module state on live rootfs (STEER 83 audit) | `ls -la /sysroot/lib/modules/7.3.0-rc6-gs101/kernel/net/netfilter/ \| head -n 45`; `ls -la /sysroot/lib/modules/7.3.0-rc6-gs101/kernel/net/ipv4/netfilter/ /sysroot/lib/modules/7.3.0-rc6-gs101/kernel/net/ipv6/netfilter/`; `ls -la /sysroot/root/nft-rollback-20261130/ 2>/dev/null` | Confirms presence of the 41 STEER 83 `.ko` modules vs. any remaining `.ko.zst` files and verifies `/root/nft-rollback-20261130/` backup integrity. | No secrets. |
| **C8** | Secondary falsification checks (Hypotheses #2 & #4) | `ls -la /sysroot/etc/ssh/ /sysroot/etc/machine-id`; `wc -c /sysroot/etc/machine-id`; `stat /sysroot/etc/passwd /sysroot/etc/shadow /sysroot/etc/fstab`; `cat /sysroot/etc/NetworkManager/conf.d/90-mb010.conf`; `dmesg \| tail -n 60` | Verifies `sshd` enablement/host keys, non-empty `machine-id`, intact `/etc/passwd` & `/etc/shadow` metadata, `unudhcpd`/NM gadget filter, and kernel errors. | **NEVER** `cat /sysroot/etc/shadow` or `MINDSTORMS.nmconnection`! |
| **C9** | Post-`pmos_continue_boot` live userspace checks (over SSH) | `uptime; uname -a; sudo nft list ruleset; sudo iptables-save; ss -tlnp \| grep :22; systemctl status nftables sshd gs101-nat; journalctl -b -u sshd -u nftables --no-pager` | End-to-end proof that containment cleared the drop rule and `sshd` is actively listening on TCP/22. | Timeout `<= 30s` per SSH call. |

---

## 3. Ranked Rootfs Repair Options (Hypotheses #1, #2, #4)

> [!IMPORTANT]
> Under STEER 87 containment rules, **ONLY Option 1** (or Option 2 strictly within `/lib/modules/<kver>/netfilter*` if Option 1 is insufficient under #1) may be applied during the recovery session. If Hypothesis #1 is falsified, **STOP rootfs surgery immediately** and leave the device unmodified (`PACKAGE_BLOCKED`).

### Option 1 (Rank #1 — Primary): Disable `nftables.service` Unit via Reversible Symlink Move

- **Target Hypothesis**: **#1** (Live rootfs `nftables.service` became active on first reboot after STEER 83 made `nf_tables.ko` loadable, applying a `policy drop` input chain that permits ICMP + raw-socket `unudhcpd` DHCP while silently dropping inbound TCP/22).
- **Exact Paths Involved**:
  - Modified (1 symlink moved): `/sysroot/etc/systemd/system/multi-user.target.wants/nftables.service`
  - Read-only inspected & hashed: `/sysroot/etc/nftables.nft`, `/sysroot/etc/nftables.d/*.nft`, `/sysroot/usr/lib/systemd/system/nftables.service`
  - Backup location: `/sysroot/root/debug-backup-<TS>/nftables.service.wants-symlink` (plus `original.sha256` and `nftables.service.symlink_target`)
- **Action**:
  ```sh
  TS="$(date +%Y%m%d-%H%M%S)"
  BK="/sysroot/root/debug-backup-${TS}"
  mkdir -p "$BK"
  readlink /sysroot/etc/systemd/system/multi-user.target.wants/nftables.service > "$BK/nftables.service.symlink_target"
  sha256sum /sysroot/etc/nftables.nft /sysroot/usr/lib/systemd/system/nftables.service 2>/dev/null > "$BK/original.sha256"
  mv /sysroot/etc/systemd/system/multi-user.target.wants/nftables.service "$BK/nftables.service.wants-symlink"
  ```
- **Why Ranked #1**:
  - **Minimal blast radius**: touches a single symlink in `/etc/systemd/system/multi-user.target.wants/`.
  - Preserves all 41 working `0x4c0` netfilter `.ko` modules and `gs101-nat.service` (NAT masquerade table `inet gs101_nat` has `policy accept` on `postrouting` and `forward` and does **not** hook `input`).
  - Requires zero `depmod` or module-tree mutations inside initramfs.
- **Confirmation Criteria**: `nftables.service` symlink exists in `multi-user.target.wants/`, `/sysroot/etc/nftables.nft` (or included drop-in) defines an `input` chain with `policy drop` lacking TCP/22 or `usb0` accept, and `journalctl -b -1 -u nftables.service` shows `Finished nftables` (no `Exec format error`).
- **Falsification Criteria**:
  1. `nftables.service` is NOT enabled (`multi-user.target.wants/nftables.service` absent) AND no other firewall unit (`iptables`, `ufw`, `firewalld`) loads a `policy drop` `input` chain; OR
  2. `/sysroot/etc/nftables.nft` explicitly accepts `tcp dport 22` / `iifname "usb*"` on `input`; OR
  3. After moving the symlink, unmounting `/sysroot`, and running `pmos_continue_boot`, TCP/22 still times out within 5 min.
- **Reversibility**: **100% lossless, 1-command undo** (`mv /root/debug-backup-<TS>/nftables.service.wants-symlink /etc/systemd/system/multi-user.target.wants/nftables.service`). Zero files deleted.

---

### Option 2 (Rank #2 — Fallback Under #1): Quarantine the 41 STEER 83 Netfilter `.ko` Modules (or Restore the 41 Stale `.ko.zst` Files)

- **Target Hypothesis**: **#1b** (A non-`nftables.service` component — e.g., legacy `iptables-nft`, NetworkManager, or a netfilter module load hook — activates `nf_tables.ko` at boot and drops TCP/22 or panics, even without `nftables.service`, OR operator explicitly elects to revert STEER 83's 41-module deployment cleanly).
- **Important Factual Clarification (STEER 82/83 History)**:
  - Prior to STEER 83 (`15:52`), the live rootfs held **41 broken 1280-byte (`0x500`, `CONFIG_DEBUG_INFO_BTF_MODULES=y`) `.ko.zst` netfilter modules**, which the kernel rejected with `-ENOEXEC` (`Exec format error`). That accidental failure prevented `nftables` from ever loading before `16:26`.
  - In STEER 83 ([`nft-next-deploy-20261130.md`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue10-image/nft-next-deploy-20261130.md)), those 41 `.ko.zst` files were backed up to **`/root/nft-rollback-20261130/`** (`ipv4_netfilter/`, `netfilter/`, `ipv6_netfilter/`) and replaced with **41 working 1216-byte (`0x4c0`) uncompressed `.ko` files** + `depmod -a 7.3.0-rc6-gs101`.
- **Complete 41-Module List on Live Rootfs (NOT in `cand26-rootfs.tar.gz`)**:
  - **`/lib/modules/7.3.0-rc6-gs101/kernel/net/ipv4/netfilter/` (9 modules):**  
    `ip_tables.ko` (`e3f5e436...`), `ipt_REJECT.ko` (`7ca74c3e...`), `iptable_filter.ko` (`734ef6fa...`), `iptable_mangle.ko` (`e67554f1...`), `iptable_nat.ko` (`12877c38...`), `iptable_raw.ko` (`3e971315...`), `nf_defrag_ipv4.ko` (`425b8bee...`), `nf_reject_ipv4.ko` (`c445a277...`), `nft_reject_ipv4.ko` (`e91f086b...`).
  - **`/lib/modules/7.3.0-rc6-gs101/kernel/net/ipv6/netfilter/` (2 modules):**  
    `nf_defrag_ipv6.ko` (`08c65011...`), `nf_reject_ipv6.ko` (`2c72e757...`).
  - **`/lib/modules/7.3.0-rc6-gs101/kernel/net/netfilter/` (30 modules):**  
    `nf_conncount.ko` (`89e3e004...`), `nf_conntrack.ko` (`3306c9db...`), `nf_conntrack_ftp.ko` (`602bc9a3...`), `nf_conntrack_tftp.ko` (`711d29a4...`), `nf_nat.ko` (`403420af...`), `nf_nat_ftp.ko` (`edc33f20...`), `nf_nat_tftp.ko` (`502fcaad...`), `nf_tables.ko` (`78672a18...`), `nft_chain_nat.ko` (`911de551...`), `nft_compat.ko` (`c06b5a30...`), `nft_ct.ko` (`7beb9c22...`), `nft_limit.ko` (`27d59a39...`), `nft_log.ko` (`0f9f2b6c...`), `nft_masq.ko` (`355e8d8b...`), `nft_nat.ko` (`9e48c06c...`), `nft_quota.ko` (`b6f1ffce...`), `nft_redir.ko` (`cece6ef1...`), `nft_reject.ko` (`f956b4ac...`), `nft_reject_inet.ko` (`02d831a1...`), `x_tables.ko` (`125d5956...`), `xt_LOG.ko` (`41d06a2e...`), `xt_MASQUERADE.ko` (`41f89057...`), `xt_REDIRECT.ko` (`fea1c966...`), `xt_addrtype.ko` (`f91e636d...`), `xt_comment.ko` (`dee2548d...`), `xt_conntrack.ko` (`f47f54a3...`), `xt_mark.ko` (`61176e7c...`), `xt_multiport.ko` (`e8e2f4ca...`), `xt_nat.ko` (`b6719ccb...`), `xt_tcpudp.ko` (`4dedc1b4...`).
- **Action (ONLY if Option 1 does not apply / is insufficient, never delete):**  
  Move `nf_tables.ko` (or the 41 `.ko` files preserving directory layout) into `/sysroot/root/debug-backup-<TS>/netfilter-ko/`, record `sha256sum`, and run `chroot /sysroot depmod -a 7.3.0-rc6-gs101`. Do **NOT** delete the `.ko` files or overwrite `/root/nft-rollback-20261130/`.
- **Why Ranked #2 (Below Option 1)**:
  - Disabling `nf_tables.ko` also breaks `gs101-nat.service` (Issue #10 NAT masquerade), whereas Option 1 disables only the default filter ruleset while keeping NAT capability intact.
  - Modifies 41 files + `modules.dep` instead of 1 symlink.
- **Falsification Criteria**: If `nf_tables.ko` never loaded in `journalctl -b -1` / `dmesg` (or moving `nf_tables.ko` + `depmod -a` still fails to restore TCP/22), the netfilter modules are NOT the blocker.
- **Reversibility**: Move all files back from `/root/debug-backup-<TS>/netfilter-ko/` into `/lib/modules/7.3.0-rc6-gs101/kernel/net/{,ipv4/,ipv6/}netfilter/` and run `depmod -a 7.3.0-rc6-gs101`.

---

### Option 3 (Rank #3 — Secondary, Diagnose-Only in STEER 87): `sshd.service` Enablement / Host Keys / `machine-id`

- **Target Hypothesis**: **#2** (`switch_root` succeeded, but `sshd.service` failed to start or is disabled/masked, or `sshdgenkeys.service` / `/etc/machine-id` blocked it).
- **Exact Paths Involved**:
  - `/sysroot/etc/systemd/system/multi-user.target.wants/sshd.service`
  - `/sysroot/usr/lib/systemd/system/sshd.service` (`ExecStart=/usr/sbin/sshd.pam -D`, `After=sshdgenkeys.service network.target`)
  - `/sysroot/etc/ssh/sshd_config` and `/sysroot/etc/ssh/ssh_host_*_key*` (check presence/permissions only; never print private keys!)
  - `/sysroot/etc/machine-id`
- **Why Ranked #3**:  
  A stopped/failed `sshd` on an unfirewalled Linux kernel causes an immediate **TCP RST (`Connection refused`)**, NOT the silent TCP SYN timeout (`Connection timed out`) recorded by host `tcpdump` at `16:30:39` and `ssh-watch-1634.log` both before and after `16:36:43`. Therefore, Hypothesis #2 alone cannot explain the observed packet trace unless paired with a packet-drop firewall.
- **Confirmation Criteria**: `journalctl -b -1 -u sshd.service` shows `Failed to start OpenSSH Daemon` or `sshd.service` symlink missing from `multi-user.target.wants/` (or `sshdgenkeys` failed / `machine-id` empty), while no `nftables` `policy drop` rule is present.
- **Falsification Criteria**: `journalctl -b -1 -u sshd.service` shows `Started OpenSSH Daemon` / `Server listening on 0.0.0.0 port 22`.
- **Containment & Reversibility Policy (STEER 87)**:  
  Per STEER 87 hard rules ("If #1 is falsified: STOP rootfs surgery immediately, do not improvise deeper changes"), if #2 is observed without #1, **capture full journal/unit evidence read-only, make ZERO edits, unmount `/sysroot`, and end `PACKAGE_BLOCKED`** for targeted operator review. (In a subsequent authorized session, re-enabling `sshd.service` via a single symlink backed up to `/root/debug-backup-<TS>/` is trivially reversible.)

---

### Option 4 (Rank #4 — Low Probability, Diagnose-Only in STEER 87): Ext4 Rootfs / `/etc` Integrity or `unudhcpd` / Gadget Drift

- **Target Hypothesis**: **#4** (Filesystem corruption on `/dev/loop0p2`, broken `/etc/fstab` or `/etc/passwd`/`shadow`, or misconfigured `unudhcpd@usb0.service` / `90-mb010.conf` preventing userspace network convergence).
- **Exact Paths / Checks**:
  - `e2fsck -n /dev/loop0p2` (read-only pre-mount check)
  - `stat /sysroot/etc/passwd /sysroot/etc/shadow /sysroot/etc/fstab`
  - `/sysroot/etc/systemd/system/multi-user.target.wants/unudhcpd@usb0.service`
  - `/sysroot/etc/NetworkManager/conf.d/90-mb010.conf` (must keep `usb0` unmanaged)
- **Why Ranked #4**:  
  Any root mount or `switch_root` error in `pmOS-rd` triggers `fail_halt_boot()` -> `telnetd:23` + ACM (not observed), and `unudhcpd` demonstrably leased `172.16.42.2` cleanly in every boot (`16:26`, `16:37`, `19:04`).
- **Falsification Criteria**: `e2fsck -n /dev/loop0p2` returns clean (exit 0), `/sysroot` mounts rw cleanly, `journalctl` contains `systemd[1]` logs from `16:26`/`16:37`/`19:04`, and `90-mb010.conf` + `/etc/passwd`/`shadow` are intact.
- **Containment & Reversibility Policy**: Strictly read-only in STEER 87. Never run `e2fsck -y` or mutate `/etc/passwd`/`shadow` during automated recovery; if corruption is detected, capture `e2fsck -n` output and end **`PACKAGE_BLOCKED`**.

---

## 4. Read-Only Audit of `cand26-rootfs.tar.gz` vs. Live Rootfs

Verified read-only from `/home/gregor/phone-second-life-data/mb010/cand-images/cand26-rootfs.tar.gz`:
- **Size**: `1,830,088` bytes
- **SHA256**: `dad226501527cf6e91833807e859e04dd470f280d99d433a706e1d2302106c98`
- **Entry count**: 33 total (`21` directories + `12` regular files)
- **Deployment status**: **NEVER extracted** onto the device during STEER 84 (Step 4b was blocked by the Step 4a SSH timeout); however, its 12 files mirror the live overlay configs already placed on the device during STEER 75–84.

### 4.1 Complete Tarball File Inventory (12 Files, Read-Only)

| # | Path in `cand26-rootfs.tar.gz` | Size (B) | Mtime (2026-11-30) | Purpose & Verified Non-Secret Content | Relevance to Hypotheses #1 / #2 / #4 |
| :---: | :--- | :---: | :--- | :--- | :--- |
| 1 | `./etc/systemd/system/gs101-nat.service` | `749` | `13:17` | `oneshot` unit (`WantedBy=multi-user.target`): sets `net.ipv4.ip_forward=1`, loads `/etc/nftables.d/gs101-nat.nft` (or iptables fallback). | **#1-adjacent**: Uses `nft`, but its table (`inet gs101_nat`) only defines `postrouting` + `forward` with `policy accept` (does NOT hook `input` or block TCP/22). |
| 2 | `./etc/sysctl.d/90-mb010-selfreset.conf` | `167` | `15:01` | `kernel.panic = 8`, `kernel.panic_on_rcu_stall = 1`, `kernel.panic_on_oops = 1`. | Explains the `+26.16 s` (`8 s` panic + `18 s` boot) one-shot reset at `16:36:43`; active only **after** `systemd` boots userspace (falsifies pure initramfs hang #3). |
| 3 | `./etc/sysctl.d/99-gs101-nat.conf` | `139` | `04:20` | `net.ipv4.ip_forward = 1`. | Neutral; does not block local TCP/22 input. |
| 4 | `./etc/NetworkManager/conf.d/90-mb010.conf` | `245` | `15:00` | `unmanaged-devices=interface-name:usb0;interface-name:wlan1;interface-name:aware_nmi0;interface-name:radiotap0`. | **#4 sanity check**: Prevents NM from clobbering `usb0` (`172.16.42.1`). Verify intact on live `/sysroot`. |
| 5 | `./etc/NetworkManager/system-connections/MINDSTORMS.nmconnection` | `261` | `15:00` | Wi-Fi profile template for `wlan0` (**PSK excluded / never printed or committed**). | Neutral to `usb0` TCP/22. **Do not cat/log live file.** |
| 6 | `./etc/modules-load.d/gs101-touch.conf` | `141` | `04:21` | Autoloads `s6sy761_core` and `s6sy761_spi`. | Neutral to TCP/22 (touchscreen driver). |
| 7 | `./etc/phosh/phoc.ini` | `131` | `04:21` | `[output:Unknown-1] scale = 2.5`. | Neutral to TCP/22 (compositor scaling). |
| 8 | `./etc/dconf/db/local.d/01-text-scaling` | `152` | `04:21` | Phosh text scaling dconf override. | Neutral to TCP/22. |
| 9 | `./usr/share/glib-2.0/schemas/00_org.gnome.desktop.interface.gschema.override` | `200` | `04:21` | GSettings text-scaling schema override. | Neutral to TCP/22. |
| 10 | `./lib/modules/7.3.0-rc6-gs101/extra/bcmdhd.ko` | `8,398,128` | `13:53` | Broadcom FullMAC Wi-Fi driver (`6d3dc0a8...`, `7.3.0-rc6-gs101`). | Candidate trigger for the one-off `16:36:43` `kernel.panic=8` reset (check `pstore`); does not filter `usb0` TCP/22. |
| 11 | `./lib/modules/7.3.0-rc6-gs101/extra/s6sy761_core.ko` | `16,776` | `16:22` | Touchscreen core driver (`ed8a4358...`, `7.3.0-rc6-gs101`). | Neutral to TCP/22. |
| 12 | `./lib/modules/7.3.0-rc6-gs101/extra/s6sy761_spi.ko` | `10,496` | `16:22` | Touchscreen SPI driver (`0f0c4ef2...`, `7.3.0-rc6-gs101`). | Neutral to TCP/22. |

*(The remaining 21 entries in `cand26-rootfs.tar.gz` are parent directories: `./`, `./usr/`, `./usr/share/`, `./usr/share/glib-2.0/`, `./usr/share/glib-2.0/schemas/`, `./etc/`, `./etc/dconf/`, `./etc/dconf/db/`, `./etc/dconf/db/local.d/`, `./etc/modules-load.d/`, `./etc/sysctl.d/`, `./etc/systemd/`, `./etc/systemd/system/`, `./etc/NetworkManager/`, `./etc/NetworkManager/system-connections/`, `./etc/NetworkManager/conf.d/`, `./etc/phosh/`, `./lib/`, `./lib/modules/`, `./lib/modules/7.3.0-rc6-gs101/`, `./lib/modules/7.3.0-rc6-gs101/extra/`.)*

### 4.2 Critical Coverage Gap: Live Rootfs Files Absent From `cand26-rootfs.tar.gz`

The tarball is an **overlay subset**, NOT a full rootfs snapshot. Every primary suspect file for the `16:26` SSH lockout resides **only on the live device `pmOS_root`** (`/dev/loop0p2`) and MUST be inspected inside `pmos.debug-shell`:

1. `/etc/nftables.nft` and `/etc/nftables.d/*` (including `/etc/nftables.d/gs101-nat.nft` and any `postmarketos-config-nftables` rules).
2. `/etc/systemd/system/multi-user.target.wants/nftables.service` (and `/usr/lib/systemd/system/nftables.service`).
3. All **41 STEER 83 netfilter `.ko` modules** under `/lib/modules/7.3.0-rc6-gs101/kernel/net/{,ipv4/,ipv6/}netfilter/` and their rollback backup `/root/nft-rollback-20261130/`.
4. `/etc/systemd/system/multi-user.target.wants/sshd.service`, `/etc/ssh/sshd_config`, `/etc/machine-id`, `/etc/systemd/system/multi-user.target.wants/unudhcpd@usb0.service`.
5. `/var/log/journal/*/` (persistent systemd boot logs for `16:26`, `16:37`, and `19:04`).

---

## 5. Decision Tree Inside the Debug Shell

```mermaid
flowchart TD
    A["Connect to pmos.debug-shell (TCP/23 or /dev/ttyACM0)"] --> B["Capture C1-C8 read-only (pstore, e2fsck -n, /sysroot nftables & journalctl)"]
    B --> C{"#1 Confirmed? (nftables.service enabled + input policy drop blocking TCP/22)"}
    C -- "YES" --> D["Backup sha256 + readlink to /sysroot/root/debug-backup-TS/"]
    D --> E["Option 1: mv multi-user.target.wants/nftables.service to backup"]
    E --> F["sync && umount /sysroot && pmos_continue_boot"]
    F --> G{"SSH returns within 5 min?"}
    G -- "YES" --> H["Capture C9 (uptime, kernel, nft list ruleset, ss :22, display probe) -> PACKAGE_COMPLETE"]
    G -- "NO" --> I["STOP surgery, record host logs -> PACKAGE_BLOCKED"]
    C -- "NO (#1 falsified)" --> J["Capture C8 (#2 sshd, #4 ext4/etc/unudhcpd), ZERO edits, umount /sysroot -> PACKAGE_BLOCKED"]
```
