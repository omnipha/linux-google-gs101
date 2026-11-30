# Live Deployment Audit: `nft-next` Module Suite & Rollback Evidence

**Date**: 2026-11-30  
**Host Target**: `user@172.16.42.1` (Google Pixel 6 Pro / GS101 raven)  
**Kernel**: `7.3.0-rc6-gs101 #17 SMP PREEMPT Sat Nov 28 06:45:21 CET 2026 aarch64`  
**Execution Context**: STEER 82 live deployment of Issue #10 persistent NAT modules  
**Result Marker**: `PACKAGE_BLOCKED` (controlled safe rollback executed)

---

## 1. Executive Summary

In STEER 82, the verified 39-module suite from `/tmp/opencode/gs101/nft-next/` was live-deployed to the target device (`172.16.42.1`).  
All 39 target stale `.ko.zst` files were backed up to `/root/nft-rollback-20261130/` prior to modification.  
The core `nf_tables.ko` loaded successfully (`/sys/module/nf_tables` created). However, activating the NAT and connection-tracking ruleset (`gs101-nat.nft`) triggered insertion of `nf_conntrack.ko`, which failed with:
```
module nf_defrag_ipv6: .gnu.linkonce.this_module section size must match the kernel's built struct module size at run time
modprobe: ERROR: could not insert 'nft_nat': Exec format error
```
The root cause is an un-updated dependency: `nf_conntrack.ko` depends on both `nf_defrag_ipv4` and `nf_defrag_ipv6`. The `nft-next` depot packaged only `net/netfilter/` and `net/ipv4/netfilter/`, leaving `/lib/modules/.../kernel/net/ipv6/netfilter/nf_defrag_ipv6.ko.zst` with the stale struct module size (1200 bytes vs running kernel 1216 bytes).

In accordance with STEER 82 constraints ("if modprobe fails with symbol/version errors, roll back (restore from /root/nft-rollback-20261130, depmod, unload) and report PACKAGE_BLOCKED with exact error"), the deployment was immediately and completely rolled back:
1. `nf_tables` and `nf_defrag_ipv4` were unloaded via `rmmod`.
2. All 39 `.ko.zst` modules were restored from `/root/nft-rollback-20261130/`.
3. Loose `.ko` binaries were removed from `/lib/modules/7.3.0-rc6-gs101/kernel/net/`.
4. `depmod -a 7.3.0-rc6-gs101` was run cleanly.
5. Live radio (`wlan0` on `MINDSTORMS`) and SSH connectivity remained completely undisturbed (0% ping loss, 2.3 ms latency).

---

## 2. Depot Verification & Staging

The 39 modules in `/tmp/opencode/gs101/nft-next/` were pushed via SSH/rsync to `/tmp/nft-next/` on target:
```bash
cd /tmp/nft-next && sha256sum -c SHA256SUMS
```
Output:
```
iptable_filter.ko: OK
iptable_mangle.ko: OK
iptable_nat.ko: OK
iptable_raw.ko: OK
ip_tables.ko: OK
ipt_REJECT.ko: OK
nf_conncount.ko: OK
nf_conntrack_ftp.ko: OK
nf_conntrack.ko: OK
nf_conntrack_tftp.ko: OK
nf_defrag_ipv4.ko: OK
nf_nat_ftp.ko: OK
nf_nat.ko: OK
nf_nat_tftp.ko: OK
nf_reject_ipv4.ko: OK
nf_tables.ko: OK
nft_chain_nat.ko: OK
nft_compat.ko: OK
nft_ct.ko: OK
nft_limit.ko: OK
nft_log.ko: OK
nft_masq.ko: OK
nft_nat.ko: OK
nft_quota.ko: OK
nft_redir.ko: OK
nft_reject_inet.ko: OK
nft_reject_ipv4.ko: OK
nft_reject.ko: OK
x_tables.ko: OK
xt_addrtype.ko: OK
xt_comment.ko: OK
xt_conntrack.ko: OK
xt_LOG.ko: OK
xt_mark.ko: OK
xt_MASQUERADE.ko: OK
xt_multiport.ko: OK
xt_nat.ko: OK
xt_REDIRECT.ko: OK
xt_tcpudp.ko: OK
```
Verification status: **39/39 OK**.

---

## 3. Pre-Deployment Rollback Archive

All target `.ko.zst` files in the destination directories were moved into `/root/nft-rollback-20261130/` before writing:

