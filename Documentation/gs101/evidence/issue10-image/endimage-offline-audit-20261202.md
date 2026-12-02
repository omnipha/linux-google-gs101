# Offline Audit & 4K Geometry Repack of `endimage-live-20261202.img` (Issue #10)

**Date**: 2026-12-02  
**Target Hardware**: Google Pixel 6 Pro (`raven`, Google Tensor GS101 SoC, hostname `mb010`)  
**Repo Base**: `main` @ `be202eabc`  
**Scope**: Strictly offline, read-only audit of `/home/gregor/phone-second-life-data/mb010/image-snapshots/endimage-live-20261202.img`, comparison against `rootfs-live-20261201.tar.gz`, `google-raven.img` (pmbootstrap 4096-byte-sector reference), `cand27` (`be202eabc`), and `Documentation/gs101/rootfs/`, plus non-destructive creation of a corrected 4096-byte-sector copy `endimage-live-20261202-4k-fixed.img`. **Zero device writes, zero flashing, zero reboot, zero network/firewall changes, zero interaction with the connected OPPO/realme USB device (`22d9:2765`).**

---

## 1. Honest Verification Hierarchy & Provenance

| Layer | Status | Empirical Evidence |
| :--- | :---: | :--- |
| **Original candidate (`endimage-live-20261202.img`)** | **UNBOOTABLE / REJECTED** | GPT header is at byte `512` (512-byte sectors) instead of byte `4096`; backup GPT is missing (all zeros); `first_usable=0`/`last_usable=2`; `losetup -r --sector-size 4096 -P` detects `0` subpartitions (`fdisk` sees `1` protective MBR entry). Missing Issue #14 `gs101-bt-init`. |
| **Corrected 4K copy (`endimage-live-20261202-4k-fixed.img`)** | **OFFLINE VERIFIED ONLY** | Built non-destructively via [`repack-endimage-4k.sh`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/repack-endimage-4k.sh); [`audit-endimage.sh`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/audit-endimage.sh) passed `PASS=8 WARN=2 FAIL=0` (4K GPT + backup GPT valid, `losetup --sector-size 4096 -P` enumerates `p1`+`p2`, `e2fsck -n` clean on both, UUIDs match `cand27-vendor_boot.img`, Issue #14 `gs101-bt-init` + `cand27` overlay/permissions applied). |
| **Provenance classification** | **PRIVATE LIVE-SNAPSHOT DERIVED** | Derived from live backup `rootfs-live-20261201.tar.gz` (`2026-12-01 23:22 CET`). Contains live device state (SSH host keys, `authorized_keys`, `MINDSTORMS` PSK, `wpa_supplicant-wlan0.conf` PSK, Bluetooth LinkKey, `/root` debug files, `1049 MiB` `/var/log/journal`). **Not** a clean from-scratch reproducible build; **never** publish or commit contents. |
| **Device flash & live boot** | **BLOCKED / NOT EXECUTED** | Pixel `raven` not connected on USB (`lsusb` shows `22d9:2765 OPPO N1` only); `172.16.42.1` offline; `192.168.178.45` SSH/22 drops under `10-usb0-ssh.nft`; live `userdata` (`/dev/sda27`) size & slot not verified on hardware; fresh post-Dec-2 personal backup not taken; supervisor-led fastboot window & visual text-size (`1.5`) acceptance pending. |

---

## 2. Artifact Checksums (Source Snapshots Preserved Untouched)

| Local Artifact (Private Depot, Untracked in Git) | Size (Bytes) | SHA256 Checksum | Status |
| :--- | :---: | :--- | :--- |
| `image-snapshots/endimage-live-20261202.img` | `5,368,709,120` | `d55e6276aa2ead38fdb472e5348187f8821804dfae99ac890cf90e0aedf98243` | Preserved untouched; do not flash |
| `image-snapshots/rootfs-live-20261201.tar.gz` | `726,492,569` | `f3826af1e7f439256c15991ae1b1ad5bef4f1910a380b9b40309937f93c3cc13` | Preserved untouched (`24,127` entries) |
| `image-snapshots/endimage-live-20261202-4k-fixed.img` | `5,368,709,120` | `34074c1e778a59ae3393a8155eb7c0c0be645735dcdd779da05896a5968f8e02` | New 4K-aligned copy; offline-audited |
| `work-repo-kernel-issue1/.../google-raven.img` | `966,787,072` | `8afc0d6a4d1bd95489e875a7e0c59f5ae579e05e8c193cda356e17add6cc6485` | Original pmbootstrap 4K reference |

---

## 3. Detailed Findings on `endimage-live-20261202.img`

### 3.1 Partition Layout & Target Geometry (Critical Blocker)

- **Target hardware & initramfs requirement**:
  - Pixel 6 Pro (`raven`) UFS `/dev/sda` uses **4096-byte logical blocks** (`31196160` blocks, ~128 GB; `pmOS` subpartitioned image lives on `/dev/sda27` = `userdata`).
  - `cand27-vendor_boot.img` (`1d3f3a7e...`) carries `deviceinfo_rootfs_image_sector_size="4096"`. Its initramfs (`init_functions.sh`) runs `fdisk -l /dev/sda27` expecting `part_count == 2` and attaches `losetup --show -Pf --direct-io=on --sector-size 4096 /dev/sda27` before `parted -f -s /dev/loop0 resizepart 2 100%` and `resize2fs`.
- **Measured defects in `endimage-live-20261202.img`**:
  1. **Wrong sector size**: `EFI PART` header is at **byte `512`** (`512`-byte LBA 1), while **byte `4096` is all zeros**.
  2. **Corrupted primary GPT**: `disk_guid = 009fffff-0000-0000-0000-000000000000`, `first_usable = 0`, `last_usable = 2` (overlapping the GPT header/table itself), partition type GUIDs set to generic `0fc63daf-...` instead of pmbootstrap's `c12a7328-...` (EFI System, p1) / `b921b045-...` (ARM64 root, p2), and empty partition names `''`.
  3. **Missing backup GPT**: `bak_lba = 10485759`, but the final 4096 bytes of the image are **all zeros**.
  4. **Unaligned p2 end / backup GPT collision**: `p2` ends at 512-byte LBA `10485725` (byte `5,368,691,711`, `4,831,820,800` B = `1,179,643.75` × 4K), which is not 4096-byte aligned and overlaps the 5 × 4096-byte backup GPT region (`5,368,688,640..5,368,709,119`) by `3,072` bytes — even though the ext4 filesystem inside `p2` is exactly `1,179,643` 4K blocks (`4,831,817,728` B), ending cleanly at byte `5,368,688,639`.
  5. **Empirical failure under 4K loop**: `losetup -r -f --show -P --sector-size 4096 endimage-live-20261202.img` creates **zero subpartitions** (`/dev/loop3` only; `fdisk -l` sees `1` protective MBR partition `ee`). On hardware this causes `mount_subpartitions()` to fail after 10s (`ERROR: failed to mount subpartitions!`).

### 3.2 Filesystem Checks (`e2fsck -n` & `dumpe2fs -h`)

- `p1` (`pmOS_boot`, offset `8,388,608` B): `ext2`, `4096`-byte blocks, `129,024` blocks (`528,482,304` B = 504 MiB), UUID `dcca49fa-fc71-498e-9f4f-09f2b80edaf1`, `e2fsck -n` **clean** (`43/129024` files, `25,628` blocks used).
- `p2` (`pmOS_root`, offset `536,870,912` B): `ext4`, `4096`-byte blocks, `1,179,643` blocks (`4,831,817,728` B), UUID `0bcaadf4-9a11-4422-9a03-e297f1e97aaf`, features match `google-raven.img` (`has_journal ... orphan_file ... metadata_csum_seed metadata_csum`, supported by initramfs `e2fsck 1.47.4`), `e2fsck -n` **clean** (`23,838/294912` files, `705,583` blocks used).

### 3.3 Boot Pairing (`cand27-boot.img` & `cand27-vendor_boot.img`)

- `cand27-boot.img` (`4c172f54...`, `14,516,224` B): carries `Linux version 7.3.0-rc6-gs101 #17 SMP PREEMPT Sat Nov 28 06:45:21 CET 2026`.
- `cand27-vendor_boot.img` (`1d3f3a7e...`, `24,449,024` B):
  - `vendor_cmdline` carries `pmos_boot_uuid=dcca49fa-fc71-498e-9f4f-09f2b80edaf1 pmos_root_uuid=0bcaadf4-9a11-4422-9a03-e297f1e97aaf` (matches `p1`/`p2` UUIDs).
  - Two FDTs (`268,095` + `268,081` B = `536,176` B) still declare `compatible = "sec,sec_ts"` on `spi0.0` alongside `"brcm,bcm4349-bt"`, and initramfs carries `sec_touch.ko.zst` plus **unpatched** `hci_uart.ko.zst` (`C55C12CE4270B1760C51541`) and `btbcm.ko.zst` (`9E18E1C9330754575A977EB`).
  - Therefore `pmOS_root` **must** carry both `touch-bind.service` (present) and Issue #14's `gs101-bt-init.service` (missing from `endimage-live-20261202.img`).
- All 20 checked `.ko` modules in `endimage` (`extra/*.ko` + `s6sy761_{core,spi}.ko`) have `vermagic=7.3.0-rc6-gs101 SMP preempt mod_unload aarch64`, and `modules.dep` resolves `extra/hci_uart.ko` (`srcversion=0A7A137871D151204D9ACAF`) and `extra/btbcm.ko` (`srcversion=6BF58F86DEFE3C03A706A07`).
- `p1` (`pmOS_boot`) holds `/boot` files from `rootfs-live-20261201.tar.gz` (`boot.img` `bf4cbab0...`, `vendor_boot.img` `678cd92a...`, `initramfs` `ebb2159e...` from Nov 30, `vmlinuz` `589fc786...` from Nov 23). On `raven`, the bootloader boots the `boot_a`/`vendor_boot_a` partitions directly rather than `pmOS_boot`, so `/boot` only satisfies `/etc/fstab`.

### 3.4 Snapshot Freshness, Completeness & Config Drift

`rootfs-live-20261201.tar.gz` was captured `2026-12-01 23:22 CET`, **before** Issue #14 (`de25d3faf`, `2026-12-02 00:33`) and `cand27` refresh (`be202eabc`, `2026-12-02 00:53`). Compared against `main` (`Documentation/gs101/rootfs/`) and `cand27`:

1. **Missing Issue #14 Bluetooth boot fix** (Critical):
   - Absent from `endimage-live-20261202.img`: `/usr/local/bin/gs101-bt-init.sh`, `/etc/systemd/system/gs101-bt-init.service`, and both `.wants` symlinks (`multi-user.target.wants`, `bluetooth.target.wants`).
2. **Stale / divergent config files**:
   - `/etc/sysctl.d/90-mb010-selfreset.conf`: still included unsupported `kernel.softlockup_panic=1`, `kernel.hung_task_panic=1`, `kernel.hung_task_timeout_secs=30` (removed in `cand26`/`cand27` because kernel `#17` lacks `CONFIG_SOFTLOCKUP_DETECTOR`/`CONFIG_DETECT_HUNG_TASK`).
   - `/etc/systemd/system/gs101-nat.service`: older variant lacking `ExecStop=` and explicit failure return.
   - `/etc/NetworkManager/conf.d/90-mb010.conf`: extra `[device] wifi.scan-rand-mac-address=no` stanza not in `cand27`/`main`.
   - `/usr/share/glib-2.0/schemas/00_org.gnome.desktop.interface.gschema.override`: minor comment header diff (`text-scaling-factor=1.3` in both; overridden at runtime by `etc/dconf/db/local` `22805d0c...` and `/home/user/.config/dconf/user`, both verified at `text-scaling-factor=1.5`).
   - `/lib/firmware/s6sy791.bin` fallback symlink to `s6sy79x.bin` absent.
3. **Residual `wlan0-up.service` race (retained as warning)**:
   - `multi-user.target.wants/wlan0-up.service` was removed in `endimage-live-20261202.img`, **but** `/etc/systemd/system/sys-subsystem-net-devices-wlan0.device.wants/wlan0-up.service` remains present, which still triggers `gs101-wifi-service.sh` (`wpa_supplicant` + `udhcpc`) in parallel with `NetworkManager` when `wlan0` appears.
4. **Journal & scratch bloat (retained as warning)**:
   - `/var/log/journal` occupies `1,049 MiB` (`1.1G` total `/var/log`), plus `44 MiB` in `/root` and `8.6 MiB` `bcmdhd.ko.new` in `/home/user`.

### 3.5 Xattrs, Capabilities, Ownership & Permissions

- **Xattrs & file capabilities**: `getcap -r` and `listxattr` returned **0 entries** in `endimage-live-20261202.img`, `rootfs-live-20261201.tar.gz` (`pax_headers=0`), **and** the reference `google-raven.img` (`lib/apk` has no `setcap` triggers; `ping` is `/bin/busybox` using `net.ipv4.ping_group_range`). All 17 setuid/setgid entries from `rootfs-live-20261201.tar.gz` (`sudo`, `su`, `pkexec`, `polkit-agent-helper-1`, `dbus-daemon-launch-helper`, `mount`/`umount`, `unix_chkpwd`, etc.) are preserved intact.
- **Ownership & permission defects in `endimage-live-20261202.img`**:
  - All `33` entries on `p1` (`pmOS_boot`) and `/etc/fstab` on `p2` were owned by `1000:1000` (`gregor:gregor`) instead of `0:0`.
  - `/etc/{systemd,systemd/system,dconf,dconf/db,dconf/db/local.d,modules-load.d,iptables,init.d,phosh,sysctl.d}` were `0700 10000:10000` (`user:user`), `/etc/nftables.d` was `0755 10000:10000`.
  - `8` `.ko` modules in `/lib/modules/7.3.0-rc6-gs101/extra/` and `14` files in `/lib/firmware/` were owned by `10000:10000`; `9` `.ko` files (including `bcmdhd.ko`) were `0600` instead of `0644`.

---

## 4. Safe Offline Corrections Prepared (`endimage-live-20261202-4k-fixed.img`)

Using [`repack-endimage-4k.sh`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/repack-endimage-4k.sh), a new non-destructive 5 GiB copy was created at `/home/gregor/phone-second-life-data/mb010/image-snapshots/endimage-live-20261202-4k-fixed.img` (`34074c1e...`):

1. **Clean 4096-byte-sector GPT** matching `google-raven.img`:
   - Primary GPT header at LBA `1` (byte `4096`), entries at LBA `2..5`, `first_usable = 6`, `last_usable = 1310714`, backup entries at LBA `1310715..1310718`, backup GPT header at LBA `1310719`.
   - `p1` (`pmOS_boot`): LBA `2048..131071` (`528,482,304` B, type `EF00`, name `primary`, UUID `dcca49fa-...`).
   - `p2` (`pmOS_root`): LBA `131072..1310714` (`4,831,817,728` B, exact ext4 block boundary, type `8305`, name `primary`, UUID `0bcaadf4-...`).
2. **Issue #14 & `cand27` non-secret overlay sync**: installed `gs101-bt-init.{sh,service}` + both `.wants` symlinks, synced `90-mb010-selfreset.conf`, `gs101-nat.service`, `90-mb010.conf`, and `00_org.gnome.desktop.interface.gschema.override`, added `/lib/firmware/s6sy791.bin -> s6sy79x.bin`, while preserving live `MINDSTORMS.nmconnection` (PSK intact).
3. **Ownership & permissions normalized**: `chown -R 0:0` on `p1`, `0:0 0644` on `/etc/fstab`, `/lib/modules/7.3.0-rc6-gs101/extra/*.ko`, and `/lib/firmware/*`, and `0:0 0755` on the `/etc/*` directories above.
4. **Offline audit result** (`audit-endimage.sh`): `PASS=8 WARN=2 FAIL=0` (warnings: residual `sys-subsystem-net-devices-wlan0.device.wants/wlan0-up.service` and `1049 MiB` `/var/log/journal`).

---

## 5. Exact Next Steps & Blockers Before Any Flash

1. **Physical USB switch & identity verification**: disconnect or leave untouched the OPPO/realme phone (`22d9:2765`), connect Pixel 6 Pro (`raven`) on USB (`18d1:d001` or fastboot `18d1:4ee0`), and verify `fastboot getvar product` (`raven`), `current-slot` (`a`), and `partition-size:userdata` (must exceed `5,368,709,120` B) as well as live `fdisk -l /dev/sda` over SSH.
2. **Fresh personal-data backup & rollback readiness**: capture a current backup of `/home/user`, `/var/lib/bluetooth`, and live configs before any destructive `userdata` write, and verify `cand26`/`cand14`/`cand18` rollback hashes in `cand-images/SHA256SUMS`.
3. **Optional pre-flash cleanup on the 4K image copy** (supervisor decision): decide whether to disable `sys-subsystem-net-devices-wlan0.device.wants/wlan0-up.service` (eliminating the NM race) and trim `/var/log/journal` (`1049 MiB`) / `/root/*.ko` scratch files before converting with `img2simg` + `fastboot -S 240M`.
4. **Supervisor-authorized flash & post-boot acceptance**: flash only `boot_a` (`cand27-boot.img`), `vendor_boot_a` (`cand27-vendor_boot.img`), and sparse `userdata` (never `set_active` carelessly, never `vbmeta`/`bootloader`/`modem`/`efs`/`persist`/relock), then run end-to-end post-boot acceptance (SSH, Phosh, touch, Panfrost, Wi-Fi `MINDSTORMS`, Bluetooth `hci0`, NAT) plus **human visual acceptance of `text-scaling-factor=1.5`** before closing Issue #10.
