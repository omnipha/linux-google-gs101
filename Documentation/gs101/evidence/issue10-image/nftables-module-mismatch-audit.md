# Issue #10 Audit Evidence: Netfilter/nftables Module Struct Size Mismatch & Delivery

**Date**: 2026-11-30  
**Kernel Baseline**: Linux `7.3.0-rc6-gs101` (`#17 SMP PREEMPT Sat Nov 28 06:45:21 CET 2026`)  
**Scope**: STEER 73 Investigation and Module Delivery  
**Status**: Offline analysis, module rebuild, service hardening, and verification complete. NO device writes performed.

---

## 1. Executive Summary & Problem Description

Independent supervisor audit revealed that Issue #10 NAT masquerade and IP forwarding persistence was failing on target `mb010`:
- Running kernel dmesg:
  ```
  module nf_tables: .gnu.linkonce.this_module section size must match the kernel's built struct module size at run time
  ```
- Command execution on target:
  - `nft list ruleset` -> `netlink: Error: cache initialization failed: Invalid argument`
  - `iptables -S` (nft backend) -> `iptables v1.8.13 (nf_tables): Could not fetch rule set generation id: Invalid argument`
- `gs101-nat.service` previously reported `active (exited)` only because its `ExecStart` command ended with `|| true`, swallowing the fatal failure and leaving persistent NAT rules unapplied.

---

## 2. Root Cause Analysis

### 2.1 Struct Module Size Discrepancy (64 Bytes)
The kernel ELF loader (`kernel/module/main.c:elf_validity_cache_index_mod`) enforces:
```c
if (shdr->sh_size != sizeof(struct module)) {
    pr_err("module %s: .gnu.linkonce.this_module section size must match the kernel's built struct module size at run time\n",
           info->name ?: "(missing .modinfo section or name field)");
    return -ENOEXEC;
}
```
Disassembly of `kernel/module/main.o` in the running kernel build confirms the runtime check:
```asm
3890: f94011e8   ldr  x8, [x15, #0x20]
3894: f113011f   cmp  x8, #0x4c0        // 0x4c0 = 1216 bytes
3898: 54002fe1   b.ne 0x3e94            // branch to error log & -ENOEXEC
```

Comparison between stale rootfs module and current kernel build:
| Metric | Stale Module (`/usr/lib/modules/.../nf_tables.ko.zst`) | Running Kernel / Repo Module (`net/netfilter/nf_tables.ko`) | Delta |
|---|---|---|---|
| Build Timestamp | Nov 23 01:20 CET | Nov 28 06:45 CET | +5 days |
| Section `.gnu.linkonce.this_module` Size | `0x000500` (1280 bytes) | `0x0004c0` (1216 bytes) | **+64 bytes (`0x40`)** |
| `init_module` offset in `this_module` | `0x130` (304 bytes) | `0x130` (304 bytes) | Identical |
| `cleanup_module` (`exit`) offset | `0x4a0` (1184 bytes) | `0x488` (1160 bytes) | **+24 bytes (`0x18`)** |
| `.BTF` section presence | Present (`0x636b6`, size 59158 bytes) | Absent | BTF debug info stripped |

### 2.2 Configuration Delta Identification
Between `init` and `exit` in `include/linux/module.h`, lines 500-506 declare:
```c
#ifdef CONFIG_DEBUG_INFO_BTF_MODULES
	unsigned int btf_data_size;
	unsigned int btf_base_data_size;
	void *btf_data;
	void *btf_base_data;
#endif
```
- Member size: `4 + 4 + 8 + 8 = 24 bytes` (`0x18`).
- In the Nov 23 rootfs build, `CONFIG_DEBUG_INFO_BTF_MODULES=y` was enabled, embedding `.BTF` and adding 24 bytes between `init` and `exit`, shifting `exit` from `0x488` to `0x4a0`.
- Struct alignment: `struct module` is declared with `____cacheline_aligned` (64-byte alignment, `0x40`).
  - Current repo kernel / cand22: Unaligned size `1200` (`0x4b0`) aligns up to `1216` (`0x4c0`).
  - Stale Nov 23 module: Unaligned size `1200 + 24 = 1224` (`0x4c8`), which exceeds 1216 and aligns up to `1280` (`0x500`).
