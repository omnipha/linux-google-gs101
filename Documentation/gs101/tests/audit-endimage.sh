#!/usr/bin/env bash
# Documentation/gs101/tests/audit-endimage.sh
# Strictly read-only offline audit for Google Pixel 6 Pro (raven / GS101) userdata GPT images.
# Verifies 4096-byte sector GPT geometry, initramfs/vendor_boot pairing, ext2/ext4 integrity,
# Issue #14 Bluetooth boot fix, repo overlay alignment, permissions/ownership, and caps/xattrs.
# Zero device I/O; zero image modification; zero secret output.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
IMG="${1:-/home/gregor/phone-second-life-data/mb010/image-snapshots/endimage-live-20261202.img}"
if [ -n "${VENDOR_BOOT:-}" ]; then
    :
elif [ -f "/home/gregor/phone-second-life-data/mb010/cand-images/cand31-final/vendor_boot.img" ]; then
    VENDOR_BOOT="/home/gregor/phone-second-life-data/mb010/cand-images/cand31-final/vendor_boot.img"
else
    VENDOR_BOOT="/home/gregor/phone-second-life-data/mb010/cand-images/cand27-vendor_boot.img"
fi
REPO_ROOTFS="${REPO_ROOTFS:-${REPO_ROOT}/Documentation/gs101/rootfs}"
THERMAL_LOG="${THERMAL_LOG:-}"
THERMAL_HOST="${THERMAL_HOST:-}"
THERMAL_MAX_C="${THERMAL_MAX_C:-65}"

while [ $# -gt 0 ]; do
    case "$1" in
        --img) IMG="$2"; shift 2 ;;
        --vendor-boot) VENDOR_BOOT="$2"; shift 2 ;;
        --repo-rootfs) REPO_ROOTFS="$2"; shift 2 ;;
        --thermal-log) THERMAL_LOG="$2"; shift 2 ;;
        --live-thermal) THERMAL_HOST="${2:-172.16.42.1}"; shift 2 ;;
        -h|--help)
            echo "Usage: $0 [--img PATH] [--vendor-boot PATH] [--repo-rootfs PATH] [--thermal-log PATH] [--live-thermal IP]"
            exit 0
            ;;
        *) shift ;;
    esac
done

if [ ! -f "$IMG" ]; then
    echo "FATAL: Image not found: $IMG" >&2
    exit 2
fi

PASS=0
WARN=0
FAIL=0

pass() { PASS=$((PASS + 1)); echo "[PASS] $*"; }
warn() { WARN=$((WARN + 1)); echo "[WARN] $*"; }
fail() { FAIL=$((FAIL + 1)); echo "[FAIL] $*"; }

echo "=== GS101 (raven) Offline Image Audit ==="
echo "Image:       $IMG"
echo "Size:        $(stat -c%s "$IMG") bytes"
echo "Vendor boot: $VENDOR_BOOT"
echo "Repo rootfs: $REPO_ROOTFS"

# 1. Inspect raw GPT offsets (512 vs 4096) and vendor_boot cmdline / initramfs rescue guarantees
VENDOR_UUIDS=""
INITRAMFS_NO_KEYWAIT=""
INITRAMFS_TIMEOUT_60=""
INITRAMFS_BT_DEFER=""
if [ -f "$VENDOR_BOOT" ]; then
    VENDOR_UUIDS=$(python3 - "$VENDOR_BOOT" <<'PY'
import struct, sys, re
with open(sys.argv[1], "rb") as f:
    hdr = f.read(4096)
cmd = hdr[28:2076].split(b"\x00", 1)[0].decode("utf-8", errors="replace")
m_b = re.search(r"pmos_boot_uuid=([0-9a-f-]+)", cmd)
m_r = re.search(r"pmos_root_uuid=([0-9a-f-]+)", cmd)
dbg = "true" if "pmos.debug-shell" in cmd.split() else "false"
print((m_b.group(1) if m_b else "") + " " + (m_r.group(1) if m_r else "") + " " + dbg)
PY
)
    if command -v unpack_bootimg >/dev/null 2>&1 && command -v lz4 >/dev/null 2>&1; then
        TMP_VB=$(mktemp -d /tmp/gs101-audit-vb-XXXXXX)
        if unpack_bootimg --boot_img "$VENDOR_BOOT" --out "$TMP_VB" >/dev/null 2>&1 && [ -f "$TMP_VB/vendor_ramdisk00" ]; then
            mkdir -p "$TMP_VB/rd"
            lz4 -dc "$TMP_VB/vendor_ramdisk00" 2>/dev/null | (cd "$TMP_VB/rd" && if cpio --help 2>&1 | grep -q no-absolute-filenames; then cpio -idm --no-absolute-filenames --quiet '*init_functions.sh' '*init_2nd.sh' 'etc/modprobe.d/99-gs101-bt-defer.conf' 'etc/modules-load.d/bluetooth.conf'; else cpio -idmu '*init_functions.sh' '*init_2nd.sh' 'etc/modprobe.d/99-gs101-bt-defer.conf' 'etc/modules-load.d/bluetooth.conf'; fi 2>/dev/null || true)
            INIT_F=$(find "$TMP_VB/rd" -name init_functions.sh | head -n1 || true)
            INIT_2ND=$(find "$TMP_VB/rd" -name init_2nd.sh | head -n1 || true)
            if [ -n "$INIT_F" ] && [ -f "$INIT_F" ]; then
                if grep -q "while ! iskey" "$INIT_F" || grep -q "Looping forever" "$INIT_F"; then
                    INITRAMFS_NO_KEYWAIT="false"
                else
                    INITRAMFS_NO_KEYWAIT="true"
                fi
                if grep -q 'debug_wait_start )) -ge 60' "$INIT_F" && \
                   grep -q 'e2fsck -f -y "\$partition"' "$INIT_F" && \
                   [ -n "$INIT_2ND" ] && grep -q 'check_filesystem "\$_pmos_boot_dev"' "$INIT_2ND"; then
                    INITRAMFS_TIMEOUT_60="true"
                else
                    INITRAMFS_TIMEOUT_60="false"
                fi
            fi
            if grep -q '^blacklist hci_uart$' "$TMP_VB/rd/etc/modprobe.d/99-gs101-bt-defer.conf" 2>/dev/null && \
               ! grep -qE '^[[:space:]]*hci_uart([[:space:]]|$)' "$TMP_VB/rd/etc/modules-load.d/bluetooth.conf" 2>/dev/null; then
                INITRAMFS_BT_DEFER="true"
            else
                INITRAMFS_BT_DEFER="false"
            fi
        fi
        rm -rf "$TMP_VB"
    fi
