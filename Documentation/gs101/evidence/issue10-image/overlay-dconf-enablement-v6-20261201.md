# Overlay Assembly: Reproducible `dconf` & Systemd Enablement -> `cand26-rootfs.tar.gz` v6 (STEER 94 — Issue #10)

**Date**: 2026-12-01  
**Target Hardware**: Google Pixel 6 Pro (`raven`, Google Tensor GS101 SoC)  
**Scope**: Read-only SSH capture of `/etc/dconf/*` and systemd `.wants` symlinks, offline deterministic compilation of `etc/dconf/db/local`, `cand26-rootfs.tar.gz` **v6** packaging, and cross-verification against v5. **Zero device writes, zero flash, zero reboot, zero kernel builds.**

---

## 1. Honest Verification Hierarchy (Flash != Boot != Visible Display)

- **Device I/O**: Strictly **read-only SSH** (`find`, `ls`, `cat`, `sha256sum`, `strings`, `readlink`). Zero writes on device, zero restarts/reboots, zero fastboot/adb commands.
- **Flash Status**: **No flash executed** in STEER 94 (endimage build/flash remains owner-gated).
- **Boot / Visible Display Status**: Unchanged live `cand26` normal boot (`#17`, supervisor-verified Phosh `grim` at `10:46 CET`).
- **Offline Packaging & Reproducibility Status**: **PASS** (`dconf compile` deterministic & bit-identical to live `/etc/dconf/db/local`; `cand26-rootfs.tar.gz` v6 verified against v5).

---

## 2. `dconf` Audit, Sources, and Deterministic Compilation (`10:55:26 CET`)

### 2.1 Read-Only Audit of Live `/etc/dconf/profile/user` & `/etc/dconf/db/local`
- **`/etc/dconf/profile/user`** (`44` B, SHA256 `66d019d8fe3547e19ca2f5acfaa45ca7b895697c7196ae325bf7216ee4e73444`):
  ```text
  user-db:user
  system-db:local
  system-db:ibus
  ```
  Contains only dconf database pointers; zero secrets.
- **`/etc/dconf/db/local`** (`2451` B, SHA256 `999bf484c70bf574b083df2e72ffdbd0f95f3f950253bb62fdef12f139314dbf`):
  - `strings /etc/dconf/db/local` confirmed **100% of compiled keys** come strictly from:
    1. **Issue #9 (Lockscreen-off persistence)**: `etc/dconf/db/local.d/00-no-lockscreen` (`469` B, SHA256 `5172d9af...`) + `etc/dconf/db/local.d/locks/00-no-lockscreen` (`611` B, SHA256 `498593af...`) covering `org/gnome/desktop/{screensaver,session,lockdown}`, `mobi/phosh/shell{,/lockscreen}`, and `org/gnome/settings-daemon/plugins/power`.
    2. **Issue #10 (Display text scaling `1.3`)**: `etc/dconf/db/local.d/01-text-scaling` (`152` B, SHA256 `40a29722...`) setting `org/gnome/desktop/interface/text-scaling-factor`.
  - **Zero private or unrelated keys** exist in `/etc/dconf/db/local`. (Live `/etc/dconf/db/ibus` and `/etc/dconf/profile/ibus` are stock upstream `ibus` package files and were not shadowed.)

### 2.2 Offline Deterministic Compile Verification
Executed twice offline on the host (`dconf` CLI):
```bash
dconf compile /tmp/dconf-local-run1 Documentation/gs101/rootfs/etc/dconf/db/local.d
sleep 1
dconf compile /tmp/dconf-local-run2 Documentation/gs101/rootfs/etc/dconf/db/local.d
```
- Run 1: `999bf484c70bf574b083df2e72ffdbd0f95f3f950253bb62fdef12f139314dbf` (`2451` B)
- Run 2: `999bf484c70bf574b083df2e72ffdbd0f95f3f950253bb62fdef12f139314dbf` (`2451` B)
- Live device `/etc/dconf/db/local`: `999bf484c70bf574b083df2e72ffdbd0f95f3f950253bb62fdef12f139314dbf` (`2451` B)

Result: **100% deterministic and bit-for-bit identical to the live device binary**; committed directly as [`Documentation/gs101/rootfs/etc/dconf/db/local`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/rootfs/etc/dconf/db/local).

---

