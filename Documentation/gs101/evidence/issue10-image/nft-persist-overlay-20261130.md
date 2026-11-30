# Offline `nftables.d` Persistence Gap Closure & `cand26-rootfs.tar.gz` v3 Evidence (STEER 91 — Issue #10)

**Date**: 2026-11-30  
**Target Hardware**: Google Pixel 6 Pro (`raven`, Google Tensor GS101 SoC)  
**Scope**: Strictly offline repository overlay + staged rootfs archive v3 + manifest update (**zero device I/O**, zero flash, zero SSH, zero fastboot/adb).  
**Related Evidence**:
- [`nftables-ssh-accept-20261130.md`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue10-image/nftables-ssh-accept-20261130.md) (`b78b670c1`)
- [`cand26-deployment-readiness.md`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue10-image/cand26-deployment-readiness.md)
- [`cand26-v2-tarball.md`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue10-image/cand26-v2-tarball.md) (`17f0b84a7`)

---

## 1. Honest Verification Hierarchy (Flash != Boot != Visible Display)

- **Offline Packaging & Overlay Verification**: **PASS** (strictly offline; zero device interaction).
- **Flash Status**: **NOT EXECUTED** (offline packaging task only; `supervisor-debugshell-watch.service` untouched).
- **Boot / SSH Status**: **NOT VERIFIED IN THIS STEP** (device offline since `21:50:34 CET`; zero device I/O performed).
- **Visible Display Status**: **NOT VERIFIED IN THIS STEP** (no live boot or `grim` capture performed).

---

## 2. Persistence Gap Identified

1. In STEER 90 (`b78b670c1`), `/etc/nftables.d/10-usb0-ssh.nft` (SHA256 `559cca6941c1bf03e70f61b5ab3aa89708c6c12205830901b44805545e4bcc24`) was created and validated (`nft -c` `rc=0`) **only live on the device rootfs**.
2. Audit of `Documentation/gs101/rootfs/etc/nftables.d/` showed only `gs101-nat.nft` (`659` B, `6ba458c4...`), and `tar -tzf /home/gregor/phone-second-life-data/mb010/cand-images/cand26-rootfs.tar.gz` (v2, `dad22650...`, 33 entries) contained **no `etc/nftables.d/` directory at all** — neither `10-usb0-ssh.nft` nor `gs101-nat.nft` was packaged.
3. Consequently, re-applying the staged rootfs tarball or rewriting `userdata` would lose both inbound USB-SSH acceptance (`iifname "usb0" tcp dport 22 accept`) and persistent NAT masquerade rules (`/etc/nftables.d/gs101-nat.nft`).

---

## 3. Offline Fix Applied

### 3.1 Repository Rootfs Overlay
Added [`Documentation/gs101/rootfs/etc/nftables.d/10-usb0-ssh.nft`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/rootfs/etc/nftables.d/10-usb0-ssh.nft) (`0644`, `247` B, SHA256 `559cca6941c1bf03e70f61b5ab3aa89708c6c12205830901b44805545e4bcc24` — bit-for-bit identical to the STEER 90 live-validated file):

```nft
#!/usr/sbin/nft -f
# /etc/nftables.d/10-usb0-ssh.nft
# Permanent inbound SSH accept over USB CDC-NCM gadget interface (usb0)

table inet filter {
	chain input {
		iifname "usb0" tcp dport 22 accept comment "Accept SSH over USB gadget (usb0)"
	}
}
```

Existing [`Documentation/gs101/rootfs/etc/nftables.d/gs101-nat.nft`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/rootfs/etc/nftables.d/gs101-nat.nft) (`659` B, SHA256 `6ba458c4f1284a40e189bb46e9723d243c51da59b6c30da553bce63b95e66618`) was verified unchanged.

### 3.2 Staged Archive `cand26-rootfs.tar.gz` (v3) Regeneration & Byte-Identity Verification
- Extracted v2 (`dad226501527cf6e91833807e859e04dd470f280d99d433a706e1d2302106c98`, 33 entries) into a temporary reference directory and confirmed `diff -rq` against `cand-images/cand26/{etc,lib,usr}` returned `0` differences prior to adding `etc/nftables.d/`.
- Staged `etc/nftables.d/10-usb0-ssh.nft` (`0644`) and `etc/nftables.d/gs101-nat.nft` (`0644`) into `/home/gregor/phone-second-life-data/mb010/cand-images/cand26/etc/nftables.d/` (`0755`).
- Regenerated `/home/gregor/phone-second-life-data/mb010/cand-images/cand26-rootfs.tar.gz` (v3, `36` entries = `33` original entries + `./etc/nftables.d/` + 2 `.nft` files):
  - **v3 Size**: `1,832,223` bytes
  - **v3 SHA256**: `17e86ce714b4f2430bf305829d4bdc6e72d73014543896667e5c381be9e197a4`