fi
EXPECT_BOOT_UUID="${VENDOR_UUIDS%% *}"
REST_UUIDS="${VENDOR_UUIDS#* }"
EXPECT_ROOT_UUID="${REST_UUIDS%% *}"
VENDOR_DEBUG_SHELL="${REST_UUIDS##* }"

GPT_AUDIT=$(python3 - "$IMG" <<'PY'
import struct, sys, uuid, zlib

p = sys.argv[1]
with open(p, "rb") as f:
    f.seek(0, 2)
    fsize = f.tell()
    f.seek(512)
    sig512 = f.read(8)
    f.seek(4096)
    hdr4k = f.read(92)
    sig4k = hdr4k[:8]
    print(f"SIG512={sig512 == b'EFI PART'} SIG4K={sig4k == b'EFI PART'} SIZE={fsize}")
    if sig4k == b"EFI PART":
        sig, rev, hsize, crc, resv, cur_lba, bak_lba, first_lba, last_lba, disk_guid, part_lba, num_parts, part_sz, part_crc = struct.unpack("<8sIIIIQQQQ16sQIII", hdr4k)
        hdr_zero = hdr4k[:16] + b"\x00\x00\x00\x00" + hdr4k[20:hsize]
        hcrc_ok = (zlib.crc32(hdr_zero) & 0xffffffff) == crc
        f.seek(part_lba * 4096)
        ptab = f.read(num_parts * part_sz)
        pcrc_ok = (zlib.crc32(ptab) & 0xffffffff) == part_crc
        f.seek(bak_lba * 4096)
        bhdr = f.read(92)
        bhdr_ok = bhdr[:8] == b"EFI PART"
        if bhdr_ok:
            b_crc = struct.unpack("<I", bhdr[16:20])[0]
            bhdr_zero = bhdr[:16] + b"\x00\x00\x00\x00" + bhdr[20:92]
            bhdr_ok = (zlib.crc32(bhdr_zero) & 0xffffffff) == b_crc
            b_part_lba = struct.unpack("<Q", bhdr[72:80])[0]
            f.seek(b_part_lba * 4096)
            bptab = f.read(num_parts * part_sz)
            bptab_ok = bptab == ptab
        else:
            bptab_ok = False
        print(f"HDR4K_CRC={hcrc_ok} PTAB4K_CRC={pcrc_ok} BAK4K_HDR={bhdr_ok} BAK4K_PTAB={bptab_ok} FIRST_LBA={first_lba} LAST_LBA={last_lba} BAK_LBA={bak_lba}")
        for i in range(num_parts):
            e = ptab[i*part_sz:(i+1)*part_sz]
            ptype, pguid, slba, elba, attrs = struct.unpack("<16s16sQQQ", e[:56])
            if ptype != b"\x00"*16:
                print(f"PART{i+1}_START_B={slba*4096} PART{i+1}_LEN_B={(elba-slba+1)*4096} PART{i+1}_SLBA={slba} PART{i+1}_ELBA={elba}")
PY
)
echo "$GPT_AUDIT"