## 3. Systemd Enablement `.wants` Symlinks Added to Overlay & v6

Verified read-only via `find /etc/systemd/system -path '*.wants/*' -type l` on live device and created identically in `Documentation/gs101/rootfs/`:

| Overlay Symlink Path | Target | Unit Scope |
| :--- | :--- | :--- |
| `etc/systemd/system/multi-user.target.wants/touch-bind.service` | `/etc/systemd/system/touch-bind.service` | GS101 custom (Touch) |
| `etc/systemd/system/multi-user.target.wants/gs101-nat.service` | `/etc/systemd/system/gs101-nat.service` | GS101 custom (NAT) |
| `etc/systemd/system/multi-user.target.wants/seatd.service` | `/etc/systemd/system/seatd.service` | GS101 custom (Phosh seat) |
| `etc/systemd/system/multi-user.target.wants/sshd.service` | `/usr/lib/systemd/system/sshd.service` | Base distro (SSH) |
| `etc/systemd/system/multi-user.target.wants/unudhcpd@usb0.service` | `/usr/lib/systemd/system/unudhcpd@.service` | Base distro (USB DHCP) |
| `etc/systemd/system/multi-user.target.wants/NetworkManager.service` | `/usr/lib/systemd/system/NetworkManager.service` | Base distro (Wi-Fi/Net) |
| `etc/systemd/system/sysinit.target.wants/nftables.service` | `/usr/lib/systemd/system/nftables.service` | Base distro (Firewall) |

*(Additional stock/optional live `.wants` observed on device — `bluetooth.target.wants/bluetooth.service`, `network-online.target.wants/NetworkManager-wait-online.service`, `multi-user.target.wants/wpa_supplicant.service`, `getty.target.wants/getty@tty1.service`, `swap.target.wants/postmarketos-zram-swap.service`, diagnostic `touchmon.service`, legacy `wlan0-up.service`, and `systemd-*` sockets/sysinit units — are preserved by the base distro or excluded as diagnostic/legacy.)*

---

## 4. `cand26-rootfs.tar.gz` v6 Cross-Check vs. v5 & Manifests

- **Archive path**: `/home/gregor/phone-second-life-data/mb010/cand-images/cand26-rootfs.tar.gz`
- **v6 Size**: `1,835,031` bytes
- **v6 SHA256**: `c381e626b01a8949fd04299f0e716f1fa935f67d702c55f52be71a5234fc493a`
- **Entry count**: `65` (`50` from v5 + `4` new directories + `4` new dconf files + `7` real `.wants` symlinks)
- **Cross-check vs. v5 (`313ebaa5...`)**:
  - `sha256sum -c` verified **23/23** original v5 regular files are **100% byte-identical** in v6 (`MINDSTORMS.nmconnection` untouched, `touch-bind.service` + `touch-bind.sh` `-rwxr-xr-x`, `s6sy761_core.ko` + `s6sy761_spi.ko` + `bcmdhd.ko`, `nftables.d/{10-usb0-ssh,20-gs101-forward,gs101-nat}.nft`, `seatd.service`, `90-touchscreen-power.rules`, `unudhcpd@usb0.service.d/route.conf`, `modules-load.d/*`, `sysctl.d/*`, `phoc.ini`, `01-text-scaling`, GSchema override).
  - `diff -rq --no-dereference` confirmed ONLY the new `dconf` files (`profile/user`, `db/local`, `local.d/00-no-lockscreen`, `local.d/locks/00-no-lockscreen`) and the two `.wants` symlink directories were added.
  - `tar -tvzf` verified all 7 `.wants` entries are stored as real symlinks (`lrwxrwxrwx`) with exact absolute targets.
  - Zero secrets added.
- **Manifests updated**:
  - `/home/gregor/phone-second-life-data/mb010/cand-images/SHA256SUMS`: appended v6 line (`c381e626...`), all historical lines preserved.
  - `/home/gregor/phone-second-life-data/mb010/cand-images/cand26/SHA256SUMS`: appended 4 new regular dconf file hashes; `sha256sum -c SHA256SUMS` passed `29/29 OK`.
  - [`Documentation/gs101/evidence/issue10-image/cand26-deployment-readiness.md`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue10-image/cand26-deployment-readiness.md): updated manifest row to v6 and added Section 3.5 (`dconf compile` recipe & `.wants` enablement).
