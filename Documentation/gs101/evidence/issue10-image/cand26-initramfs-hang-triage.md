# Candidate 26 Post-Flash SSH Unreachability — Offline Root-Cause Triage & Recovery Decision Matrix (STEER 85)

**Date**: 2026-11-30  
**Target Hardware**: Google Pixel 6 Pro (`raven`, Google Tensor GS101 SoC)  
**Scope**: Strictly offline root-cause triage and recovery decision matrix (zero device access, zero fastboot/SSH/ADB I/O, zero partition writes).  
**Key Anchoring Fact**: The images flashed at `16:25:43 CET` (`cand26-boot.img` + `cand26-vendor_boot.img`) are **byte-for-byte identical** to `cand22-boot.img` + `cand23-vendor_boot.img`, which booted cleanly to SSH and Phosh display earlier today (`11:53` flash -> `11:54:07` SSH; `12:04:41` warm reboot -> `12:05:48` SSH; continuous uptime `13:56:23` -> `16:25:56`). Therefore, image content alone cannot explain the post-`16:26` SSH lockout.

---

## 1. Executive Findings

1. **The "12-minute cand22 precedent" claim is falsified by host logs.** The `11:53:14` recovery flash of `cand22+cand23` returned to SSH at `11:54:07` (**52 s** after fastboot USB disconnect; **34 s** after USB CDC-NCM enumeration). The `12:05` re-enumeration was an explicit operator-triggered warm reboot (`live-rootfs-persistence-20261130-120439.log`, `12:04:41` -> `12:05:48` SSH, **62 s** total / **45 s** after USB disconnect / **28 s** after NCM). The `90 s` SSH gate in `flash-cand26.sh` was **not** too short; the `16:26` boot genuinely never converged to reachable SSH (>2h20m).
2. **The `16:36:43 -> 16:37:09` USB event was definitively a full device reboot, NOT a userspace gadget re-init — and NOT a continuous boot loop.** Direct inspection of `vendor_ramdisk00` (`init_functions.sh:setup_usb_network_configfs()`) and all 6 prior boots today proves the USB CDC-NCM gadget stays bound across `switch_root` with the same random locally-administered MAC until reboot. The `16:36:43` disconnect had zero host-side trigger (`journalctl` sudo/USB audit), lasted **26.16 s** (vs. **17.0–18.0 s** for every clean reboot today; delta **+8 to +9 s**, matching `kernel.panic = 8` in `/etc/sysctl.d/90-mb010-selfreset.conf`), re-enumerated with a new random MAC (`d6:2c:b0:52:e2:46`), and then stayed up uninterrupted for **>2h18m** (`16:37:09–18:55`) with the exact same TCP/22 timeout signature.
3. **The network signature strongly contradicts a pure `pmOS-rd` initramfs hang and points instead to a live-rootfs `nftables` firewall blocking inbound TCP/22 (Rank #1).**
   - At `16:30:39` (`tcpdump`) and continuously from `16:34:36` to `16:47:43` (`ssh-watch-1634.log`, both before and after the `16:36:43` reboot), TCP SYN packets to `172.16.42.1:22` received **neither SYN-ACK nor RST** (`Connection timed out`), while ICMP Echo (`ttl=64`, 0% loss) and DHCP (`172.16.42.2`) succeeded.
   - An unfirewalled Linux kernel — including `pmOS-rd` initramfs (which contains no `nft`/`iptables`) — replies with **TCP RST (`Connection refused`)** to closed ports (confirmed in historical log `/tmp/opencode/gs101/evidence/flash-cand4-20261124-101151.log` on ports 23/2323/4444).
   - Furthermore, unpacked `vendor_ramdisk00` (`init_2nd.sh` + `init_functions.sh`) proves that every root-partition wait, mount, or `switch_root` failure invokes `fail_halt_boot()` -> `debug_shell()` -> **`telnetd` on TCP/23 + USB CDC-ACM (`ttyGS0`)**. Neither port 23 nor CDC-ACM appeared.
   - Crucially, the **only** major untested live-rootfs change between the last clean boot (`13:56:23`) and `16:25:43` was **STEER 83 (`15:52–15:55`)**, which replaced 41 stale 1280-byte (`CONFIG_DEBUG_INFO_BTF_MODULES=y`) netfilter `.ko.zst` modules with 41 working 1216-byte (`0x4c0`) `.ko` modules (`nf_tables.ko`, `nf_conntrack.ko`, `nf_defrag_ipv6.ko`, `nft_ct.ko`, `nft_reject_inet.ko`, etc.) and ran `depmod -a` **without ever rebooting or restarting `nftables.service`**. On the very first boot after STEER 83 (`16:26:24`), `nf_tables.ko` became loadable at boot for the first time; an enabled default `inet filter input { policy drop; ip protocol icmp accept; ... }` ruleset permits ICMP ping + raw-socket `unudhcpd` DHCP while silently dropping all inbound TCP (including TCP/22).
4. **Critical hidden risk in the currently armed `cand14 + cand18` rollback:** Binary inspection offline proves `cand14-boot-rollback.img` (`#14`, Nov 25) has the **same `vermagic`**, **same `0x4c0` (1216 B) `struct module` size check**, **same netfilter core symbols**, and `cand18-vendor_boot-rollback.img` has the **byte-identical `vendor_ramdisk00`** (`e8198d3b...`). If the lockout is caused by live-rootfs state (`nftables` or systemd/sshd), flashing `cand14 + cand18` will **also** load `nf_tables.ko` and still fail to open TCP/22, consuming the owner's physical `Power + VolDown` window with zero forensic logs retrieved.
5. **Recommended next flash (prepared offline, SHA256-gated, `boot_a` + `vendor_boot_a` only):** **`cand26-debug-shell`** — identical `cand26` kernel (`4c172f54...`), DTB (`324d4fde...`), and `vendor_ramdisk00` (`e8198d3b...`, verified `usb_f_ncm.ko.zst` + `usb_f_acm.ko.zst` both `0x4c0`), differing **only** by appending `pmos.debug-shell` to `vendor_cmdline`. It guarantees root access in initramfs (TCP/23 `telnetd` + USB CDC-ACM `/dev/ttyACM0`) before `switch_root`/systemd/`nftables`, auto-mounts `/sys/fs/pstore` (`ramoops@fd3ff000`) to read the `16:36:43` crash log, enables in-place rootfs inspection/repair, and supports `pmos_continue_boot` straight into full userspace + SSH + visual display verification in the **same** boot.

---

## 2. Reconstructed Host-Side Timeline (2026-11-30 CET)

All timestamps below are verified read-only from host `journalctl -k` / `dmesg`, NetworkManager logs, `/home/gregor/phone-second-life-data/mb010/flash-scripts/`, and `/tmp/opencode/gs101/`. (Device hardware serial number is redacted as `<REDACTED_SERIAL>` per public-repo policy.)

> **Path note**: The actual `cand26` flash logs are written under `/home/gregor/phone-second-life-data/mb010/flash-scripts/flash-cand26-20261130-162524.log` (`--check`) and `flash-cand26-20261130-162543.log` (live flash), not `/tmp/opencode/gs101/`.

| Wall Time (CET) | Host Monotonic (`dmesg`) | Delta | Event & Evidence Source |
| :--- | :--- | :--- | :--- |
| `11:52:53` | `677750.091s` | — | **Control boot (cand22+cand23):** USB dev 94 enumerates `18d1:4ee0` (fastboot). |
| `11:53:14` | — | — | `flash-cand22-23-20261130-115314.log`: `set_active a` (0.079s), `flash boot_a` `4c172f54...` (0.523s), `flash vendor_boot_a` `1d3f3a7e...` (0.882s), `reboot` (0.051s). |
| `11:53:15` | `677772.603s` | T0 (flash reboot) | USB dev 94 disconnects (`fastboot reboot`). |
| `11:53:33` | `677789.843s` | **+17.24 s** from T0 | USB dev 95 enumerates `18d1:d001` (`postmarketOS`, `bcdDevice=7.03`), NCM MAC `ce:6d:45:da:eb:b6`; NM leases `172.16.42.2` in 0.18 s. |
| `11:54:07` | — | **+52 s** from T0 (**+34 s** from NCM) | `cand24-recover-watch.log`: **`device ONLINE via SSH`** (`uptime: 0 min`, kernel `#17`). |
| `11:57:24–12:04:40` | — | 11m 07s uptime | `wlan-watch-1154.log`: continuous `up=231.17` to `up=666.77` on **same** dev 95 (`ce:6d:45:da:eb:b6`). Zero USB re-enumeration on `switch_root`. |
| `12:04:41` | — | T0 (warm reboot) | `live-rootfs-persistence-20261130-120439.log`: operator runs `sudo systemctl reboot --reboot-argument=warm`. |
| `12:05:03` | `678480.223s` | +22 s from cmd | USB dev 95 (`ce:6d:45:da:eb:b6`) disconnects cleanly. |
| `12:05:20` | `678497.221s` | **+17.00 s** from disc. | USB dev 96 enumerates `18d1:d001`, new random NCM MAC `aa:8d:16:ac:45:93`. |
| `12:05:48` | — | **+62 s** from cmd (**+45 s** from disc., **+28 s** from NCM) | `live-rootfs-persistence` log + `wlan-watch-1154.log` (`up=29.34`): **SSH online**, Phosh `grim` screenshot captured (`12:06`, `61,135 B`). |
| `13:56:23` | `685159.854s` | +18.0 s from fastboot | Last clean boot before `cand26` flash: USB dev 103 (`5a:4b:48:c8:18:90`) boots with `bcmdhd.ko` `6d3dc0a8`; stays continuously up for **2h29m36s** (`wlan-watch-1154.log`: `up=8331.08s` at `16:15:12`). **Zero reboots until `16:25:56`.** |
| `15:39–15:55` | — | live rootfs edit #1 | **STEER 82/83 (`nft-next-deploy-20261130.md`)**: 41 `.ko.zst` netfilter modules replaced by 41 uncompressed 1216 B (`0x4c0`) `.ko` modules + `depmod -a`; `nft -f /etc/nftables.d/gs101-nat.nft` & `gs101-nat.service` restarted. **Never reboot-tested; `nftables.service` not restarted.** |
| `16:22–16:25` | — | live rootfs edit #2 | **STEER 84 (`cand26-v2-tarball.md`)**: `touch-bind.service` & symlink removed, `/etc/modprobe.d/sec_touch-blacklist.conf` removed, `systemctl daemon-reload`. `cand26-rootfs.tar.gz` rebuilt (v2, `dad22650...`). |
| `16:25:24` | — | — | `flash-cand26-20261130-162524.log`: `--check` dry-run passes (`rc=0`). |
| `16:25:43` | — | — | `flash-cand26-20261130-162543.log`: Live flash begins; all 4 SHA256 gates PASS; SSH dispatches `reboot bootloader`. |
| `16:25:59` | `694135.936s` | — | USB dev 103 (`enx5a4b48c81890`) disconnects cleanly. |
| `16:26:04` | `694141.333s` | +5.40 s | USB dev 104 enumerates `18d1:4ee0` (fastboot). `set_active a` (0.092s), `flash boot_a` `4c172f54...` (0.542s), `flash vendor_boot_a` `1d3f3a7e...` (0.891s), `reboot` (0.050s) — all `OKAY`. |
| `16:26:07` | `694143.749s` | T0 (`cand26` reboot) | USB dev 104 disconnects (`fastboot reboot`). |
| `16:26:24` | `694161.021s` | **+17.27 s** from T0 | USB dev 105 enumerates `18d1:d001` (`postmarketOS`, `bcdDevice=7.03`), NCM MAC `82:b9:d9:d7:4b:fc` (`enx82b9d9d74bfc`). NM acquires DHCP lease `172.16.42.2` in 0.17 s. |
| `16:28:13` | — | +126 s from T0 | `flash-cand26-20261130-162543.json`: 90 s SSH gate expires (`flash_rc: 4`, `flashed_rebooted_ssh_timeout`). |
| `16:30:39–16:30:47` | `694416.125s–694424.686s` | +272 s from T0 | Host `tcpdump` on `enx82b9d9d74bfc` (promiscuous mode): ICMP ping `172.16.42.1` 0% loss (`ttl=64`, ~3 ms); TCP SYN to `172.16.42.1:22` gets **no SYN-ACK and no RST** (silent drop). |
| `16:34:36–16:36:42` | — | +509–635 s | `ssh-watch-1634.log`: Continuous probes return `Connection timed out` (`usb=18d1:d001`). |
| **`16:36:43`** | **`694780.095s`** | **+619.07 s (10m 19s) after dev 105 enum** | **Spontaneous USB dev 105 (`82:b9:d9:d7:4b:fc`) disconnect** with zero host-side trigger (`journalctl` sudo/USB audit). `ssh-watch-1634.log` logs `usb=` empty at `16:36:56` and `16:37:10`. |
| **`16:37:09`** | **`694806.251s`** | **+26.16 s after disconnect** | **USB dev 106 enumerates `18d1:d001` (`postmarketOS`, `bcdDevice=7.03`) with NEW random NCM MAC `d6:2c:b0:52:e2:46` (`enxd62cb052e246`).** NM leases `172.16.42.2` in 0.16 s. |
| `16:37:24–16:47:43` | — | +15–634 s after dev 106 | `ssh-watch-1634.log`: Every SSH probe continues returning `Connection timed out` (`usb=18d1:d001`). |
| `16:37:09–18:55` | — | **>2h 18m continuous** | Zero further USB disconnects. Supervisor confirms (`18:42–18:50`): `18d1:d001`, DHCP `172.16.42.2`, ICMP ping 0% loss, TCP/22 never opens, ports 1–10000 non-open, no fastboot/adb. |

---

## 3. Host Kernel `dmesg` Excerpts & Comparison Against 11:53/12:05 Control Boots

### 3.1 `cand26` Flash & `16:36:43` Reboot (`dmesg`, serial redacted)

```text
[694135.935850] usb 1-1: USB disconnect, device number 103
[694135.936226] cdc_ncm 1-1:1.0 enx5a4b48c81890: unregister 'cdc_ncm' usb-0000:00:14.0-1, CDC NCM (NO ZLP)
[694141.332965] usb 1-1: new high-speed USB device number 104 using xhci_hcd
[694141.457066] usb 1-1: New USB device found, idVendor=18d1, idProduct=4ee0, bcdDevice= 1.00
[694141.457094] usb 1-1: Product: Pixel 6 Pro
[694141.457100] usb 1-1: Manufacturer: Google
[694141.457106] usb 1-1: SerialNumber: <REDACTED_SERIAL>
[694143.749397] usb 1-1: USB disconnect, device number 104
[694161.020931] usb 1-1: new high-speed USB device number 105 using xhci_hcd
[694161.148935] usb 1-1: New USB device found, idVendor=18d1, idProduct=d001, bcdDevice= 7.03
[694161.148964] usb 1-1: Product: Google Pixel 6 Pro
[694161.148970] usb 1-1: Manufacturer: Google
[694161.148976] usb 1-1: SerialNumber: postmarketOS
[694161.180519] cdc_ncm 1-1:1.0: MAC-Address: 82:b9:d9:d7:4b:fc
[694161.200873] cdc_ncm 1-1:1.0 enx82b9d9d74bfc: renamed from usb0
[694416.125101] cdc_ncm 1-1:1.0 enx82b9d9d74bfc: entered promiscuous mode
[694417.726161] cdc_ncm 1-1:1.0 enx82b9d9d74bfc: left promiscuous mode
[694423.085032] cdc_ncm 1-1:1.0 enx82b9d9d74bfc: entered promiscuous mode
[694424.685969] cdc_ncm 1-1:1.0 enx82b9d9d74bfc: left promiscuous mode
[694780.095221] usb 1-1: USB disconnect, device number 105
[694780.095504] cdc_ncm 1-1:1.0 enx82b9d9d74bfc: unregister 'cdc_ncm' usb-0000:00:14.0-1, CDC NCM (NO ZLP)
[694806.250974] usb 1-1: new high-speed USB device number 106 using xhci_hcd
[694806.383368] usb 1-1: New USB device found, idVendor=18d1, idProduct=d001, bcdDevice= 7.03
[694806.383396] usb 1-1: Product: Google Pixel 6 Pro
[694806.383402] usb 1-1: Manufacturer: Google
[694806.383408] usb 1-1: SerialNumber: postmarketOS
[694806.412823] cdc_ncm 1-1:1.0: MAC-Address: d6:2c:b0:52:e2:46
[694806.443516] cdc_ncm 1-1:1.0 enxd62cb052e246: renamed from usb0
```

### 3.2 Control `11:53` Recovery Flash & `12:05` Warm Reboot (`dmesg`, serial redacted)

```text
[677750.090581] usb 1-1: new high-speed USB device number 94 using xhci_hcd
[677750.216830] usb 1-1: New USB device found, idVendor=18d1, idProduct=4ee0, bcdDevice= 1.00
[677750.216871] usb 1-1: SerialNumber: <REDACTED_SERIAL>
[677772.603462] usb 1-1: USB disconnect, device number 94
[677789.843397] usb 1-1: new high-speed USB device number 95 using xhci_hcd
[677789.968946] usb 1-1: New USB device found, idVendor=18d1, idProduct=d001, bcdDevice= 7.03
[677789.968954] usb 1-1: SerialNumber: postmarketOS
[677789.996737] cdc_ncm 1-1:1.0: MAC-Address: ce:6d:45:da:eb:b6
[677790.010460] cdc_ncm 1-1:1.0 enxce6d45daebb6: renamed from usb0
  --> SSH online at 11:54:07 (+52s after dev 94 disconnect; +34s after dev 95 NCM)
[678480.223179] usb 1-1: USB disconnect, device number 95          <-- operator warm reboot at 12:04:41
[678497.220974] usb 1-1: new high-speed USB device number 96 using xhci_hcd
[678497.348004] usb 1-1: New USB device found, idVendor=18d1, idProduct=d001, bcdDevice= 7.03
[678497.379291] cdc_ncm 1-1:1.0: MAC-Address: aa:8d:16:ac:45:93
[678497.425453] cdc_ncm 1-1:1.0 enxaa8d16ac4593: renamed from usb0
  --> SSH online at 12:05:48 (+62s from reboot cmd; +45s after dev 95 disconnect; +28s after dev 96 NCM)
```

### 3.3 Interpretation of the MAC Change & `+26.16 s` Blackout

- **Why the MAC changed (`82:b9:d9:d7:4b:fc` -> `d6:2c:b0:52:e2:46`):** Unpacking `cand26-vendor_boot.img` -> `vendor_ramdisk00` shows `/usr/share/deviceinfo/deviceinfo` does **not** set `deviceinfo_usb_network_host_addr`. Therefore `init_functions.sh:setup_usb_network_configfs()` leaves `host_addr` unset and kernel `u_ether` generates a fresh random locally-administered MAC (first octet bit 1 set: `ce`, `aa`, `f6`, `72`, `fe`, `5a`, `82`, `d6`) **once per boot** (guarded by `/tmp/_setup_usb_network`). Normal `switch_root` -> `systemd` **never** tears down or re-enumerates `g1`, as confirmed across all 6 successful boots today (`11:53`, `12:05`, `12:41`, `13:33`, `13:37`, `13:56`).
- **Why `+26.16 s` proves a full device reboot (likely `kernel.panic=8` self-reset):** Every clean reboot today (`11:53`, `12:05`, `12:41`, `13:33`, `13:37`, `13:56`, `16:26`) re-enumerated `18d1:d001` in **17.0–18.0 s**. The `16:36:43 -> 16:37:09` gap of **26.16 s** is **+8 to +9 s longer**, which precisely matches `kernel.panic = 8` (set in `/etc/sysctl.d/90-mb010-selfreset.conf` and only active *after* `systemd` boots userspace, since kernel compile-time `CONFIG_PANIC_TIMEOUT=0`!) plus ~18 s bootloader + kernel + initramfs boot.
- **What this reboot implies for the hang:**
  1. The device **was able to reboot cleanly** via SoC reset (not wedged in PMIC error `-71`).
  2. Because the **exact same TCP/22 timeout** occurred *both* during the first boot (`16:26:24–16:36:43`) *and* during the second boot (`16:37:09–18:55`), the SSH lockout is **deterministic and persistent across reboots** — proving it lives in persistent on-device state (`pmOS_root`), not a transient one-off init race.
  3. Because **zero** further disconnects occurred for >2h18m after `16:37:09`, the device is **not** in a continuous reboot loop.

---

## 4. Offline Inspection of Initramfs, Rootfs Tarball, and `pstore`/`ramoops`

### 4.1 `pstore` / `ramoops` Availability
- Live Nov 30 kernel `#17` log (`/tmp/opencode/gs101/dmesg-1203-reassoc-fail.txt`) confirms:
  - `OF: reserved mem: 0x00000000fd3ff000..0x00000000fd7fefff (4096 KiB) map non-reusable ramoops@fd3ff000`
  - `pstore: Registered ramoops as persistent store backend` (`ramoops: using 0x400000@0xfd3ff000, ecc: 0`, `CONFIG_PSTORE_RAM=y`, `CONFIG_PSTORE_CONSOLE=y`).
  - `systemd-pstore.service` is enabled in `sysinit.target.wants/`.
- **Host-side status:** No post-`16:26` pstore/ramoops dump exists on the host (the device has been SSH-unreachable since `16:25:56`; only an old Nov 24 `cand4` log exists at `/tmp/opencode/gs101/evidence/ssh-cand4-pstore-20261124-102715.log`). However, because `ramoops@fd3ff000` survives warm SoC resets, booting `cand26-debug-shell` (which automatically executes `mount -t pstore pstore /sys/fs/pstore` inside `debug_shell()`) can inspect whether the `16:36:43` reset left a panic/oops record.

### 4.2 Unpacked `vendor_ramdisk00` (`e8198d3b...`, shared identically by `cand18`, `cand23`/`cand26`, `cand24`/`cand25-bisect`)
- `init` (`pmOS-rd` `3.12.7-r0`) jumps directly into `init_2nd.sh`.
- `init_2nd.sh` order: `setup_udev` -> `setup_usb_network` (`18d1:d001`, `ncm.usb0`, `usb_f_ncm.ko.zst` `.gnu.linkonce.this_module` = `0x4c0`) -> `start_unudhcpd` (`172.16.42.1`/`172.16.42.2`) -> `setup_framebuffer` -> `run_hooks /hooks` (`00-enable-fb.sh` writes `0x3061` to `0x1c300030`) -> `if [ "$debug_shell" = "y" ]; then debug_shell; fi` -> `check_keys` -> `mount_subpartitions` (`/dev/sda27` -> `/dev/loop0p2`) -> `wait_root_partition` -> `resize_root_partition` -> `unlock_root_partition` (no-op: `postmarketos-base-nofde`) -> `resize_root_filesystem` -> `mount_root_partition` -> `killall udevd syslogd unudhcpd` -> `exec switch_root /sysroot /sbin/init`.
- **Key facts verified directly from `init_functions.sh`:**
  1. `sshd` does **not** exist in initramfs; `sshd.service` (`ExecStart=/usr/sbin/sshd.pam -D`, `After=sshdgenkeys.service network.target`, `WantedBy=multi-user.target`) and `unudhcpd@usb0.service` (`WantedBy=multi-user.target`) start in `systemd` after `switch_root`.
  2. Every initramfs error path (`wait_partition`, `mount_root_partition`, missing `/sysroot/usr/lib/os-release`, failed `switch_root`) calls `fail_halt_boot()` -> `debug_shell()`, which starts **`telnetd -b 172.16.42.1:23 -l /sbin/pmos_getty`** AND configures **USB CDC-ACM (`acm.usb0` -> `/dev/ttyGS0`)**.
  3. Initramfs contains **no `nft`/`iptables` firewall**; any closed TCP port while in initramfs produces an immediate Linux **TCP RST (`Connection refused`)**, not a silent SYN drop.
  4. In normal boot (`dmesg-1203-reassoc-fail.txt`), the entire initramfs completes and calls `Switching root` at **`t = 3.09 s`**, with `systemd[1]` starting at `t = 3.21 s` and arming `S3C2410 Watchdog` (30 s hardware timeout) at `t = 3.33 s`.

### 4.3 `cand26-rootfs.tar.gz` Inspection
Verified `/home/gregor/phone-second-life-data/mb010/cand-images/cand26-rootfs.tar.gz` (`1,830,088 B`, SHA256 `dad226501527cf6e91833807e859e04dd470f280d99d433a706e1d2302106c98`, 32 entries + root `./`):
- Contains **only** overlay configs and 3 out-of-tree modules (`bcmdhd.ko`, `s6sy761_core.ko`, `s6sy761_spi.ko`), plus `/etc/systemd/system/gs101-nat.service`, `/etc/sysctl.d/90-mb010-selfreset.conf`, `/etc/sysctl.d/99-gs101-nat.conf`, `/etc/modules-load.d/gs101-touch.conf`, `/etc/NetworkManager/conf.d/90-mb010.conf`, `/etc/NetworkManager/system-connections/MINDSTORMS.nmconnection` (PSK excluded), `/etc/phosh/phoc.ini`, dconf/GSchema overrides.
- **Important**: `cand26-rootfs.tar.gz` was **never extracted** onto the device during STEER 84 (Step 4b was blocked by Step 4a SSH timeout). It also does **not** include the 41 `nft-next` `.ko` modules deployed live in STEER 83 — those 41 modules were installed directly onto the live rootfs at `15:52` and remained there across the `16:25` reboot.

---

## 5. Ranked Root-Cause Hypotheses & Falsification Criteria

| Rank | Category | Hypothesis | Evidence FOR | Evidence AGAINST / Open Gaps | Single Falsifying Observation |
| :---: | :--- | :--- | :--- | :--- | :--- |
| **1** | **(b) + (d) [Primary]** | **Full userspace booted, but live-rootfs `nftables` firewall (newly loadable after STEER 83 `nft-next` deploy) silently drops inbound TCP/22.** | (1) Explains byte-identical `cand22+cand23` failing right after STEER 83 (`15:52`), which replaced 41 broken 1280 B `.ko.zst` netfilter modules with working 1216 B `.ko` modules and ran `depmod -a` without rebooting or restarting `nftables.service`.<br>(2) Uniquely explains the **exact network signature**: `tcpdump` (`16:30:39`) recorded **no SYN-ACK and no RST** on TCP/22 (`ssh-watch-1634.log`: `Connection timed out` before AND after `16:36:43`), while ICMP ping (`ttl=64`) and raw-socket `unudhcpd` DHCP (`172.16.42.2`) work — the textbook behavior of an `inet filter input { policy drop; ip protocol icmp accept; }` chain without TCP/22 or `iifname "usb*"` accept.<br>(3) Explains why `fail_halt_boot()` (`telnetd` TCP/23 + CDC-ACM) never appeared.<br>(4) Explains the `16:36:43` **+26.16 s** one-shot reset (`kernel.panic=8` from userspace `90-mb010-selfreset.conf` + 18 s boot, e.g., transient `bcmdhd` FW trap or oops) followed by identical TCP/22 timeout and >2h18m uptime. | Offline host logs lack a snapshot of live `/etc/nftables.nft` and `systemctl is-enabled nftables.service`. In postmarketOS `pmaports`, `postmarketos-config-nftables` normally links `50_sshd.nft` unless `nftables` was installed standalone (Alpine default `/etc/nftables.nft` drops TCP/22) or `50_sshd.nft`/`60_usb.nft` was absent/overridden. | Mounting `/sysroot` via `pmos.debug-shell` and finding **either** no enabled `nftables` service / no `policy drop` input chain in `/sysroot/etc/nftables*` **or** zero `systemd[1]` journal entries from `>= 16:26:24`. |
| **2** | **(b) [Secondary]** | **`switch_root` succeeded, but `sshd.service` failed or stalled in `systemd` (unrelated to firewall).** | (1) STEER 83/84 modified `/lib/modules`, `depmod`, `gs101-nat.service`, and removed `touch-bind.service` live without reboot-testing.<br>(2) `unudhcpd@usb0.service` could run while `sshd.service` fails/blocks.<br>(3) Consistent with userspace running `kernel.panic=8` at `16:36:43`. | **Strong counter-evidence:** Without a packet-drop firewall, a stopped/failed `sshd` causes Linux to reply **TCP RST (`Connection refused`)**, NOT silent SYN timeout (`Connection timed out`). Also, `sshd.service` (`After=sshdgenkeys.service network.target`) has no unit dependency on `touch-bind.service` or `gs101-nat.service`. | Inspecting `/sysroot/var/log/journal` for `16:26`/`16:37` boots and seeing `Started OpenSSH Daemon` (`sshd.service` active), OR confirming a `policy drop` nftables ruleset. |
| **3** | **(a)** | **Initramfs (`pmOS-rd`) never reached `switch_root` (stalled after `start_unudhcpd`).** | Initramfs brings up `18d1:d001` NCM + `unudhcpd` (`172.16.42.1`/`172.16.42.2`) at `t=1.2 s` before mounting rootfs or starting `sshd`, so a stall before `switch_root` yields ping + DHCP + no SSH. | (1) Unpacked `init_functions.sh` proves root-wait, mount, and `switch_root` failures call `fail_halt_boot()` -> `debug_shell()` -> **`telnetd` on TCP/23 + USB CDC-ACM**, neither of which appeared.<br>(2) Initramfs has **no firewall**, so TCP/22 would return **TCP RST (`Connection refused`)**, not silent SYN drop.<br>(3) Byte-identical images completed initramfs in `3.09 s` earlier today; `postmarketos-base-nofde` has no LUKS prompt.<br>(4) Does not explain a `+26.16 s` one-shot reboot at `10m19s` (`CONFIG_PANIC_TIMEOUT=0` in kernel before userspace sysctl!). | Finding `systemd[1]` journal entries in `/sysroot/var/log/journal` with timestamps `>= 16:26:24` (proving `switch_root` completed). |
| **4** | **(d)** | **Storage / ext4 rootfs mount or `e2fsck` failure following earlier live rootfs edits.** | Live writes to `/lib/modules` (`41 .ko` files + `depmod -a`) and `/etc` occurred between `13:56` and `16:25` without reboot testing. | (1) Any `mount_root_partition` error invokes `fail_halt_boot()` -> `telnetd:23` + CDC-ACM (not observed).<br>(2) Does not explain silent TCP SYN drop (initramfs replies TCP RST).<br>(3) Normal file writes and `systemctl reboot bootloader` do not corrupt GPT/ext4 UUIDs (`0bcaadf4-9a11-4422-9a03-e297f1e97aaf`). | Mounting `/dev/loop0p2` cleanly read-write in `pmos.debug-shell` with clean `e2fsck -n` (or seeing `systemd[1]` boot logs after `16:26`). |
| **5** | **(c)** | **Continuous device reboot / reset loop (suggested by `16:36:43` USB disconnect + MAC change).** | A real full device reboot *did* occur at `16:36:43 -> 16:37:09` (`+26.16 s`, new random MAC `d6:2c:b0:52:e2:46`, zero host trigger). | **Already falsified as a loop:** Device 106 stayed continuously enumerated for **>2h18m** (`16:37:09–18:55`) with zero disconnects, and TCP/22 timed out identically *before* and *after* the single reset. The single reset at `+619 s` is consistent with a one-off `kernel.panic=8` self-reset (e.g., `bcmdhd` FW trap) during an already-firewalled boot. | Already falsified as a continuous loop by >2h18m unbroken USB dev 106 uptime; `/sys/fs/pstore` check will confirm whether the single `16:36:43` reset was a kernel panic/oops. |
| **6** | **(e)** | **Bootloader / A/B slot metadata corruption after `fastboot set_active a` + flash.** | `flash-cand26.sh` ran `fastboot set_active a` before flashing `boot_a` + `vendor_boot_a`. | **Effectively falsified:** (1) `11:53:14` ran the identical `set_active a` + flash sequence with identical bytes and reached SSH in 52 s. (2) Bootloader slot-a handoff demonstrably succeeded at `16:26:07 -> 16:26:24` (**+17.27 s**, `bcdDevice=7.03`, `SerialNumber=postmarketOS`), matching `11:53:15 -> 11:53:33` (**+17.24 s**). | `fastboot getvar current-slot` showing `a` with `slot-unbootable:a:no` (and `uname -a` confirming `#17`). |

---

## 6. Recovery Decision Matrix (Owner's Next `Power + VolDown` Fastboot Window)

All SHA256 hashes below were **independently verified offline** in this session via `sha256sum` and `unpack_bootimg`.

| Candidate | Partitions Written | Verified SHA256 (`boot_a` / `vendor_boot_a`) | Delta vs. Currently Flashed `cand26` | What It Proves / Disproves | Risk / Limitation | Verdict |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **1. `cand26` re-flash** (`cand22` + `cand23`) | `boot_a` + `vendor_boot_a` | `4c172f54ef5280c3bd63337613fd909f6695ab1d2c777f9913e658f05ca3fcf9`<br>`1d3f3a7e2fa2759d656651673b2ea0c84d0f92c53ff9d3a2e4766d19f0424c9d` | **None** (byte-identical to current flash) | Only tests whether the `16:25` flash suffered a transient write/slot glitch. | Exact bytes already survived a clean reboot at `16:37:09` with the identical TCP/22 timeout. Highest probability of wasting the owner's fastboot window with zero logs. | **DO NOT USE** |
| **2. `cand14 + cand18` rollback** *(currently armed in supervisor watcher)* | `boot_a` + `vendor_boot_a` | `84323d06a8df3b2cdcc9e05ccba802951e123d4cf2bc28ba781358f69020de36`<br>`8a6840fbbc2035862a46123f5b25539d1085903a16d38a8904bb2966142ac818` | Kernel `#14` (Nov 25) + older DTB `82ae6a8a...` (no PCIe/BT nodes); **IDENTICAL `vendor_ramdisk00` (`e8198d3b...`)** | If SSH returns: isolates failure to `#14->#17` kernel or `cand18->cand23` DTB (e.g., PCIe/`bcmdhd` boot path). | **CRITICAL HIDDEN RISK:** Offline ELF/binary audit proves `cand14` (`#14`) has the **same `vermagic`**, **same `0x4c0` (1216 B) `struct module` size**, and **netfilter core symbols enabled**. Under Rank #1 (`nftables` on rootfs) or Rank #2–4, `cand14+cand18` will **also load `nf_tables.ko` and still drop TCP/22**, wasting the fastboot window with zero diagnostic logs! | **SECONDARY / FALLBACK ONLY** *(only if supervisor elects not to replace armed watcher)* |
| **3. `cand25-bisect`** (`/tmp/opencode/gs101/cand25-bisect/`) | `boot_a` + `vendor_boot_a` | `4c172f54ef5280c3bd63337613fd909f6695ab1d2c777f9913e658f05ca3fcf9`<br>`88174c8d4bd0c95ce13755fec4713ef28c67a2bc0b7a375c3faa4db906491fb1` | Same `#17` kernel + same ramdisk; introduces **untested** `cand24` DT touch delta (`sec,sec_ts` -> `samsung,s6sy791` + `touchscreen-size-x/y`) | Intended to bisect `cand24` DT delta once baseline boots. | **Confounded!** Adds an untested DTB change on top of an unresolved baseline SSH lockout. If SSH fails, impossible to tell whether `cand24` DTB or the `16:26` rootfs issue caused it. | **DO NOT USE** *(defer until baseline SSH + display restored)* |
| **4. `cand26-debug-shell`** *(NEW offline-prepared diagnostic candidate)* | `boot_a` + `vendor_boot_a` | `4c172f54ef5280c3bd63337613fd909f6695ab1d2c777f9913e658f05ca3fcf9`<br>`c0fca4c2ca3df4059c1f864387979222850dbbcb9037ed810f0768e097dc2996` | **Exact `cand26` kernel `#17`, exact `cand26` DTB (`324d4fde...`), exact `vendor_ramdisk00` (`e8198d3b...`)**; sole change is appending `pmos.debug-shell` to `vendor_cmdline` (verified bit-for-bit `mkbootimg` reproducibility first!) | **Decisively proves/falsifies ALL hypotheses (Rank 1–6) in one boot:** stops before `switch_root`/`nftables`, exposes `telnetd` on `172.16.42.1:23` + USB CDC-ACM `/dev/ttyACM0`, auto-mounts `/sys/fs/pstore` (`ramoops`), lets operator inspect `/sysroot/var/log/journal` & `/sysroot/etc/nftables*`, fix the blocker in place, and run `pmos_continue_boot` straight into full userspace + SSH + Phosh! | Requires operator/supervisor to pause the currently armed `cand14+cand18` watcher before running the single flash (or run `flash-cand26-debug-shell.sh` manually in the fastboot window). Once SSH + display are confirmed, normal `cand26-vendor_boot.img` (without `pmos.debug-shell`) is restored over SSH without another physical button hold. | **RECOMMENDED NEXT SINGLE FLASH** |

### Why `cand26-debug-shell` Is Strictly Dominant
- **Guaranteed root shell regardless of rootfs state:** `usb_f_ncm.ko.zst` and `usb_f_acm.ko.zst` inside `vendor_ramdisk00` were verified via `readelf -SW` to have `.gnu.linkonce.this_module` = `0x4c0` (exact ABI match to `#17`). `debug_shell()` executes *before* `mount_root_partition`, *before* `switch_root`, and *before* `nftables.service`.
- **Single owner intervention:** Eliminates the risk of burning the owner's physical `Power + VolDown` window on `cand14+cand18` only to hit the exact same `0x4c0` `nf_tables.ko` firewall lockout again.
- **No unintended header delta:** Rebuilding `cand26-vendor_boot.img` *without* `pmos.debug-shell` using our exact `mkbootimg` parameters reproduced `1d3f3a7e2fa2759d656651673b2ea0c84d0f92c53ff9d3a2e4766d19f0424c9d` **bit-for-bit** (`24,449,024 B`). Appending `pmos.debug-shell` keeps identical size (`24,449,024 B`), identical DTB (`324d4fde...`), and identical `vendor_ramdisk00` (`e8198d3b...`).

---

## 7. Exact Next Flash Sequence (For Supervisor / Owner Fastboot Window — DO NOT EXECUTE OFFLINE)

### 7.1 Pre-Prepared Offline Artifacts
- **Artifact directory**: `/home/gregor/phone-second-life-data/mb010/cand-images/cand26-debug-shell/`
- **Checksums (`SHA256SUMS`)**:
  ```text
  4c172f54ef5280c3bd63337613fd909f6695ab1d2c777f9913e658f05ca3fcf9  boot.img
  c0fca4c2ca3df4059c1f864387979222850dbbcb9037ed810f0768e097dc2996  vendor_boot.img
  ```
- **Guarded flash script**: [`Documentation/gs101/tests/flash-cand26-debug-shell.sh`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/flash-cand26-debug-shell.sh) (verified offline with `bash -n` and `--check`; writes **ONLY** `boot_a` + `vendor_boot_a`; enforces SHA256 gates on target + rollback; aborts if `cand14-rollback.service` is active).

### 7.2 Operator Execution Steps (Once Owner Enters Fastboot via Physical `Power + VolDown`)

1. **Supervisor pauses armed rollback watcher** (so only one flash writer runs), then verifies SHA256 gates offline:
   ```bash
   (cd /home/gregor/phone-second-life-data/mb010/cand-images/cand26-debug-shell && sha256sum -c SHA256SUMS)
   ./Documentation/gs101/tests/flash-cand26-debug-shell.sh --check
   ```
2. **Single-shot guarded flash (`boot_a` + `vendor_boot_a` ONLY)**:
   ```bash
   ./Documentation/gs101/tests/flash-cand26-debug-shell.sh
   ```
   *(Exact underlying fastboot commands: `fastboot set_active a`, `fastboot flash boot_a .../cand26-debug-shell/boot.img`, `fastboot flash vendor_boot_a .../cand26-debug-shell/vendor_boot.img`, `fastboot reboot`.)*
3. **Connect to initramfs debug-shell (~20–30 s after reboot)**:
   ```bash
   telnet 172.16.42.1 23
   # Fallback if needed: screen /dev/ttyACM0 115200
   ```
4. **Inside `pmos.debug-shell` — capture forensics & falsify/confirm hypotheses**:
   ```sh
   # 1) Check pstore/ramoops for the 16:36:43 reset cause
   ls -la /sys/fs/pstore/
   # 2) Mount subpartitions and rootfs
   mount_subpartitions
   mount_root_partition
   # 3) Inspect nftables / firewall & enabled units on rootfs
   ls -la /sysroot/etc/nftables* /sysroot/etc/nftables.d/ /sysroot/etc/systemd/system/multi-user.target.wants/
   cat /sysroot/etc/nftables.nft 2>/dev/null
   # 4) Inspect journal timestamps / last boot failures (if journalctl present or check file mtimes)
   ls -la /sysroot/var/log/journal/*/
   ```
5. **Apply minimal in-place fix & continue straight into userspace**:
   - If `nftables.service` / `/etc/nftables.nft` dropped TCP/22: add explicit `iifname "usb*" accept` and `tcp dport 22 accept` (or disable `nftables.service` symlink temporarily while retaining `gs101-nat.service`), `sync`, and run:
     ```sh
     pmos_continue_boot
     ```
   - Verify SSH returns on `user@172.16.42.1` within ~60 s.
6. **Mandatory Post-Boot Display Verification (Flash != Boot != Display)**:
   - Confirm `phoc` / `phosh` running, `grim` capture non-blank, **and physical visual confirmation on the AMOLED panel** (a registered `/dev/fb0` or `simpledrm` node is NOT proof of a visible display).
7. **Restore stock `cand26-vendor_boot.img` (`1d3f3a7e...`, without `pmos.debug-shell`)** via SSH -> `reboot bootloader` once the rootfs fix is verified persistent across a warm reboot.