### Rollback Directory: `/root/nft-rollback-20261130/ipv4_netfilter/` (9 modules)
```
-rw-r--r--    1 root     root         15585 Nov 23 01:20 ip_tables.ko.zst
-rw-r--r--    1 root     root          3778 Nov 23 01:20 ipt_REJECT.ko.zst
-rw-r--r--    1 root     root          4301 Nov 23 01:20 iptable_filter.ko.zst
-rw-r--r--    1 root     root          3539 Nov 23 01:20 iptable_mangle.ko.zst
-rw-r--r--    1 root     root          3889 Nov 23 01:20 iptable_nat.ko.zst
-rw-r--r--    1 root     root          3653 Nov 23 01:20 iptable_raw.ko.zst
-rw-r--r--    1 root     root          3173 Nov 23 01:20 nf_defrag_ipv4.ko.zst
-rw-r--r--    1 root     root          5609 Nov 23 01:20 nf_reject_ipv4.ko.zst
-rw-r--r--    1 root     root          3829 Nov 23 01:20 nft_reject_ipv4.ko.zst
```

### Rollback Directory: `/root/nft-rollback-20261130/netfilter/` (30 modules)
```
-rw-r--r--    1 root     root          8972 Nov 23 01:20 nf_conncount.ko.zst
-rw-r--r--    1 root     root         74969 Nov 23 01:20 nf_conntrack.ko.zst
-rw-r--r--    1 root     root          9195 Nov 23 01:20 nf_conntrack_ftp.ko.zst
-rw-r--r--    1 root     root          4178 Nov 23 01:20 nf_conntrack_tftp.ko.zst
-rw-r--r--    1 root     root         24244 Nov 23 01:20 nf_nat.ko.zst
-rw-r--r--    1 root     root          4348 Nov 23 01:20 nf_nat_ftp.ko.zst
-rw-r--r--    1 root     root          3171 Nov 23 01:20 nf_nat_tftp.ko.zst
-rw-r--r--    1 root     root        156863 Nov 23 01:20 nf_tables.ko.zst
-rw-r--r--    1 root     root          3249 Nov 23 01:20 nft_chain_nat.ko.zst
-rw-r--r--    1 root     root         11105 Nov 23 01:20 nft_compat.ko.zst
-rw-r--r--    1 root     root         11264 Nov 23 01:20 nft_ct.ko.zst
-rw-r--r--    1 root     root          6839 Nov 23 01:20 nft_limit.ko.zst
-rw-r--r--    1 root     root          5171 Nov 23 01:20 nft_log.ko.zst
-rw-r--r--    1 root     root          5088 Nov 23 01:20 nft_masq.ko.zst
-rw-r--r--    1 root     root          5631 Nov 23 01:20 nft_nat.ko.zst
-rw-r--r--    1 root     root          6349 Nov 23 01:20 nft_quota.ko.zst
-rw-r--r--    1 root     root          4980 Nov 23 01:20 nft_redir.ko.zst
-rw-r--r--    1 root     root          4332 Nov 23 01:20 nft_reject.ko.zst
-rw-r--r--    1 root     root          4110 Nov 23 01:20 nft_reject_inet.ko.zst
-rw-r--r--    1 root     root         24081 Nov 23 01:20 x_tables.ko.zst
-rw-r--r--    1 root     root          3701 Nov 23 01:20 xt_LOG.ko.zst
-rw-r--r--    1 root     root          3808 Nov 23 01:20 xt_MASQUERADE.ko.zst
-rw-r--r--    1 root     root          3743 Nov 23 01:20 xt_REDIRECT.ko.zst
-rw-r--r--    1 root     root          4752 Nov 23 01:20 xt_addrtype.ko.zst
-rw-r--r--    1 root     root          2763 Nov 23 01:20 xt_comment.ko.zst
-rw-r--r--    1 root     root          4742 Nov 23 01:20 xt_conntrack.ko.zst
-rw-r--r--    1 root     root          3184 Nov 23 01:20 xt_mark.ko.zst
-rw-r--r--    1 root     root          3834 Nov 23 01:20 xt_multiport.ko.zst
-rw-r--r--    1 root     root          4358 Nov 23 01:20 xt_nat.ko.zst
-rw-r--r--    1 root     root          4474 Nov 23 01:20 xt_tcpudp.ko.zst
```

---

## 4. Module Installation & Activation

1. The 39 modules were copied into:
   - `/lib/modules/7.3.0-rc6-gs101/kernel/net/ipv4/netfilter/` (9 modules, mode 0644 root:root)
   - `/lib/modules/7.3.0-rc6-gs101/kernel/net/netfilter/` (30 modules, mode 0644 root:root)
2. `depmod -a 7.3.0-rc6-gs101` exited with code `0`.
3. `modprobe nf_tables` succeeded cleanly:
   ```
   insmod /lib/modules/7.3.0-rc6-gs101/kernel/net/netfilter/nf_tables.ko
   Real load exit: 0
   drwxr-xr-x 5 root root 0 Nov 30 15:35 /sys/module/nf_tables
   ```