- Extracted v3 and verified against v2:
  - `diff -rq` output: `Nur in /tmp/cand26-v3-check/etc: nftables.d.` (zero other changes).
  - `sha256sum -c` verified **12/12** original files from v2 are byte-identical in v3.
- Updated manifests:
  - `/home/gregor/phone-second-life-data/mb010/cand-images/SHA256SUMS`: preserved all historical lines verbatim and appended the v3 line (`17e86ce714b4f2430bf305829d4bdc6e72d73014543896667e5c381be9e197a4  cand26-rootfs.tar.gz`).
  - `/home/gregor/phone-second-life-data/mb010/cand-images/cand26/SHA256SUMS`: appended both `./etc/nftables.d/*.nft` hashes; `sha256sum -c SHA256SUMS` passed `16/16 OK`.
  - [`Documentation/gs101/evidence/issue10-image/cand26-deployment-readiness.md`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue10-image/cand26-deployment-readiness.md): updated the `cand26-rootfs.tar.gz` manifest row to v3 (`1,832,223` B, `17e86ce7...`).

---

## 4. Complete `tar -tzf` Listing of `cand26-rootfs.tar.gz` (v3 — 36 Entries)

```text
./
./usr/
./usr/share/
./usr/share/glib-2.0/
./usr/share/glib-2.0/schemas/
./usr/share/glib-2.0/schemas/00_org.gnome.desktop.interface.gschema.override
./etc/
./etc/dconf/
./etc/dconf/db/
./etc/dconf/db/local.d/
./etc/dconf/db/local.d/01-text-scaling
./etc/modules-load.d/
./etc/modules-load.d/gs101-touch.conf
./etc/sysctl.d/
./etc/sysctl.d/99-gs101-nat.conf
./etc/sysctl.d/90-mb010-selfreset.conf
./etc/systemd/
./etc/systemd/system/
./etc/systemd/system/gs101-nat.service
./etc/NetworkManager/
./etc/NetworkManager/system-connections/
./etc/NetworkManager/system-connections/MINDSTORMS.nmconnection
./etc/NetworkManager/conf.d/
./etc/NetworkManager/conf.d/90-mb010.conf
./etc/nftables.d/
./etc/nftables.d/10-usb0-ssh.nft
./etc/nftables.d/gs101-nat.nft
./etc/phosh/
./etc/phosh/phoc.ini
./lib/
./lib/modules/
./lib/modules/7.3.0-rc6-gs101/
./lib/modules/7.3.0-rc6-gs101/extra/
./lib/modules/7.3.0-rc6-gs101/extra/s6sy761_spi.ko
./lib/modules/7.3.0-rc6-gs101/extra/s6sy761_core.ko
./lib/modules/7.3.0-rc6-gs101/extra/bcmdhd.ko
```

---

## 5. Offline Static Validation & Checksums

- Host `nft` binary check: absent (`command -v nft` non-zero -> offline static review only; both exact SHA256 files were previously validated on target `nftables v1.1.7` via `nft -c -f /etc/nftables.nft` -> `rc=0` in STEER 90).
- Static structure check on both `.nft` files:
  - `Documentation/gs101/rootfs/etc/nftables.d/10-usb0-ssh.nft`: valid `#!/usr/sbin/nft -f` shebang, balanced braces (`2/2`), `247` bytes.
  - `Documentation/gs101/rootfs/etc/nftables.d/gs101-nat.nft`: valid `#!/usr/sbin/nft -f` shebang, balanced braces (`3/3`), `659` bytes.
- `gs101-nat.service` path & shell check:
  - `ExecStart` references `/etc/nftables.d/gs101-nat.nft` -> matches tarball path `./etc/nftables.d/gs101-nat.nft`.
  - `/etc/nftables.nft` (on rootfs) includes `/etc/nftables.d/*.nft` -> loads both `./etc/nftables.d/10-usb0-ssh.nft` and `./etc/nftables.d/gs101-nat.nft`.
  - `bash -n` on `gs101-nat.service` `ExecStart` and `ExecStop` shell commands: `OK` (`rc=0`).

### Verified SHA256 Summary

| Artifact | Size (Bytes) | SHA256 |
| :--- | :---: | :--- |
| `Documentation/gs101/rootfs/etc/nftables.d/10-usb0-ssh.nft` | 247 | `559cca6941c1bf03e70f61b5ab3aa89708c6c12205830901b44805545e4bcc24` |
| `Documentation/gs101/rootfs/etc/nftables.d/gs101-nat.nft` | 659 | `6ba458c4f1284a40e189bb46e9723d243c51da59b6c30da553bce63b95e66618` |
| `cand-images/cand26-rootfs.tar.gz` (v3) | 1,832,223 | `17e86ce714b4f2430bf305829d4bdc6e72d73014543896667e5c381be9e197a4` |
| `cand-images/cand26-rootfs.tar.gz` (v2, superseded) | 1,830,088 | `dad226501527cf6e91833807e859e04dd470f280d99d433a706e1d2302106c98` |