if echo "$GPT_AUDIT" | grep -q "SIG4K=True"; then
    pass "4096-byte GPT signature present at byte 4096"
else
    fail "4096-byte GPT signature MISSING at byte 4096 (SIG512=$(echo "$GPT_AUDIT" | sed -n 's/.*SIG512=\([^ ]*\).*/\1/p'))"
fi

if echo "$GPT_AUDIT" | grep -q "HDR4K_CRC=True PTAB4K_CRC=True BAK4K_HDR=True BAK4K_PTAB=True"; then
    pass "4K primary and backup GPT headers and partition tables valid"
else
    fail "4K primary/backup GPT header or table CRC/consistency check failed"
fi

# 2. Kernel 4K loop partition enumeration + fsck + read-only mount checks
AUDIT_OUT=$(sudo bash -s "$IMG" "$REPO_ROOTFS" "$EXPECT_BOOT_UUID" "$EXPECT_ROOT_UUID" <<'ROOT_AUDIT'
set -euo pipefail
IMG="$1"
REPO_ROOTFS="$2"
EXPECT_BOOT_UUID="$3"
EXPECT_ROOT_UUID="$4"

L=$(losetup -r -f --show -P --sector-size 4096 "$IMG")
M1=$(mktemp -d /tmp/gs101-audit-p1-XXXXXX)
M2=$(mktemp -d /tmp/gs101-audit-p2-XXXXXX)
OV=$(mktemp -d /tmp/gs101-audit-ov-XXXXXX)
cleanup() {
    umount "$OV/merged" 2>/dev/null || true
    umount "$M1" 2>/dev/null || true
    umount "$M2" 2>/dev/null || true
    rm -rf "$OV" 2>/dev/null || true
    rmdir "$M1" "$M2" 2>/dev/null || true
    losetup -d "$L" 2>/dev/null || true
}
trap cleanup EXIT

PART_COUNT=$(PATH="$PATH:/usr/sbin:/sbin" fdisk -l "$L" 2>/dev/null | grep -cE "^ +[0-9]|^${L}p" || true)
echo "LOOP_DEV=$L"
echo "FDISK_PART_COUNT=$PART_COUNT"

if [ ! -b "${L}p1" ] || [ ! -b "${L}p2" ]; then
    echo "SUBPARTS_OK=false"
    exit 0
fi
echo "SUBPARTS_OK=true"

if PATH="$PATH:/usr/sbin:/sbin" e2fsck -n "${L}p1" >/dev/null 2>&1; then
    echo "E2FSCK_P1=clean"
else
    echo "E2FSCK_P1=dirty"
fi

if PATH="$PATH:/usr/sbin:/sbin" e2fsck -n "${L}p2" >/dev/null 2>&1; then
    echo "E2FSCK_P2=clean"
else
    echo "E2FSCK_P2=dirty"
fi

P1_UUID=$(blkid -s UUID -o value "${L}p1" || true)
P2_UUID=$(blkid -s UUID -o value "${L}p2" || true)
P1_LABEL=$(blkid -s LABEL -o value "${L}p1" || true)
P2_LABEL=$(blkid -s LABEL -o value "${L}p2" || true)
echo "P1_UUID=$P1_UUID P1_LABEL=$P1_LABEL"
echo "P2_UUID=$P2_UUID P2_LABEL=$P2_LABEL"

mount -o ro "${L}p1" "$M1"
mount -o ro,noload "${L}p2" "$M2"

P1_NONROOT=$(find "$M1" -xdev \( ! -uid 0 -o ! -gid 0 \) | wc -l)
echo "P1_NONROOT=$P1_NONROOT"

FSTAB_OWNER=$(stat -c "%u:%g" "$M2/etc/fstab" 2>/dev/null || echo "missing")
echo "FSTAB_OWNER=$FSTAB_OWNER"

ETC_BAD_PERM=$(find "$M2/etc/systemd" "$M2/etc/systemd/system" "$M2/etc/systemd/user" "$M2/etc/systemd/resolved.conf.d" "$M2/etc/systemd/journald.conf.d" "$M2/etc/pulse" "$M2/etc/pulse/default.pa.d" "$M2/etc/udev/rules.d" "$M2/etc/dconf" "$M2/etc/modules-load.d" "$M2/etc/iptables" "$M2/etc/init.d" "$M2/etc/phosh" "$M2/etc/sysctl.d" "$M2/etc/nftables.d" -maxdepth 0 \( ! -uid 0 -o ! -gid 0 -o -perm 0700 \) 2>/dev/null | wc -l)
echo "ETC_BAD_PERM=$ETC_BAD_PERM"

MOD_BAD=$(find "$M2/lib/modules/7.3.0-rc6-gs101/extra" -type f \( ! -uid 0 -o ! -gid 0 -o ! -perm 0644 \) 2>/dev/null | wc -l)
echo "MOD_BAD=$MOD_BAD"

FW_NONROOT=$(find "$M2/lib/firmware" -maxdepth 1 -type f \( ! -uid 0 -o ! -gid 0 \) 2>/dev/null | wc -l)
echo "FW_NONROOT=$FW_NONROOT"

# Overlay comparison against Documentation/gs101/rootfs (excluding sanitized MINDSTORMS.nmconnection PSK)
OVERLAY_MISSING=0
OVERLAY_DIFF=0
while IFS= read -r rel; do
    if [ -L "$REPO_ROOTFS/$rel" ]; then
        if [ ! -L "$M2/$rel" ] || [ "$(readlink "$REPO_ROOTFS/$rel")" != "$(readlink "$M2/$rel")" ]; then
            echo "OVERLAY_SYMLINK_ISSUE=$rel"
            OVERLAY_DIFF=$((OVERLAY_DIFF + 1))
        fi
    elif [ -f "$REPO_ROOTFS/$rel" ]; then
        if [ ! -f "$M2/$rel" ]; then
            echo "OVERLAY_MISSING_FILE=$rel"
            OVERLAY_MISSING=$((OVERLAY_MISSING + 1))
        elif [ "$rel" = "etc/NetworkManager/system-connections/MINDSTORMS.nmconnection" ]; then
            if grep -q "^psk=." "$M2/$rel" 2>/dev/null; then
                echo "NM_PSK_PRESENT=true"
            else
                echo "NM_PSK_PRESENT=false"
            fi
        elif ! cmp -s "$REPO_ROOTFS/$rel" "$M2/$rel"; then
            echo "OVERLAY_DIFF_FILE=$rel"
            OVERLAY_DIFF=$((OVERLAY_DIFF + 1))
        fi
    fi
done < <(cd "$REPO_ROOTFS" && find . \( -type f -o -type l \) ! -name "manifest*" | sed 's|^\./||' | LC_ALL=C sort)

echo "OVERLAY_MISSING=$OVERLAY_MISSING"
echo "OVERLAY_DIFF=$OVERLAY_DIFF"

# Check Issue #14 Bluetooth boot fix specifically
BT_OK=true
for f in usr/local/bin/gs101-bt-init.sh etc/systemd/system/gs101-bt-init.service \
         lib/modules/7.3.0-rc6-gs101/extra/hci_uart.ko \
         lib/modules/7.3.0-rc6-gs101/extra/btbcm.ko; do
    [ -f "$M2/$f" ] || BT_OK=false
done
for s in etc/systemd/system/multi-user.target.wants/gs101-bt-init.service \
         etc/systemd/system/bluetooth.target.wants/gs101-bt-init.service; do
    if [ -L "$M2/$s" ] && [ "$(readlink "$M2/$s")" = "/etc/systemd/system/gs101-bt-init.service" ]; then
        :
    else
        BT_OK=false
    fi
done
echo "BT_INIT_COMPLETE=$BT_OK"

# Check capabilities & xattrs count
CAPS_CNT=$(getcap -r "$M2" 2>/dev/null | wc -l)
echo "CAPS_CNT=$CAPS_CNT"

# Check residual wlan0-up.service conflict (check symlink with -L since target is /etc/...)
if [ -L "$M2/etc/systemd/system/sys-subsystem-net-devices-wlan0.device.wants/wlan0-up.service" ] || \
   [ -e "$M2/etc/systemd/system/sys-subsystem-net-devices-wlan0.device.wants/wlan0-up.service" ]; then
    echo "WLAN0_UP_DEVICE_WANT=true"
else
    echo "WLAN0_UP_DEVICE_WANT=false"
fi

# Check performance-governor lock removed
if [ -e "$M2/etc/systemd/system/gs101-cpufreq-performance.service" ] || \
   [ -L "$M2/etc/systemd/system/sysinit.target.wants/gs101-cpufreq-performance.service" ]; then
    echo "PERF_LOCK_PRESENT=true"
else
    echo "PERF_LOCK_PRESENT=false"
fi

# Check Issue #20 hardcoded WLR_DRM_DEVICES=/dev/dri/card0 removed & quiet printk configured
if grep -q "WLR_DRM_DEVICES=/dev/dri/card0" "$M2/home/user/.config/systemd/user/phosh-session.service" 2>/dev/null; then
    echo "PHOSH_CARD0_HARDCODED=true"
else
    echo "PHOSH_CARD0_HARDCODED=false"
fi
if grep -q "kernel\.printk = [0-4]" "$M2/etc/sysctl.d/90-mb010-selfreset.conf" 2>/dev/null; then
    echo "QUIET_PRINTK=true"
else
    echo "QUIET_PRINTK=false"
fi
if [ -x "$M2/usr/local/bin/gs101-bootctrl" ] && \
   [ -L "$M2/etc/systemd/system/multi-user.target.wants/gs101-mark-boot-successful.service" ] && \
   [ "$(readlink "$M2/etc/systemd/system/multi-user.target.wants/gs101-mark-boot-successful.service")" = "/etc/systemd/system/gs101-mark-boot-successful.service" ]; then
    echo "BOOTCTRL_ENABLED=true"
else
    echo "BOOTCTRL_ENABLED=false"
fi
if [ -x "$M2/usr/local/bin/gs101-phosh-launch" ] && \
   grep -q '^ExecStart=/usr/libexec/phosh -U$' "$M2/etc/systemd/user/mobi.phosh.Shell.service.d/90-unlocked.conf" 2>/dev/null; then
    echo "PHOSH_UNLOCK_OK=true"
else
    echo "PHOSH_UNLOCK_OK=false"
fi
if grep -q '^Storage=persistent$' "$M2/etc/systemd/journald.conf.d/90-mb010-size.conf" 2>/dev/null && \
   grep -q '^SystemMaxUse=128M$' "$M2/etc/systemd/journald.conf.d/90-mb010-size.conf" 2>/dev/null; then
    echo "JOURNAL_CONF_OK=true"
else
    echo "JOURNAL_CONF_OK=false"
fi
if PATH="$PATH:/usr/sbin:/sbin" tune2fs -l "${L}p2" 2>/dev/null | grep -q "orphan_file"; then
    echo "ORPHAN_FILE_PRESENT=true"
else
    echo "ORPHAN_FILE_PRESENT=false"
fi
if grep -q '^PermitRootLogin prohibit-password$' "$M2/etc/ssh/sshd_config.d/60-issue1-key-only.conf" 2>/dev/null && \
   [ -s "$M2/root/.ssh/authorized_keys" ] && \
   [ -s "$M2/home/user/.ssh/authorized_keys" ] && \
   cmp -s "$M2/root/.ssh/authorized_keys" "$M2/home/user/.ssh/authorized_keys"; then
    echo "ROOT_SSH_OK=true"
else
    echo "ROOT_SSH_OK=false"
fi
if [ -L "$M2/etc/systemd/system/sysinit.target.wants/systemd-pstore.service" ]; then
    echo "PSTORE_OK=true"
else
    echo "PSTORE_OK=false"
fi
if grep -q '^blacklist hci_uart$' "$M2/etc/modprobe.d/99-gs101-bt-defer.conf" 2>/dev/null && \
   ! grep -qE '^[[:space:]]*hci_uart([[:space:]]|$)' "$M2/etc/modules-load.d/bluetooth.conf" 2>/dev/null; then
    echo "BT_DEFER_OK=true"
else
    echo "BT_DEFER_OK=false"
fi
if grep -q '^blacklist gs101_drm$' "$M2/etc/modprobe.d/99-gs101-drm-defer.conf" 2>/dev/null && \
   grep -q '^blacklist mailbox_wc$' "$M2/etc/modprobe.d/99-gs101-audio-defer.conf" 2>/dev/null; then
    echo "MOD_DEFER_OK=true"
else
    echo "MOD_DEFER_OK=false"
fi
if [ -f "$M2/etc/modprobe.d/99-gs101-bcmdhd-defer.conf" ] && \
   ! grep -q '^blacklist bcmdhd$' "$M2/etc/modprobe.d/99-gs101-bcmdhd-defer.conf" 2>/dev/null && \
   grep -q '^options bcmdhd dhd_msg_level=1$' "$M2/etc/modprobe.d/99-gs101-bcmdhd-defer.conf" 2>/dev/null && \
   [ "$(readlink "$M2/etc/systemd/system/multi-user.target.wants/gs101-wifi-load.service" 2>/dev/null)" = "/etc/systemd/system/gs101-wifi-load.service" ]; then
    echo "WIFI_LOAD_OK=true"
else
    echo "WIFI_LOAD_OK=false"
fi
if [ -f "$M2/etc/polkit-1/rules.d/50-gs101-phosh-inhibit.rules" ] && \
   grep -q '^HandlePowerKey=ignore$' "$M2/etc/systemd/logind.conf.d/90-gs101-power.conf" 2>/dev/null && \
   grep -q '^IdleAction=ignore$' "$M2/etc/systemd/logind.conf.d/90-gs101-power.conf" 2>/dev/null && \
   grep -q '^AllowSuspend=no$' "$M2/etc/systemd/sleep.conf.d/90-gs101-nosuspend.conf" 2>/dev/null && \
   [ "$(readlink "$M2/etc/systemd/system/sleep.target" 2>/dev/null)" = "/dev/null" ] && \
   [ "$(readlink "$M2/etc/systemd/system/suspend.target" 2>/dev/null)" = "/dev/null" ] && \
   [ "$(readlink "$M2/etc/systemd/system/hibernate.target" 2>/dev/null)" = "/dev/null" ] && \
   [ "$(readlink "$M2/etc/systemd/system/hybrid-sleep.target" 2>/dev/null)" = "/dev/null" ] && \
   [ "$(readlink "$M2/etc/systemd/system/suspend-then-hibernate.target" 2>/dev/null)" = "/dev/null" ] && \
   [ "$(readlink "$M2/etc/systemd/system/systemd-suspend.service" 2>/dev/null)" = "/dev/null" ] && \
   [ ! -e "$M2/usr/local/sbin/gs101-suspend-gate" ] && \
   [ ! -e "$M2/etc/systemd/system/gs101-suspend-gate.service" ] && \
   [ ! -e "$M2/etc/systemd/system/multi-user.target.wants/gs101-suspend-gate.service" ] && \
   grep -q '^z /sys/power/state 0444 ' "$M2/etc/tmpfiles.d/90-gs101-no-suspend.conf" 2>/dev/null && \
   [ -f "$M2/etc/systemd/system/gs101-power-state-ro.service" ] && \
   [ "$(readlink "$M2/etc/systemd/system/sysinit.target.wants/gs101-power-state-ro.service" 2>/dev/null)" = "/etc/systemd/system/gs101-power-state-ro.service" ] && \
   [ -f "$M2/usr/share/backgrounds/gs101-wallpaper.svg" ] && \
   grep -q "sleep-inactive-ac-type='nothing'" "$M2/etc/dconf/db/local.d/00-no-lockscreen" 2>/dev/null && \
   grep -q '^idle-delay=uint32 300$' "$M2/etc/dconf/db/local.d/00-no-lockscreen" 2>/dev/null && \
   ! grep -q '^/org/gnome/desktop/session/idle-delay$' "$M2/etc/dconf/db/local.d/locks/00-no-lockscreen" 2>/dev/null && \
   grep -q 'pam_systemd\.so' "$M2/etc/pam.d/phosh" 2>/dev/null && \
   [ -L "$M2/etc/systemd/system/graphical.target.wants/gs101-phosh.service" ] && \
   [ ! -e "$M2/home/user/.config/systemd/user/default.target.wants/phosh-session.service" ]; then
    echo "POWER_WAKE_OK=true"
else
    echo "POWER_WAKE_OK=false"
fi

if [ ! -e "$M2/usr/local/sbin/gs101-suspend-gate" ] && \
   [ ! -e "$M2/etc/systemd/system/gs101-suspend-gate.service" ] && \
   [ -f "$M2/etc/systemd/system/gs101-power-state-ro.service" ]; then
    echo "SUSPEND_LOCKDOWN_OK=true"
else
    echo "SUSPEND_LOCKDOWN_OK=false"
fi

if [ -x "$M2/usr/local/bin/gs101-thermal-log.sh" ] && \
   [ -f "$M2/etc/systemd/system/gs101-thermal-log.service" ] && \
   [ "$(readlink "$M2/etc/systemd/system/multi-user.target.wants/gs101-thermal-log.service" 2>/dev/null)" = "/etc/systemd/system/gs101-thermal-log.service" ]; then
    echo "THERMAL_LOG_SVC_OK=true"
else
    echo "THERMAL_LOG_SVC_OK=false"
fi

# Journal size
J_MB=$(du -sm "$M2/var/log/journal" 2>/dev/null | awk '{print $1}' || echo 0)
echo "JOURNAL_MB=$J_MB"
ROOT_AUDIT
)