- Running kernel configuration status:
  - `CONFIG_NF_TABLES=m` (modular, not built-in `=y`)
  - `CONFIG_NF_NAT=m`
  - `CONFIG_NF_CONNTRACK=m`
  - `CONFIG_IP_NF_IPTABLES=m`
  - `CONFIG_IP_NF_NAT=m`
  - `CONFIG_NETFILTER_XTABLES=m`

---

## 3. Offline Module Build & Delivery

A complete, matching netfilter module suite was compiled against the current repository `.config` with:
```bash
make -j$(nproc) ARCH=arm64 LLVM=1 LOCALVERSION="" net/netfilter/ net/ipv4/netfilter/ modules
```
All 39 modules were verified and delivered to `/tmp/opencode/gs101/nft-next/`:
- Vermagic on all modules: `7.3.0-rc6-gs101 SMP preempt mod_unload aarch64`
- `.gnu.linkonce.this_module` size on all modules: `1216` (`0x4c0`)

### 3.1 SHA256 Checksums of Core Modules
```
78672a181dba2125f115c5dd1b42508721b63df5232f69a93b0f064c1096b586  nf_tables.ko
403420afeb4809b5b512a00417aa587ed7ae2468cba59d4d4673ca46c17d2682  nf_nat.ko
3306c9dbc8bd7b0c3e2e3c148e216e19ef1148e71c913d32f60690ed6c982d8a  nf_conntrack.ko
602bc9a338358b360cb4425cf6cede93f44ea5fae52510f617a61b66e45b92ca  nf_conntrack_ftp.ko
711d29a4925a6dc01fc901086662faecd8ed07a606a788864750b5cc299d6755  nf_conntrack_tftp.ko
12877c38adf0787f2779e5f599f7eb99161fb78cc3953e65fe8db76874b0b028  iptable_nat.ko
e3f5e436884fb7b73cf01017904cab1dc7382dc836f33713be4238d9c4ca4752  ip_tables.ko
125d595610888325fe8208e7ad2affb5386380edff98f3052fed6e973a34de9a  x_tables.ko
41f890576f4a6aec65283337c59de795afb6e25f7d44b8c67a5f23bec40f91a7  xt_MASQUERADE.ko
355e8d8b47425980b3bc5460aaa528e4811283403f05b2d5e9052eabea0ec2c7  nft_masq.ko
911de551b86f613f4ac03e45ecc6fe8db46180f3412e9f61d1e1450a3c381ca0  nft_chain_nat.ko
```
Full manifest recorded in `/tmp/opencode/gs101/nft-next/SHA256SUMS`.  
NO deployment to device was executed (offline delivery only).

---

## 4. Service Hardening & Rule Validation

### 4.1 `gs101-nat.service` Hardening
In `Documentation/gs101/rootfs/etc/systemd/system/gs101-nat.service`:
- Removed `|| true` to prevent masking failed rule execution.
- Configured proper error handling and fallback reporting:
  ```ini
  ExecStart=/bin/sh -c 'sysctl -w net.ipv4.ip_forward=1 && { if [ -f /etc/nftables.d/gs101-nat.nft ] && command -v nft >/dev/null 2>&1; then nft -f /etc/nftables.d/gs101-nat.nft; elif [ -f /etc/iptables/rules.v4 ] && command -v iptables-restore >/dev/null 2>&1; then iptables-restore < /etc/iptables/rules.v4; else echo "ERROR: Neither nftables nor iptables rules could be applied" >&2; exit 1; fi; }'
  ExecStop=/bin/sh -c 'if command -v nft >/dev/null 2>&1; then nft delete table inet gs101_nat 2>/dev/null || true; fi'
  ```

### 4.2 Offline Syntax Validation
- `Documentation/gs101/rootfs/etc/nftables.d/gs101-nat.nft` was validated offline with `/usr/sbin/nft -c -f`.
- Command exited with code `0`. Syntax confirmed valid.

### 4.3 Real Rule-Effect Assertions in `verify-issue10-persistence.sh`
`Documentation/gs101/tests/verify-issue10-persistence.sh` was updated to explicitly assert:
1. `systemctl is-active gs101-nat.service == active`
2. `sysctl -n net.ipv4.ip_forward == 1`
3. Parsing `nft list ruleset` (or fallback `iptables -t nat -S`) for active `172.16.42.0/24 masquerade`
4. Parsing `nft list ruleset` (or fallback `iptables -S FORWARD`) for active `172.16.42.0/24 accept`
5. Script terminates with non-zero exit code (code 50 or 51) if rules are not present in the live kernel.
6. Syntax validated with `bash -n` (exit code `0`).
