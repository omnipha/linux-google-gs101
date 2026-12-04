# `cand28-debug-shell` Offline Preparation & Verification (Issue #15, 2026-12-04)

**Date**: 2026-12-04  
**Scope**: Offline, zero device I/O preparation of `cand28-debug-shell` (`vendor_boot.img` only updated; `boot.img` unchanged from `cand26-debug-shell` / kernel `#17`).  
**Issue**: [#15](https://github.com/omnipha/linux-google-gs101/issues/15)

---

## 1. Problem Addressed

In `cand26-debug-shell`, running `pmos_continue_boot` after inspecting/patching `/sysroot` left `/dev/loop0p2` mounted read-write on `/sysroot`. `init_2nd.sh` subsequently executed `resize_root_filesystem()` -> `check_filesystem /dev/loop0p2` -> `e2fsck -p /dev/loop0p2`, which exited `>= 4` on the mounted filesystem and blocked indefinitely in `while ! iskey KEY_LEFTSHIFT KEY_VOLUMEUP ; do :; done` after `telnetd` had already been killed.

---

## 2. Minimal Ramdisk Delta (`vendor_ramdisk00` Only)

Unpacked from `cand26-debug-shell/vendor_boot.img` (`c0fca4c2ca3df4059c1f864387979222850dbbcb9037ed810f0768e097dc2996`), verified bit-for-bit `mkbootimg` reproduction of the baseline before editing, and modified only `init_functions.sh` and `init_functions_2nd.sh`:

1. **`init_functions.sh` (`pmos_continue_boot` helper in `debug_shell()`)**:
   - Before `touch /tmp/continue_boot` and killing `telnetd.*:23`, run `sync`, cleanly unmount any active mounts under `/sysroot/{dev/pts,dev,proc,sys,run,boot}` and `/sysroot` using `mountpoint -q`, and run `sync`.
2. **`init_functions.sh` (`check_filesystem()`)**:
   - If `status="fail"` and `/tmp/continue_boot` exists, log a warning and skip the `while ! iskey KEY_LEFTSHIFT KEY_VOLUMEUP` keywait loop.
3. **`init_functions_2nd.sh` (`resize_root_filesystem()`)**:
   - If `/tmp/continue_boot` exists and `/sysroot` is still mounted (`mountpoint -q /sysroot`), skip `check_filesystem` and offline resize so `e2fsck -p` / `resize2fs` are never run on an already-mounted rootfs.

```diff
--- a/init_functions.sh
+++ b/init_functions.sh
@@ -585,10 +585,14 @@
 	esac
 
 	if [ "$status" = "fail" ]; then
-		splash_set_warning "Filesystem needs manual repair (fsck) ($partition)\nhttps://postmarketos.org/troubleshooting\n\nBoot anyways by pressing Volume-Up or Left-Shift..."
-		while ! iskey KEY_LEFTSHIFT KEY_VOLUMEUP ; do
-			:
-		done
+		if [ -e /tmp/continue_boot ]; then
+			echo "WARNING: check_filesystem($partition) failed under continue_boot; skipping keywait"
+		else
+			splash_set_warning "Filesystem needs manual repair (fsck) ($partition)\nhttps://postmarketos.org/troubleshooting\n\nBoot anyways by pressing Volume-Up or Left-Shift..."
+			while ! iskey KEY_LEFTSHIFT KEY_VOLUMEUP ; do
+				:
+			done
+		fi
 	fi
 
 	splash_set_message "Loading"
@@ -1125,6 +1129,13 @@
 	cat <<-EOF > /sbin/pmos_continue_boot
 	#!/bin/sh
 	echo "Continuing boot..."
+	sync
+	for mp in /sysroot/dev/pts /sysroot/dev /sysroot/proc /sysroot/sys /sysroot/run /sysroot/boot /sysroot; do
+		if mountpoint -q "\$mp" 2>/dev/null; then
+			umount "\$mp" 2>/dev/null || true
+		fi
+	done
+	sync
 	touch /tmp/continue_boot
 	pkill -f telnetd.*:23
 	while sleep 1; do :; done
```

```diff
--- a/init_functions_2nd.sh
+++ b/init_functions_2nd.sh
@@ -116,6 +116,11 @@
 resize_root_filesystem() {
 	local partition
 
+	if [ -e /tmp/continue_boot ] && mountpoint -q /sysroot 2>/dev/null; then
+		echo "Resize root filesystem: skipped (/sysroot still mounted after continue_boot)"
+		return
+	fi
+
 	find_root_partition partition
 	touch /etc/mtab # see https://bugs.debian.org/cgi-bin/bugreport.cgi?bug=673323
 	check_filesystem "$partition"
```

---

## 3. Repack & Offline Verification

- **Syntax check**: `busybox ash -n init_functions.sh` (`rc=0`), `busybox ash -n init_functions_2nd.sh` (`rc=0`).
- **CPIO & Compression**: Deterministic `find . -print0 | LC_ALL=C sort -z | cpio --null -o --format=newc --owner=0:0` (`37,972,992` bytes, `74166` blocks) compressed with `lz4 -l -9 -f` (`23,947,231` bytes).
- **Header & DTB preservation (`mkbootimg` v4)**:
  - `--header_version 4 --pagesize 0x00000800 --base 0x00000000 --kernel_offset 0x10008000 --ramdisk_offset 0x11000000 --tags_offset 0x10000100 --dtb_offset 0x0000000011f00000`
  - Identical `vendor_cmdline` including `pmos.debug-shell`.
  - Identical DTB (`324d4fdef3d48663fe7717a2595eb37d2834e0490bc3a4bf5b46a26ba0043ba5`, `536,176` bytes).
  - Unpack round-trip (`unpack_bootimg` + `lz4 -dc` + `cpio -idmu`) confirmed `diff -rq` clean (0 differences vs. staged ramdisk tree).
- **Zero device I/O**: No `fastboot`, `telnet`, or `ssh` device write was executed in this step.

---

## 4. Depot Artifacts & Checksums

Staged under `/home/gregor/phone-second-life-data/mb010/cand-images/cand28-debug-shell/` (and appended to `/home/gregor/phone-second-life-data/mb010/cand-images/SHA256SUMS`):

| File | Size (Bytes) | SHA256 | Notes |
| :--- | ---: | :--- | :--- |
| `cand28-debug-shell/boot.img` | `14,516,224` | `4c172f54ef5280c3bd63337613fd909f6695ab1d2c777f9913e658f05ca3fcf9` | Unchanged (`cand26` kernel `#17`) |
| `cand28-debug-shell/vendor_boot.img` *(v1, superseded)* | `24,489,984` | `0b7a2ea62e1f0792f6fb11ca25aec346ef46ee462d55e642d46b4a63f322ecd6` | Unmount `/sysroot` + skip fsck keywait on `/tmp/continue_boot` |
| `cand28-debug-shell/vendor_boot.img` *(v2, 60s self-recovery)* | `24,492,032` | `ea14e7dd6f93ee5892b8ffb3b22e691ddf3db97969ee61172382027999b026b4` | Adds 60 s auto-continue self-recovery (`pmos_hold_boot` to pause) |
| `cand14-boot-rollback.img` *(ref)* | `14,573,568` | `84323d06a8df3b2cdcc9e05ccba802951e123d4cf2bc28ba781358f69020de36` | Verified rollback `boot_a` |
| `cand18-vendor_boot-rollback.img` *(ref)* | `24,449,024` | `8a6840fbbc2035862a46123f5b25539d1085903a16d38a8904bb2966142ac818` | Verified rollback `vendor_boot_a` |

- Guarded flash script: [`Documentation/gs101/tests/flash-cand28-debug-shell.sh`](file:///home/gregor/github_repos/linux-google-gs101/Documentation/gs101/tests/flash-cand28-debug-shell.sh) (verified offline with `bash -n` and `--check`).