echo "$AUDIT_OUT"

get_val() { echo "$AUDIT_OUT" | sed -n "s/^$1=//p" | head -n1; }

if [ "$(get_val SUBPARTS_OK)" = "true" ] && [ "$(get_val FDISK_PART_COUNT)" = "2" ]; then
    pass "losetup --sector-size 4096 -P enumerates p1+p2 and fdisk reports part_count=2"
else
    fail "losetup --sector-size 4096 -P failed to enumerate 2 subpartitions (part_count=$(get_val FDISK_PART_COUNT))"
fi

if [ "$(get_val E2FSCK_P1)" = "clean" ] && [ "$(get_val E2FSCK_P2)" = "clean" ]; then
    pass "e2fsck -n clean on both pmOS_boot (p1) and pmOS_root (p2)"
elif [ "$(get_val SUBPARTS_OK)" = "true" ]; then
    fail "e2fsck -n failed (p1=$(get_val E2FSCK_P1), p2=$(get_val E2FSCK_P2))"
fi

if [ -n "$EXPECT_BOOT_UUID" ] && [ "$(get_val SUBPARTS_OK)" = "true" ]; then
    P1_U=$(echo "$AUDIT_OUT" | sed -n 's/^P1_UUID=\([^ ]*\).*/\1/p')
    P2_U=$(echo "$AUDIT_OUT" | sed -n 's/^P2_UUID=\([^ ]*\).*/\1/p')
    if [ "$P1_U" = "$EXPECT_BOOT_UUID" ] && [ "$P2_U" = "$EXPECT_ROOT_UUID" ]; then
        pass "Boot pairing UUIDs match cand27-vendor_boot cmdline ($EXPECT_BOOT_UUID / $EXPECT_ROOT_UUID)"
    else
        fail "UUID mismatch vs vendor_boot ($P1_U vs $EXPECT_BOOT_UUID, $P2_U vs $EXPECT_ROOT_UUID)"
    fi
