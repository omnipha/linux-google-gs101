# Issue #31 Live Verification on `slot_b` (`cand31-final`, 2026-12-05)

## 1. Software Transition from `cand30` (`slot_a`) to `cand31-final` (`slot_b`)

1. **`kexec` investigation on running `cand30` (`7.3.0-rc6-gs101 #31`)**:
   - `modprobe configs && zcat /proc/config.gz` confirmed `CONFIG_KEXEC=y`, `CONFIG_KEXEC_FILE=y`, `CONFIG_CFI=y`, `# CONFIG_CFI_PERMISSIVE is not set`, `CONFIG_KPROBES=y`, `# CONFIG_SCSI_UFS_BSG is not set`.
   - Note: `cand31-final` `boot.img` (`0af02e47...`) also has `# CONFIG_SCSI_UFS_BSG is not set`, so a transient kexec `Image` with `CONFIG_SCSI_UFS_BSG=y` was built for testing.
   - Both `kexec -s -l` (`systemctl kexec`) and `kexec -c -l --dtb=/sys/firmware/fdt` + `kexec -f -e` loaded (`loaded=1`) and entered `machine_kexec()`, then panicked at `machine_kexec+0x124/0x260` (`/var/lib/systemd/pstore/console-ramoops-0`):
     - `Unable to handle kernel paging request at virtual address 0000000886df2ffc` (`ESR = 0x96000007`, level-3 translation fault on `TTBR0_EL1`).
     - Disassembly of `machine_kexec` in `vmlinux` confirms Clang KCFI emits `ldur w16, [x8, #-0x4]` before `blr x8` (`kernel_reloc(kimage)`), reading `reloc_code - 4` on the unmapped preceding page because `trans_pgd_idmap_page()` maps only the single 4 KiB page of `reloc_code`.
2. **Working software UFS `bBootLunEn` route (`CONFIG_KPROBES=y` + `ufshcd_query_attr`)**:
   - Because `CONFIG_KPROBES=y` and `CONFIG_KALLSYMS=y` are active on `cand30` `#31` and `CONFIG_MODULE_SIG` is not enforced, a transient out-of-tree kernel module (`gs101_bootlun.ko`, `vermagic=7.3.0-rc6-gs101 SMP preempt mod_unload aarch64`, matching KCFI tag `0x8e619c98`) resolved `ufshcd_query_attr` via `register_kprobe()`/`unregister_kprobe()`, looked up `scsi_host_lookup(0)`, and executed:
     - `READ_ATTR` `QUERY_ATTR_IDN_BOOT_LU_EN` -> `0x00000001` (`slot_a`)
     - `WRITE_ATTR` `QUERY_ATTR_IDN_BOOT_LU_EN = 2` -> `ret=0`, readback `0x00000002` (`sysfs` `boot_lun_enabled = 0x00000002`)
   - Updated `/dev/disk/by-partlabel/devinfo` (`0x30=030a0000`, `0x34=030c0000`), verified `gs101-bootctrl status` (`active_slot=_b`), unloaded/removed the transient module, synced, and ran `systemctl reboot`.
   - `bl1_a` / `abl_a` accepted `bBootLunEn=2` + `devinfo` `slot_b` and booted `cand31-final` (`boot_b` `0af02e47...`, `vendor_boot_b` `01caf0a0...`).

## 2. Live Verification Results (`slot_b`, `cand31-final` `#37`)

Captured in [`slotb-cand31-verify.log`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/evidence/issue31-bt-race-20261205/slotb-cand31-verify.log):

- **Kernel & Slot**:
  - `uname -a`: `Linux mb010 7.3.0-rc6-gs101 #37 SMP PREEMPT Sat Dec  5 11:26:52 CET 2026 aarch64 Linux`
  - `gs101-bootctrl status`: `active_slot=_b`, `slot_a: retry=3 successful=1 unbootable=0 active=0 fastboot_ok=1 raw=030a0000`, `slot_b: retry=3 successful=1 unbootable=0 active=1 fastboot_ok=1 raw=030e0000`
  - `gs101-mark-boot-successful.service`: `slot_b: updated 020c0000 -> 030e0000 (retry=3 successful=1)`
  - UFS `boot_lun_enabled`: `0x00000002`
- **Bluetooth Cold-Plug Fix (`#31`)**:
  - Zero initramfs `hci_uart` load: `gs101-bt-init.sh` logged `loaded hci_uart=none btbcm=none bd_addr=none` before loading `hci_uart`/`btbcm` once.
  - Zero `"Patch file not found"` and zero `"Opcode 0x140c failed: -16"` in `journalctl -b`.
  - `BCM.hcd` streamed once (`3038` chunks -> `Launching RAM (opcode 0xfc4e)` -> `BCM4389C1 ES1PX_GG_R4 FW:a13e154d3f CFG:6874aff84e [Baseline: 0395]`).
  - `hciconfig -a hci0`: `UP RUNNING PSCAN`, `BD Address: 43:89:00:00:76:93`; `bluetoothctl show`: `Powered: yes`, `PowerState: on`.
- **Networking, SSH & Stability**:
  - `wlan0` connected to `MINDSTORMS` (`192.168.178.151/24`), USB (`172.16.42.1`) and WLAN SSH both reachable, `sshd` active.
  - Stable uptime verified at `1261.71 s` (`21 min`) with runtime `scaling_max_freq` thermal cap (`54000` mC across `big-thermal`/`little-thermal`, battery `97%`).