---

## 5. Failure Discovery & Diagnosis

When attempting to load `/etc/nftables.d/gs101-nat.nft`:
```
/etc/nftables.d/gs101-nat.nft:7:16-16: Error: Could not process rule: No such file or directory
        type nat hook postrouting priority srcnat; policy accept;
               ^
/etc/nftables.d/gs101-nat.nft:6:11-21: Error: Could not process rule: No such file or directory
    chain postrouting {
          ^^^^^^^^^^^
/etc/nftables.d/gs101-nat.nft:15:9-16: Error: Could not process rule: No such file or directory
        ct state established,related accept
        ^^^^^^^^
```

Direct testing of dependency loading:
```bash
sudo modprobe -v nft_nat
```
Output:
```
insmod /lib/modules/7.3.0-rc6-gs101/kernel/net/ipv6/netfilter/nf_defrag_ipv6.ko.zst 
modprobe: ERROR: could not insert 'nft_nat': Exec format error
```
Kernel log (`dmesg`):
```
[ 5962.394794] module nf_defrag_ipv6: .gnu.linkonce.this_module section size must match the kernel's built struct module size at run time
```

### Module Dependency Breakdown:
- `nft_nat.ko` -> depends on: `nf_tables,nf_conntrack,nf_nat`
- `nft_masq.ko` -> depends on: `nf_tables,nf_nat,nf_conntrack`
- `nft_ct.ko` -> depends on: `nf_tables,nf_conntrack`
- `nf_conntrack.ko` -> depends on: `nf_defrag_ipv4,nf_defrag_ipv6`
- On-device file `/lib/modules/7.3.0-rc6-gs101/kernel/net/ipv6/netfilter/nf_defrag_ipv6.ko.zst` was built Nov 23 with struct module size 1200 bytes.
- The running kernel requires struct module size 1216 bytes.
- Because `/tmp/opencode/gs101/nft-next/` only included `net/netfilter/` and `net/ipv4/netfilter/`, `nf_defrag_ipv6.ko` was not replaced, causing the kernel module loader to reject insertion with `Exec format error`.

---

## 6. Rollback Execution & Verification

Following the mandatory safety constraint:
1. Modules unloaded:
   ```bash
   sudo rmmod nf_tables nf_defrag_ipv4
   ```
2. Stale `.ko.zst` restored to filesystem:
   ```bash
   sudo rm -f /lib/modules/7.3.0-rc6-gs101/kernel/net/ipv4/netfilter/*.ko
   sudo rm -f /lib/modules/7.3.0-rc6-gs101/kernel/net/netfilter/*.ko
   sudo cp -p /root/nft-rollback-20261130/ipv4_netfilter/*.ko.zst /lib/modules/7.3.0-rc6-gs101/kernel/net/ipv4/netfilter/
   sudo cp -p /root/nft-rollback-20261130/netfilter/*.ko.zst /lib/modules/7.3.0-rc6-gs101/kernel/net/netfilter/
   sudo depmod -a 7.3.0-rc6-gs101
   ```
3. Verification of restored state:
   - `/sys/module/nf_tables`: Absent (`nf_tables module not loaded`)
   - `lsmod`: No netfilter modules loaded
   - Loose `.ko` count in netfilter dirs: 0
   - Rollback archive `/root/nft-rollback-20261130/` preserved intact (39 files).
4. Live link verification:
   ```
   PING 192.168.178.1 (192.168.178.1): 56 data bytes
   64 bytes from 192.168.178.1: seq=0 ttl=42 time=2.479 ms
   64 bytes from 192.168.178.1: seq=1 ttl=42 time=2.305 ms
   64 bytes from 192.168.178.1: seq=2 ttl=42 time=2.115 ms

   --- 192.168.178.1 ping statistics ---
   3 packets transmitted, 3 packets received, 0% packet loss
   round-trip min/avg/max = 2.115/2.299/2.479 ms
   ```

---

## 7. Resolution Plan for Next Steer

To complete Issue #10 NAT deployment cleanly:
1. Build `net/ipv6/netfilter/nf_defrag_ipv6.ko` (and `nf_reject_ipv6.ko` for `nft_reject_inet`) in the local repository:
   - Already verified in tree: `net/ipv6/netfilter/nf_defrag_ipv6.ko` has `.gnu.linkonce.this_module` size `0x4c0` (1216 bytes).
2. Expand the `nft-next` module suite manifest from 39 to 41 modules to cover IPv6 netfilter dependencies.
3. Deploy the complete suite including `kernel/net/ipv6/netfilter/`.