fi

if [ "$(get_val SUBPARTS_OK)" = "true" ]; then
    if [ "$(get_val BT_INIT_COMPLETE)" = "true" ]; then
        pass "Issue #14 gs101-bt-init service, script, symlinks, and patched extra BT modules present"
    else
        fail "Issue #14 gs101-bt-init boot fix incomplete or missing"
    fi

    OM=$(get_val OVERLAY_MISSING)
    OD=$(get_val OVERLAY_DIFF)
    if [ "$OM" = "0" ] && [ "$OD" = "0" ]; then
        pass "All repo Documentation/gs101/rootfs overlay files match"
    else
        warn "Repo overlay drift: missing=$OM, diff=$OD"
    fi

    if [ "$(get_val P1_NONROOT)" = "0" ] && [ "$(get_val FSTAB_OWNER)" = "0:0" ] && \
       [ "$(get_val ETC_BAD_PERM)" = "0" ] && [ "$(get_val MOD_BAD)" = "0" ] && \
       [ "$(get_val FW_NONROOT)" = "0" ]; then
        pass "Rootfs/boot ownership and directory/module permissions clean (0:0)"
    else
        warn "Ownership/permission anomalies: p1_nonroot=$(get_val P1_NONROOT), fstab=$(get_val FSTAB_OWNER), etc_bad=$(get_val ETC_BAD_PERM), mod_bad=$(get_val MOD_BAD), fw_nonroot=$(get_val FW_NONROOT)"
    fi

    if [ "$(get_val WLAN0_UP_DEVICE_WANT)" = "true" ]; then
        warn "Residual sys-subsystem-net-devices-wlan0.device.wants/wlan0-up.service present (known NM race)"
    fi

    if [ "$(get_val PERF_LOCK_PRESENT)" = "true" ]; then
        fail "gs101-cpufreq-performance.service lock still present in rootfs"
    else
        pass "Permanent cpufreq performance lock removed from rootfs"
    fi

    if [ "$(get_val PHOSH_CARD0_HARDCODED)" = "true" ]; then
        fail "phosh-session.service still hardcodes WLR_DRM_DEVICES=/dev/dri/card0"
    else
        pass "Issue #20 phosh-session uses dynamic DRM/render detection"
    fi

    if [ "$(get_val QUIET_PRINTK)" = "true" ]; then
        pass "Issue #21 quiet console kernel.printk sysctl configured"
    else
        fail "Issue #21 quiet kernel.printk missing in sysctl.d/90-mb010-selfreset.conf"
    fi

    if [ "$(get_val BOOTCTRL_ENABLED)" = "true" ]; then
        pass "Issue #22 gs101-bootctrl & gs101-mark-boot-successful.service enabled"
    else
        fail "Issue #22 gs101-mark-boot-successful.service missing or disabled"
    fi

    if [ "$(get_val PHOSH_UNLOCK_OK)" = "true" ]; then
        pass "Issue #23 Phosh unattended unlock (-U) drop-in and DRM launcher present"
    else
        fail "Issue #23 Phosh unlock drop-in or gs101-phosh-launch missing"
    fi

    if [ "$(get_val POWER_WAKE_OK)" = "true" ]; then
        pass "Issue #25 power-key inhibit polkit, logind ignore, idle-suspend lock, and SVG wallpaper present"
    else
        fail "Issue #25 power-key/wallpaper/no-idle-blank config incomplete"
    fi

    if [ "$(get_val SUSPEND_LOCKDOWN_OK)" = "true" ]; then
        pass "Issue #24 gs101-suspend-gate/allow-flag removed and /sys/power/state read-only lockdown present"
    else
        fail "Issue #24 suspend-gate still present or /sys/power/state read-only lockdown missing"
    fi

    if [ "$(get_val THERMAL_LOG_SVC_OK)" = "true" ]; then
        pass "Issue #33 gs101-thermal-log.service and 1 Hz logger script enabled"
    else
        fail "Issue #33 gs101-thermal-log.service or logger script missing"
    fi

    JMB=$(get_val JOURNAL_MB)
    if [ "$(get_val JOURNAL_CONF_OK)" = "true" ] && [ "${JMB:-9999}" -le 128 ]; then
        pass "Issue #26 journald Storage=persistent + SystemMaxUse=128M configured (${JMB} MiB)"
    elif [ "$(get_val JOURNAL_CONF_OK)" != "true" ]; then
        fail "Issue #26 /etc/systemd/journald.conf.d/90-mb010-size.conf missing Storage=persistent/SystemMaxUse=128M"
    else
        warn "/var/log/journal occupies ${JMB} MiB (> 128 MiB cap) in snapshot image"
    fi

    if [ "$(get_val ORPHAN_FILE_PRESENT)" = "false" ]; then
        pass "ext4 orphan_file feature cleared on p2 (prevents initramfs e2fsck keywait)"
    else
        fail "ext4 orphan_file feature still enabled on p2"
    fi

    if [ "$(get_val ROOT_SSH_OK)" = "true" ]; then
        pass "Key-only root SSH enabled (PermitRootLogin prohibit-password, synced authorized_keys)"
    else
        fail "Key-only root SSH config or /root/.ssh/authorized_keys sync incomplete"
    fi

    if [ "$(get_val PSTORE_OK)" = "true" ]; then
        pass "systemd-pstore.service enabled in sysinit.target.wants"
    else
        fail "systemd-pstore.service missing from sysinit.target.wants"
    fi

    if [ "$(get_val BT_DEFER_OK)" = "true" ]; then
        pass "Bluetooth hci_uart autoload deferred to gs101-bt-init (prevents 0x140c -16 race)"
    else
        fail "99-gs101-bt-defer.conf missing blacklist hci_uart or bluetooth.conf still autoloads hci_uart"
    fi

    if [ "$(get_val MOD_DEFER_OK)" = "true" ]; then
        pass "Experimental DPU/DSI (#27) and AoC/CS35L41 (#28) modules deferred for safe boot"
    else
        fail "99-gs101-drm-defer.conf or 99-gs101-audio-defer.conf missing deferral blacklists"
    fi

    if [ "$(get_val WIFI_LOAD_OK)" = "true" ]; then
        pass "bcmdhd blacklist removed (dhd_msg_level=1) and gs101-wifi-load.service enabled"
    else
        fail "bcmdhd still blacklisted or gs101-wifi-load.service disabled"
    fi

    if [ "${VENDOR_DEBUG_SHELL:-}" = "true" ]; then
        pass "vendor_boot cmdline asserts pmos.debug-shell present (boot-rescue-decision.md)"
    elif [ "${VENDOR_DEBUG_SHELL:-}" = "false" ]; then
        fail "vendor_boot cmdline missing pmos.debug-shell (violates boot-rescue-decision.md)"
    fi

    if [ "${INITRAMFS_NO_KEYWAIT:-}" = "true" ] && [ "${INITRAMFS_TIMEOUT_60:-}" = "true" ]; then
        pass "initramfs debug shell preserves 60s auto-continue with zero key wait"
    elif [ -n "${INITRAMFS_NO_KEYWAIT:-}" ] || [ -n "${INITRAMFS_TIMEOUT_60:-}" ]; then
        fail "initramfs check failed (no_keywait=${INITRAMFS_NO_KEYWAIT:-unknown}, timeout_60s=${INITRAMFS_TIMEOUT_60:-unknown})"
    fi

    if [ "${INITRAMFS_BT_DEFER:-}" = "true" ]; then
        pass "initramfs vendor_ramdisk00 defers hci_uart until rootfs firmware mounts (#31)"
    elif [ "${INITRAMFS_BT_DEFER:-}" = "false" ]; then
        fail "initramfs vendor_ramdisk00 missing 99-gs101-bt-defer.conf or autoloads hci_uart"
    fi
