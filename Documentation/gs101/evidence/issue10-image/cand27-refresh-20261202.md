# `cand27` End-Image Overlay Refresh — Issue #14 BT-Init Fix & `text-scaling-factor=1.5` (Issue #10)

**Date**: 2026-12-02  
**Target Hardware**: Google Pixel 6 Pro (`raven`, Google Tensor GS101 SoC, hostname `mb010`)  
**Repo Base**: `main` @ `de25d3faf` (incorporating `fb772fa5b` and Issue #14 fix `de25d3faf`)  
**Live Kernel (read-only verified)**: `Linux mb010 7.3.0-rc6-gs101 #17 SMP PREEMPT Sat Nov 28 06:45:21 CET 2026 aarch64` (`cand26` normal boot pair, untouched)  
**Scope**: Offline refresh of the staged `cand27` overlay bundle under `/home/gregor/phone-second-life-data/mb010/cand-images/cand27/` (plus repacked `cand27-rootfs.tar.gz` and regenerated `SHA256SUMS`) and read-only SSH cross-verification against `mb010`. **Zero flash, zero reboot, zero kernel build, zero device writes.**

---

## 1. Honest Verification Hierarchy (Offline Bundle Refresh != Flash != Visual Acceptance)

| Layer | Status | Empirical Evidence |
| :--- | :---: | :--- |
| **Offline `cand27` Overlay Refresh** | **PASS** | All 4 changed/added regular files and 2 new systemd `.wants` symlinks staged in `cand27/`; `cand27/SHA256SUMS` regenerated and verified `31/31 OK`; `cand27-rootfs.tar.gz` repacked (`70` entries, `1,835,655` B). |
| **Repo Overlay Cross-Check (`Documentation/gs101/rootfs/`)** | **PASS** | `26/26` regular overlay files SHA256-identical, `9/9` systemd `.wants` symlinks target-identical, `0` mismatches; `dconf compile` independently verified deterministic (`22805d0c...`). |
| **Live Device Cross-Check (`user@172.16.42.1`, read-only SSH)** | **PASS (no live deploy needed)** | All 4 refreshed overlay files (`gs101-bt-init.service`, `gs101-bt-init.sh`, `01-text-scaling`, `etc/dconf/db/local`) and both `.wants` symlinks are already deployed and bit-identical on live `mb010`; `gs101-bt-init.service`, `touch-bind.service`, and `sshd.service` all `active`. Zero device writes executed. |
| **Kernel / Initramfs Images (`boot.img`, `vendor_boot.img`)** | **UNCHANGED** | Kept bit-identical to prior `cand27` and verified running `cand26` pair (`#17`). |
| **Device Flash (`cand27` final flash)** | **NOT EXECUTED (owner-gated)** | Awaits explicit owner authorization and physical fastboot window. |
| **Display `text-scaling-factor=1.5` Visual Acceptance** | **OPEN (owner-gated)** | Pending owner visual review on device (tracked under Issue #10). |

---

## 2. Diff: `cand27` Old (2026-12-01, `818987f80`) vs. `cand27` Refreshed (2026-12-02, `de25d3faf`)

### 2.1 Changed & Added Overlay Files (Regular Files)

| Relative Path | Change | Mode | SHA256 Before (`cand27` 2026-12-01) | SHA256 After (`cand27` 2026-12-02) | Repo & Live Match |
| :--- | :---: | :---: | :--- | :--- | :---: |
| `./etc/systemd/system/gs101-bt-init.service` | **ADDED** (#14) | `0644` | *(absent)* | `bddfbee5adf83500620ba016cf51e3961b2c2bbcedf4c9e7b83f46d3d47b1905` | Repo `==` Live `==` `cand27` |
| `./usr/local/bin/gs101-bt-init.sh` | **ADDED** (#14) | `0755` | *(absent)* | `96113d4b8b312ff6f88b39acca5db435d1035b14de453e7a3d837c7e838904ff` | Repo `==` Live `==` `cand27` |
| `./etc/dconf/db/local.d/01-text-scaling` | **UPDATED** (`fb772fa5b`, `1.3` -> `1.5`) | `0644` | `40a297222884ab1563bd9d019b76071cd171300b6fc8d78300548150ff406d3c` | `377ed5452e8e5a704b8febd6bc631e05b8fcbc556b93dd0206a5332dc8f774e4` | Repo `==` Live `==` `cand27` |
| `./etc/dconf/db/local` | **RECOMPILED** (`dconf compile`) | `0644` | `999bf484c70bf574b083df2e72ffdbd0f95f3f950253bb62fdef12f139314dbf` | `22805d0cfa67d82f8ff2fea31c3bec05d5db3d8d6b84454ec235ece311014869` | Repo `==` Live `==` `cand27` |

### 2.2 Added Systemd Enablement Symlinks (#14)

| Symlink Path | Change | Target | Repo & Live Match |
| :--- | :---: | :--- | :---: |
| `./etc/systemd/system/multi-user.target.wants/gs101-bt-init.service` | **ADDED** | `/etc/systemd/system/gs101-bt-init.service` | Exact match |
| `./etc/systemd/system/bluetooth.target.wants/gs101-bt-init.service` | **ADDED** | `/etc/systemd/system/gs101-bt-init.service` | Exact match |

### 2.3 Top-Level Depot Archive & Boot Pair Diff (`/home/gregor/phone-second-life-data/mb010/cand-images/`)

| Artifact | Size Before -> After (Bytes) | SHA256 Before (2026-12-01) | SHA256 After (2026-12-02) | Status |
| :--- | :---: | :--- | :--- | :--- |
| `cand27/boot.img` (`cand27-boot.img`) | `14,516,224` -> `14,516,224` | `4c172f54ef5280c3bd63337613fd909f6695ab1d2c777f9913e658f05ca3fcf9` | `4c172f54ef5280c3bd63337613fd909f6695ab1d2c777f9913e658f05ca3fcf9` | Unchanged (matches running `cand26` `#17`) |
| `cand27/vendor_boot.img` (`cand27-vendor_boot.img`) | `24,449,024` -> `24,449,024` | `1d3f3a7e2fa2759d656651673b2ea0c84d0f92c53ff9d3a2e4766d19f0424c9d` | `1d3f3a7e2fa2759d656651673b2ea0c84d0f92c53ff9d3a2e4766d19f0424c9d` | Unchanged (matches running `cand26` `#17`) |
| `cand27-rootfs.tar.gz` | `1,835,051` (`65` entries) -> `1,835,655` (`70` entries) | `3b5e69a1c4fec3484be4d40ff0ebe21dcf078de6d9b7238aeaa68846a15e1dc3` | `f71e04a9683578c9677d7e08048f88817b7593e0846f2d25033d891afe2a3c3f` | Repacked from refreshed `cand27/`; new line appended to `cand-images/SHA256SUMS` (history preserved) |
| `cand27/SHA256SUMS` | `29` entries -> `31` entries | `29/29 OK` | `31/31 OK` | Fully regenerated & verified |

### 2.4 Unchanged Files Retained in `cand27/SHA256SUMS` (27 of 31 Regular Files + 7 Existing `.wants` Symlinks)

All remaining 27 regular files in `cand27/SHA256SUMS` are byte-for-byte unchanged from the 2026-12-01 staging (`818987f80`):

- Boot pair (`2`): `boot.img` (`4c172f54...`), `vendor_boot.img` (`1d3f3a7e...`).
- Repo-tracked overlay files (`22`, all verified 100% SHA256-identical to `Documentation/gs101/rootfs/`):
  - `etc/NetworkManager/conf.d/90-mb010.conf` (`2cee69c7...`)
  - `etc/NetworkManager/system-connections/MINDSTORMS.nmconnection` (`d7501137...`, sanitized placeholder, zero PSK)
  - `etc/dconf/db/local.d/00-no-lockscreen` (`5172d9af...`)
  - `etc/dconf/db/local.d/locks/00-no-lockscreen` (`498593af...`)
  - `etc/dconf/profile/user` (`66d019d8...`)
  - `etc/modules-load.d/{bluetooth,gs101-gpu,gs101-touch,gs101-wifi}.conf` (`51ddb511...`, `0215da68...`, `19c78a4b...`, `1775c311...`)
  - `etc/nftables.d/{10-usb0-ssh,20-gs101-forward,gs101-nat}.nft` (`559cca69...`, `e6f60096...`, `ac062242...`)
  - `etc/phosh/phoc.ini` (`7af13439...`)
  - `etc/sysctl.d/{90-mb010-selfreset,99-gs101-nat}.conf` (`167ec0eb...`, `95cc5899...`)
  - `etc/systemd/system/{gs101-nat,seatd,touch-bind}.service` (`1c1773b8...`, `80216e69...`, `15703b93...`)
  - `etc/systemd/system/unudhcpd@usb0.service.d/route.conf` (`268cc630...`, `metric 900`)
  - `etc/udev/rules.d/90-touchscreen-power.rules` (`6586cb67...`)
  - `usr/local/bin/touch-bind.sh` (`a26d5a63...`, `0755`)
  - `usr/share/glib-2.0/schemas/00_org.gnome.desktop.interface.gschema.override` (`741f8ae7...`)
- Bundle-only out-of-tree `.ko` modules (`3`, untouched in `cand27/lib/modules/7.3.0-rc6-gs101/extra/`):
  - `bcmdhd.ko` (`6d3dc0a87fc83e1d34b81ec94782a16d80eb3c15e5be2e9733103e2d1b3a01c9`)
  - `s6sy761_core.ko` (`ed8a4358022a8273fa12b947246e2e28cc29e1d4cbd5367d2be2155b2f26c255`)
  - `s6sy761_spi.ko` (`0f0c4ef25a86d3bb9b8ff9d8afafcc344d9c70705d2e6d54898fa3e8b7f716af`)
- Existing `.wants` symlinks (`7`, all verified target-identical to `Documentation/gs101/rootfs/`): `multi-user.target.wants/{NetworkManager,gs101-nat,seatd,sshd,touch-bind,unudhcpd@usb0}.service` and `sysinit.target.wants/nftables.service`.

---

## 3. Deterministic `dconf` Verification & Live-Device Alignment

1. **Offline `dconf compile` determinism**:
   - Compiled `cand27/etc/dconf/db/local` directly from `cand27/etc/dconf/db/local.d` (`00-no-lockscreen`, `01-text-scaling` at `1.5`, `locks/00-no-lockscreen`), then re-ran `dconf compile` to a second temporary path:
     - `cand27/etc/dconf/db/local`: `22805d0cfa67d82f8ff2fea31c3bec05d5db3d8d6b84454ec235ece311014869` (`2,451` B)
     - Second compile verification: `22805d0cfa67d82f8ff2fea31c3bec05d5db3d8d6b84454ec235ece311014869` (`2,451` B)
     - Repo `Documentation/gs101/rootfs/etc/dconf/db/local`: `22805d0cfa67d82f8ff2fea31c3bec05d5db3d8d6b84454ec235ece311014869` (`2,451` B)
     - Live `mb010` `/etc/dconf/db/local` (read-only SSH): `22805d0cfa67d82f8ff2fea31c3bec05d5db3d8d6b84454ec235ece311014869` (`2,451` B)
2. **No live deployment required**:
   - Read-only SSH verification confirmed all 4 refreshed files and both `gs101-bt-init.service` `.wants` symlinks are already active and byte-identical on live `mb010`. No live changes were pushed.
3. **Fresh-rootfs module dependency note (transparency)**:
   - On live `mb010`, `gs101-bt-init.sh` reloads the patched `/lib/modules/7.3.0-rc6-gs101/extra/{hci_uart,btbcm}.ko` (`srcversion` `0A7A137871D151204D9ACAF` / `6BF58F86DEFE3C03A706A07`, hashes recorded in [`bluetooth-boot-regression-analysis-and-fix.md`](../issue14-bluetooth/bluetooth-boot-regression-analysis-and-fix.md)). Because `cand27/lib/modules/7.3.0-rc6-gs101/extra/` currently carries only `{bcmdhd,s6sy761_core,s6sy761_spi}.ko` (kept untouched per scope), extracting `cand27-rootfs.tar.gz` onto the existing `mb010` rootfs works immediately, whereas a clean from-scratch rootfs image requires those two patched BT `.ko` modules (or an updated initramfs build containing them).

---

## 4. Issue #14 Closure & Issue #10 Remaining Gates

- **Issue #14 (Bluetooth `hci0` DOWN at boot)**: **CLOSED** (`de25d3faf`, reboot-verified `PACKAGE_COMPLETE` — `gs101-bt-init.service` automatically reloads patched `btbcm`/`hci_uart` and brings `hci0` `UP RUNNING PSCAN`). Now fully incorporated into the `cand27` overlay bundle.
- **Issue #10 (Final Image)**: **REMAINS OPEN (owner-gated only)**:
  1. Final `cand27` flash requires an explicit owner-authorized fastboot window (`boot_a` + `vendor_boot_a` only; never touch `bootloader`, `modem`, `efs`, `persist`, `vbmeta`/`AVB`, or relock).
  2. Owner visual acceptance of `text-scaling-factor=1.5` on the device remains pending.

---

## 5. Hygiene & Secret Check

- Zero private keys, Wi-Fi PSKs, serial numbers, or device dumps added to the repository or `cand27` bundle (`MINDSTORMS.nmconnection` remains the repo-identical sanitized placeholder `d7501137...`).
- `cand27/SHA256SUMS` passed `sha256sum -c SHA256SUMS` (`31/31 OK`).