fi

if [ -n "$THERMAL_HOST" ]; then
    if "${SCRIPT_DIR}/verify-thermal-guard.sh" --host "$THERMAL_HOST" --max-temp-c "$THERMAL_MAX_C"; then
        pass "Live thermal guard <= ${THERMAL_MAX_C}C after 5 min idle (${THERMAL_HOST})"
    else
        fail "Live thermal guard failed (> ${THERMAL_MAX_C}C or performance lock) on ${THERMAL_HOST}"
    fi
elif [ -n "$THERMAL_LOG" ]; then
    if [ ! -f "$THERMAL_LOG" ]; then
        fail "Thermal guard log not found: $THERMAL_LOG"
    else
        MAX_MC=$((THERMAL_MAX_C * 1000))
        OVER=$(awk -v max="$MAX_MC" '/THERMAL_ZONE/ { for (i=1;i<=NF;i++) if ($i ~ /^temp_mc=/) { split($i,a,"="); if (a[2]+0 > max) print $0 } }' "$THERMAL_LOG")
        ZCNT=$(grep -c '^THERMAL_ZONE ' "$THERMAL_LOG" || true)
        if [ "$ZCNT" -gt 0 ] && [ -z "$OVER" ]; then
            pass "Logged thermal guard ($THERMAL_LOG): $ZCNT reading(s) <= ${THERMAL_MAX_C}C"
        else
            fail "Logged thermal guard failed ($THERMAL_LOG): zones=$ZCNT over=${OVER:-none}"
        fi
    fi
fi

echo "=== Audit Summary: PASS=$PASS WARN=$WARN FAIL=$FAIL ==="
[ "$FAIL" -eq 0 ]
