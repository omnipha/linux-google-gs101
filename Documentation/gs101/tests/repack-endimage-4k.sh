#!/usr/bin/env bash
# Documentation/gs101/tests/repack-endimage-4k.sh
# Non-destructive offline repackager: copies a 512B-sector or damaged snapshot-derived
# raven userdata image into a NEW 4096-byte-sector GPT image, preserving the original
# backup untouched, and applies verified Issue #14 / cand27 overlay & permission fixes.
#
# Zero device I/O; never overwrites the source snapshot.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
SRC_IMG="/home/gregor/phone-second-life-data/mb010/image-snapshots/endimage-live-20261202.img"
DST_IMG="/home/gregor/phone-second-life-data/mb010/image-snapshots/endimage-live-20261202-4k-fixed.img"
REPO_ROOTFS="${REPO_ROOT}/Documentation/gs101/rootfs"
VENDOR_BOOT="${VENDOR_BOOT:-}"
FORCE=0

while [ $# -gt 0 ]; do
    case "$1" in
        --src) SRC_IMG="$2"; shift 2 ;;
        --dst) DST_IMG="$2"; shift 2 ;;
        --repo-rootfs) REPO_ROOTFS="$2"; shift 2 ;;
        --vendor-boot) VENDOR_BOOT="$2"; shift 2 ;;
        --force) FORCE=1; shift ;;
        -h|--help)
            echo "Usage: $0 [--src PATH] [--dst PATH] [--repo-rootfs PATH] [--vendor-boot PATH] [--force]"
            exit 0
            ;;
        *) shift ;;
    esac
done

SRC_REAL="$(realpath "$SRC_IMG")"
DST_REAL="$(realpath -m "$DST_IMG")"
if [ "$SRC_REAL" = "$DST_REAL" ]; then
    echo "FATAL: --dst must NOT equal --src (never overwrite source snapshot)" >&2
    exit 1
fi
if [ ! -f "$SRC_REAL" ]; then
    echo "FATAL: Source image not found: $SRC_REAL" >&2
    exit 1
fi
if [ -e "$DST_REAL" ] && [ "$FORCE" -ne 1 ]; then
    echo "FATAL: Destination already exists: $DST_REAL (pass --force on a non-source path to replace)" >&2
    exit 1
fi

echo "=== Repacking GS101 (raven) 4K-Sector Image ==="
echo "Source (untouched): $SRC_REAL"
echo "Target (new copy):  $DST_REAL"

# Inspect source partition byte offsets and filesystem sizes
SRC_INFO=$(python3 - "$SRC_REAL" <<'PY'
import struct, sys

p = sys.argv[1]
with open(p, "rb") as f:
    f.seek(0, 2)
    fsize = f.tell()
    # Support either 512B or 4096B source GPT
    for sec in (4096, 512):
        f.seek(sec)
        hdr = f.read(92)
        if hdr[:8] == b"EFI PART":
            part_lba, num_parts, part_sz = struct.unpack("<QII", hdr[72:88])
            f.seek(part_lba * sec)
            ptab = f.read(num_parts * part_sz)
            parts = []
            for i in range(num_parts):
                e = ptab[i*part_sz:(i+1)*part_sz]
                ptype, pguid, slba, elba = struct.unpack("<16s16sQQ", e[:48])
                if ptype != b"\x00"*16:
                    parts.append((slba * sec, (elba - slba + 1) * sec))
            if len(parts) == 2:
                # Check ext block sizes/counts to avoid copying trailing unaligned padding
                sizes = []
                for off, plen in parts:
                    f.seek(off + 1024)
                    sb = f.read(1024)
                    magic = struct.unpack("<H", sb[0x38:0x3a])[0]
                    assert magic == 0xef53, f"Not ext fs at {off}"
                    blocks = struct.unpack("<I", sb[4:8])[0]
                    bsize = 1024 << struct.unpack("<I", sb[0x18:0x1c])[0]
                    fs_bytes = blocks * bsize
                    assert fs_bytes <= plen, f"FS {fs_bytes} exceeds part {plen}"
                    sizes.append((off, fs_bytes))
                print(f"F_SIZE={fsize}")
                print(f"P1_OFF={sizes[0][0]} P1_LEN={sizes[0][1]}")
                print(f"P2_OFF={sizes[1][0]} P2_LEN={sizes[1][1]}")
                sys.exit(0)
raise SystemExit("Could not locate 2 ext partitions in source GPT")
PY
)
echo "$SRC_INFO"
eval "$SRC_INFO"

# Validate 4K alignment & 5-sector backup GPT reservation at end of target file
if [ $((F_SIZE % 4096)) -ne 0 ] || [ $((P1_LEN % 4096)) -ne 0 ] || [ $((P2_LEN % 4096)) -ne 0 ]; then
    echo "FATAL: Image or filesystem sizes are not 4096-byte aligned" >&2
    exit 1
fi

TOTAL_4K=$((F_SIZE / 4096))
P1_SLBA=2048
P1_SECTORS=$((P1_LEN / 4096))
P1_ELBA=$((P1_SLBA + P1_SECTORS - 1))
P2_SLBA=$((P1_ELBA + 1))
P2_SECTORS=$((P2_LEN / 4096))
P2_ELBA=$((P2_SLBA + P2_SECTORS - 1))
LAST_USABLE_4K=$((TOTAL_4K - 6)) # reserve 4 sectors backup table + 1 sector backup header

if [ "$P2_ELBA" -gt "$LAST_USABLE_4K" ]; then
    echo "FATAL: P2 end LBA ($P2_ELBA) exceeds last usable 4K LBA ($LAST_USABLE_4K)" >&2
    exit 1
fi

echo "Target 4K geometry: total=${TOTAL_4K} sectors, p1=${P1_SLBA}..${P1_ELBA}, p2=${P2_SLBA}..${P2_ELBA} (last_usable=${LAST_USABLE_4K})"

TMP_DST="${DST_REAL}.tmp.$$"
rm -f "$TMP_DST"
truncate -s "$F_SIZE" "$TMP_DST"

sudo bash -s "$SRC_REAL" "$TMP_DST" "$REPO_ROOTFS" \
    "$P1_OFF" "$P1_LEN" "$P2_OFF" "$P2_LEN" \
    "$P1_SLBA" "$P1_ELBA" "$P2_SLBA" "$P2_ELBA" <<'ROOT_REPACK'
set -euo pipefail
SRC="$1"
DST="$2"
REPO_ROOTFS="$3"
P1_OFF="$4"
P1_LEN="$5"
P2_OFF="$6"
P2_LEN="$7"
P1_SLBA="$8"
P1_ELBA="$9"
P2_SLBA="${10}"
P2_ELBA="${11}"

# 1. Attach DST with 4096-byte logical sectors and write clean 4K GPT matching pmbootstrap raven layout
L_DST=$(losetup -f --show --sector-size 4096 "$DST")
M1=""
M2=""
cleanup() {
    [ -n "$M1" ] && umount "$M1" 2>/dev/null || true
    [ -n "$M2" ] && umount "$M2" 2>/dev/null || true
    [ -n "$M1" ] && rmdir "$M1" 2>/dev/null || true
    [ -n "$M2" ] && rmdir "$M2" 2>/dev/null || true
    losetup -d "$L_DST" 2>/dev/null || true
}
trap cleanup EXIT

PATH="$PATH:/usr/sbin:/sbin" sgdisk --zap-all "$L_DST" >/dev/null
PATH="$PATH:/usr/sbin:/sbin" sgdisk \
    -n "1:${P1_SLBA}:${P1_ELBA}" -t 1:EF00 -c 1:primary -u 1:2941dafd-c5c3-4762-ac05-ae71b518481f \
    -n "2:${P2_SLBA}:${P2_ELBA}" -t 2:8305 -c 2:primary -u 2:f39013be-b368-4815-ab3a-0c8a896bc09c \
    -U 9fe7dc65-73df-4740-9077-ff7325a92730 \
    "$L_DST" >/dev/null

partprobe "$L_DST" 2>/dev/null || blockdev --rereadpt "$L_DST"
udevadm settle 2>/dev/null || sleep 1

# 2. Sparsely copy ext2/ext4 partition payloads from SRC into DST 4K subpartitions
python3 - "$SRC" "${L_DST}p1" "$P1_OFF" "$P1_LEN" <<'PY'
import sys
src, dst, off, length = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4])
bs = 1024 * 1024
zeros = b"\x00" * bs
rem = length
with open(src, "rb") as sf, open(dst, "r+b") as df:
    sf.seek(off)
    pos = 0
    while rem > 0:
        n = min(bs, rem)
        buf = sf.read(n)
        if not buf:
            raise RuntimeError("Unexpected EOF")
        if buf != (zeros if n == bs else b"\x00" * n):
            df.seek(pos)
            df.write(buf)
        pos += n
        rem -= n
    df.flush()
PY

python3 - "$SRC" "${L_DST}p2" "$P2_OFF" "$P2_LEN" <<'PY'
import sys
src, dst, off, length = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4])
bs = 1024 * 1024
zeros = b"\x00" * bs
rem = length
with open(src, "rb") as sf, open(dst, "r+b") as df:
    sf.seek(off)
    pos = 0
    while rem > 0:
        n = min(bs, rem)
        buf = sf.read(n)
        if not buf:
            raise RuntimeError("Unexpected EOF")
        if buf != (zeros if n == bs else b"\x00" * n):
            df.seek(pos)
            df.write(buf)
        pos += n
        rem -= n
    df.flush()
PY

# 3. Pre-mount filesystem integrity check & clear orphan_file so older e2fsck never triggers key-wait
if PATH="$PATH:/usr/sbin:/sbin" tune2fs -l "${L_DST}p2" 2>/dev/null | grep -q "orphan_file"; then
    PATH="$PATH:/usr/sbin:/sbin" tune2fs -O ^orphan_file "${L_DST}p2"
fi
PATH="$PATH:/usr/sbin:/sbin" e2fsck -f -y "${L_DST}p1"
PATH="$PATH:/usr/sbin:/sbin" e2fsck -f -y "${L_DST}p2"

# 4. Mount temporarily to apply safe offline metadata & Issue #14 / cand27 overlay fixes
M1=$(mktemp -d /tmp/gs101-repack-p1-XXXXXX)
M2=$(mktemp -d /tmp/gs101-repack-p2-XXXXXX)
mount "${L_DST}p1" "$M1"
mount "${L_DST}p2" "$M2"

# Fix p1 (pmOS_boot) ownership (was gregor:gregor)
chown -R 0:0 "$M1"

# Fix p2 /etc/fstab ownership and restrictive 0700 uid-10000 directory modes
chown 0:0 "$M2/etc/fstab"
chmod 0644 "$M2/etc/fstab"

for d in \
    etc/systemd etc/systemd/system etc/systemd/user etc/systemd/user/mobi.phosh.Shell.service.d etc/systemd/resolved.conf.d etc/systemd/journald.conf.d etc/systemd/logind.conf.d \
    etc/dconf etc/dconf/db etc/dconf/db/local.d etc/dconf/db/local.d/locks \
    etc/polkit-1 etc/polkit-1/rules.d \
    usr/share/backgrounds \
    etc/pulse etc/pulse/default.pa.d \
    etc/udev etc/udev/rules.d \
    etc/modules-load.d etc/modprobe.d etc/NetworkManager/conf.d \
    etc/iptables etc/init.d etc/phosh etc/sysctl.d etc/nftables.d etc/tmpfiles.d
do
    if [ -d "$M2/$d" ]; then
        chown 0:0 "$M2/$d"
        chmod 0755 "$M2/$d"
    fi
done

# Fix extra modules & firmware ownership/permissions and sync updated modules/firmware if staged
if [ -n "${CAND29_MODS:-}" ]; then
    MODS_SRC="$CAND29_MODS"
elif [ -d "/home/gregor/phone-second-life-data/mb010/cand-images/cand31-modules" ]; then
    MODS_SRC="/home/gregor/phone-second-life-data/mb010/cand-images/cand31-modules"
else
    MODS_SRC="/home/gregor/phone-second-life-data/mb010/cand-images/cand29-modules"
fi
CAND29_FW="${CAND29_FW:-/home/gregor/phone-second-life-data/mb010/cand-images/cand29-firmware}"
if [ -d "$MODS_SRC" ]; then
    mkdir -p "$M2/lib/modules/7.3.0-rc6-gs101/extra"
    rm -rf "$M2/lib/modules/7.3.0-rc6-gs101/kernel"
    rm -f "$M2/lib/modules/7.3.0-rc6-gs101/extra/"*.bak "$M2/lib/modules/7.3.0-rc6-gs101/extra/"*.orig \
          "$M2/lib/modules/7.3.0-rc6-gs101/extra/"{af_alg,algif_hash,algif_skcipher,cmac,ecc,ecdh_generic}.ko \
          "$M2/lib/modules/7.3.0-rc6-gs101/extra/snd-compress.ko"*
    cp -a "$MODS_SRC/"* "$M2/lib/modules/7.3.0-rc6-gs101/"
    PATH="$PATH:/usr/sbin:/sbin" depmod -b "$M2" 7.3.0-rc6-gs101
    find "$M2/lib/modules/7.3.0-rc6-gs101" -type d -exec chown 0:0 {} + -exec chmod 0755 {} +
    find "$M2/lib/modules/7.3.0-rc6-gs101" -type f -exec chown 0:0 {} + -exec chmod 0644 {} +
elif [ -d "$M2/lib/modules/7.3.0-rc6-gs101/extra" ]; then
    chown -R 0:0 "$M2/lib/modules/7.3.0-rc6-gs101/extra"
    chmod 0755 "$M2/lib/modules/7.3.0-rc6-gs101/extra"
    chmod 0644 "$M2/lib/modules/7.3.0-rc6-gs101/extra/"*.ko
fi
if [ -d "$CAND29_FW" ] && [ -d "$M2/lib/firmware" ]; then
    cp -a "$CAND29_FW/"* "$M2/lib/firmware/"
fi
if [ -d "$M2/lib/firmware" ]; then
    find "$M2/lib/firmware" -maxdepth 2 -type f -exec chown 0:0 {} + -exec chmod 0644 {} +
    if [ -e "$M2/lib/firmware/s6sy79x.bin" ] && [ ! -e "$M2/lib/firmware/s6sy791.bin" ]; then
        ln -s s6sy79x.bin "$M2/lib/firmware/s6sy791.bin"
    fi
fi

# Install Issue #14 Bluetooth boot fix (de25d3faf) and sync non-secret cand27/main overlay files
# Note: MINDSTORMS.nmconnection is intentionally NOT overwritten so live PSK on the snapshot is preserved.
install -D -o 0 -g 0 -m 0755 \
    "$REPO_ROOTFS/usr/local/bin/gs101-bt-init.sh" \
    "$M2/usr/local/bin/gs101-bt-init.sh"
install -D -o 0 -g 0 -m 0644 \
    "$REPO_ROOTFS/etc/systemd/system/gs101-bt-init.service" \
    "$M2/etc/systemd/system/gs101-bt-init.service"
mkdir -p "$M2/etc/systemd/system/multi-user.target.wants" "$M2/etc/systemd/system/bluetooth.target.wants" "$M2/etc/systemd/system/sysinit.target.wants"
ln -sfn /etc/systemd/system/gs101-bt-init.service \
    "$M2/etc/systemd/system/multi-user.target.wants/gs101-bt-init.service"
ln -sfn /etc/systemd/system/gs101-bt-init.service \
    "$M2/etc/systemd/system/bluetooth.target.wants/gs101-bt-init.service"
rm -f "$M2/etc/systemd/system/sysinit.target.wants/gs101-cpufreq-performance.service" \
      "$M2/etc/systemd/system/gs101-cpufreq-performance.service"
ln -sfn /etc/systemd/system/gs101-wifi-load.service \
    "$M2/etc/systemd/system/multi-user.target.wants/gs101-wifi-load.service"

install -D -o 0 -g 0 -m 0644 \
    "$REPO_ROOTFS/etc/sysctl.d/90-mb010-selfreset.conf" \
    "$M2/etc/sysctl.d/90-mb010-selfreset.conf"
install -D -o 0 -g 0 -m 0644 \
    "$REPO_ROOTFS/etc/systemd/system/gs101-nat.service" \
    "$M2/etc/systemd/system/gs101-nat.service"
install -D -o 0 -g 0 -m 0644 \
    "$REPO_ROOTFS/etc/NetworkManager/conf.d/90-mb010.conf" \
    "$M2/etc/NetworkManager/conf.d/90-mb010.conf"
install -D -o 0 -g 0 -m 0644 \
    "$REPO_ROOTFS/usr/share/glib-2.0/schemas/00_org.gnome.desktop.interface.gschema.override" \
    "$M2/usr/share/glib-2.0/schemas/00_org.gnome.desktop.interface.gschema.override"
install -D -o 0 -g 0 -m 0644 \
    "$REPO_ROOTFS/etc/modules-load.d/gs101-wifi.conf" \
    "$M2/etc/modules-load.d/gs101-wifi.conf"
install -D -o 0 -g 0 -m 0644 \
    "$REPO_ROOTFS/etc/modules-load.d/bluetooth.conf" \
    "$M2/etc/modules-load.d/bluetooth.conf"
rm -f "$M2/etc/modprobe.d/99-issue15-no-bcmdhd.conf"
rm -f "$M2/etc/systemd/system/sys-subsystem-net-devices-wlan0.device.wants/wlan0-up.service"
install -D -o 0 -g 0 -m 0644 \
    "$REPO_ROOTFS/etc/modprobe.d/99-gs101-bcmdhd-defer.conf" \
    "$M2/etc/modprobe.d/99-gs101-bcmdhd-defer.conf"
install -D -o 0 -g 0 -m 0644 \
    "$REPO_ROOTFS/etc/modprobe.d/99-gs101-bt-defer.conf" \
    "$M2/etc/modprobe.d/99-gs101-bt-defer.conf"
install -D -o 0 -g 0 -m 0644 \
    "$REPO_ROOTFS/etc/modprobe.d/99-gs101-drm-defer.conf" \
    "$M2/etc/modprobe.d/99-gs101-drm-defer.conf"
install -D -o 0 -g 0 -m 0644 \
    "$REPO_ROOTFS/etc/modprobe.d/99-gs101-audio-defer.conf" \
    "$M2/etc/modprobe.d/99-gs101-audio-defer.conf"
install -D -o 0 -g 0 -m 0440 \
    "$REPO_ROOTFS/etc/ssh/sshd_config.d/60-issue1-key-only.conf" \
    "$M2/etc/ssh/sshd_config.d/60-issue1-key-only.conf"
if [ -f "$M2/home/user/.ssh/authorized_keys" ]; then
    install -d -o 0 -g 0 -m 0700 "$M2/root/.ssh"
    install -o 0 -g 0 -m 0600 "$M2/home/user/.ssh/authorized_keys" "$M2/root/.ssh/authorized_keys"
fi
if [ -f "$M2/usr/lib/systemd/system/systemd-pstore.service" ]; then
    ln -sfn /usr/lib/systemd/system/systemd-pstore.service \
        "$M2/etc/systemd/system/sysinit.target.wants/systemd-pstore.service"
elif [ -f "$M2/lib/systemd/system/systemd-pstore.service" ]; then
    ln -sfn /usr/lib/systemd/system/systemd-pstore.service \
        "$M2/etc/systemd/system/sysinit.target.wants/systemd-pstore.service"
fi
install -D -o 0 -g 0 -m 0644 \
    "$REPO_ROOTFS/etc/systemd/journald.conf.d/90-mb010-size.conf" \
    "$M2/etc/systemd/journald.conf.d/90-mb010-size.conf"
if [ -d "$M2/var/log/journal" ]; then
    for jdir in "$M2/var/log/journal/"*; do
        [ -d "$jdir" ] || continue
        rm -f "$jdir/"*@*.journal~
        if command -v journalctl >/dev/null 2>&1; then
            journalctl --directory="$jdir" --vacuum-size=64M >/dev/null 2>&1 || true
        fi
        while [ "$(du -sm "$jdir" | awk '{print $1}')" -gt 96 ]; do
            oldest=$(find "$jdir" -maxdepth 1 -type f -name '*@*.journal*' -printf '%T@ %p\n' | sort -n | head -n1 | cut -d' ' -f2-)
            [ -n "$oldest" ] || break
            rm -f "$oldest"
        done
    done
fi
install -D -o 0 -g 0 -m 0644 \
    "$REPO_ROOTFS/etc/systemd/system/gs101-wifi-load.service" \
    "$M2/etc/systemd/system/gs101-wifi-load.service"
install -D -o 0 -g 0 -m 0644 \
    "$REPO_ROOTFS/etc/nftables.d/11-wlan0-ssh.nft" \
    "$M2/etc/nftables.d/11-wlan0-ssh.nft"
install -D -o 0 -g 0 -m 0644 \
    "$REPO_ROOTFS/etc/systemd/resolved.conf.d/90-mdns.conf" \
    "$M2/etc/systemd/resolved.conf.d/90-mdns.conf"
install -D -o 0 -g 0 -m 0644 \
    "$REPO_ROOTFS/etc/hostname" \
    "$M2/etc/hostname"
install -D -o 0 -g 0 -m 0644 \
    "$REPO_ROOTFS/etc/hosts" \
    "$M2/etc/hosts"
install -D -o 0 -g 0 -m 0644 \
    "$REPO_ROOTFS/etc/dconf/db/local.d/02-keyboard-audio" \
    "$M2/etc/dconf/db/local.d/02-keyboard-audio"
install -D -o 0 -g 0 -m 0644 \
    "$REPO_ROOTFS/etc/dconf/db/local.d/00-no-lockscreen" \
    "$M2/etc/dconf/db/local.d/00-no-lockscreen"
install -D -o 0 -g 0 -m 0644 \
    "$REPO_ROOTFS/etc/dconf/db/local.d/locks/00-no-lockscreen" \
    "$M2/etc/dconf/db/local.d/locks/00-no-lockscreen"
install -D -o 0 -g 0 -m 0644 \
    "$REPO_ROOTFS/etc/dconf/db/local" \
    "$M2/etc/dconf/db/local"
install -D -o 0 -g 0 -m 0644 \
    "$REPO_ROOTFS/etc/polkit-1/rules.d/50-gs101-phosh-inhibit.rules" \
    "$M2/etc/polkit-1/rules.d/50-gs101-phosh-inhibit.rules"
install -D -o 0 -g 0 -m 0644 \
    "$REPO_ROOTFS/etc/systemd/logind.conf.d/90-gs101-power.conf" \
    "$M2/etc/systemd/logind.conf.d/90-gs101-power.conf"
install -D -o 0 -g 0 -m 0644 \
    "$REPO_ROOTFS/etc/systemd/sleep.conf.d/90-gs101-nosuspend.conf" \
    "$M2/etc/systemd/sleep.conf.d/90-gs101-nosuspend.conf"
for unit in sleep.target suspend.target hibernate.target hybrid-sleep.target \
            suspend-then-hibernate.target systemd-suspend.service \
            systemd-hibernate.service systemd-hybrid-sleep.service \
            systemd-suspend-then-hibernate.service; do
    ln -sfn /dev/null "$M2/etc/systemd/system/$unit"
done
rm -f "$M2/usr/local/sbin/gs101-suspend-gate" \
      "$M2/etc/systemd/system/gs101-suspend-gate.service" \
      "$M2/etc/systemd/system/multi-user.target.wants/gs101-suspend-gate.service"
rmdir "$M2/usr/local/sbin" 2>/dev/null || true
install -D -o 0 -g 0 -m 0644 \
    "$REPO_ROOTFS/etc/tmpfiles.d/90-gs101-no-suspend.conf" \
    "$M2/etc/tmpfiles.d/90-gs101-no-suspend.conf"
install -D -o 0 -g 0 -m 0644 \
    "$REPO_ROOTFS/etc/systemd/system/gs101-power-state-ro.service" \
    "$M2/etc/systemd/system/gs101-power-state-ro.service"
ln -sfn /etc/systemd/system/gs101-power-state-ro.service \
    "$M2/etc/systemd/system/sysinit.target.wants/gs101-power-state-ro.service"
install -D -o 0 -g 0 -m 0644 \
    "$REPO_ROOTFS/usr/share/backgrounds/gs101-wallpaper.svg" \
    "$M2/usr/share/backgrounds/gs101-wallpaper.svg"
install -D -o 0 -g 0 -m 0644 \
    "$REPO_ROOTFS/etc/pulse/default.pa.d/90-gs101-audio.pa" \
    "$M2/etc/pulse/default.pa.d/90-gs101-audio.pa"
install -D -o 0 -g 0 -m 0644 \
    "$REPO_ROOTFS/etc/udev/rules.d/90-fb-blank-perm.rules" \
    "$M2/etc/udev/rules.d/90-fb-blank-perm.rules"
install -D -o 0 -g 0 -m 0755 \
    "$REPO_ROOTFS/usr/local/bin/gs101-display" \
    "$M2/usr/local/bin/gs101-display"
install -D -o 0 -g 0 -m 0755 \
    "$REPO_ROOTFS/usr/local/bin/gs101-phosh-launch" \
    "$M2/usr/local/bin/gs101-phosh-launch"
install -D -o 0 -g 0 -m 0755 \
    "$REPO_ROOTFS/usr/local/bin/gs101-bootctrl" \
    "$M2/usr/local/bin/gs101-bootctrl"
install -D -o 0 -g 0 -m 0755 \
    "$REPO_ROOTFS/usr/local/bin/gs101-thermal-log.sh" \
    "$M2/usr/local/bin/gs101-thermal-log.sh"
install -D -o 0 -g 0 -m 0644 \
    "$REPO_ROOTFS/etc/systemd/system/gs101-thermal-log.service" \
    "$M2/etc/systemd/system/gs101-thermal-log.service"
ln -sfn /etc/systemd/system/gs101-thermal-log.service \
    "$M2/etc/systemd/system/multi-user.target.wants/gs101-thermal-log.service"
install -D -o 0 -g 0 -m 0644 \
    "$REPO_ROOTFS/etc/systemd/system/gs101-mark-boot-successful.service" \
    "$M2/etc/systemd/system/gs101-mark-boot-successful.service"
ln -sfn /etc/systemd/system/gs101-mark-boot-successful.service \
    "$M2/etc/systemd/system/multi-user.target.wants/gs101-mark-boot-successful.service"
install -D -o 0 -g 0 -m 0644 \
    "$REPO_ROOTFS/etc/pam.d/phosh" \
    "$M2/etc/pam.d/phosh"
install -D -o 0 -g 0 -m 0644 \
    "$REPO_ROOTFS/etc/systemd/system/gs101-phosh.service" \
    "$M2/etc/systemd/system/gs101-phosh.service"
mkdir -p "$M2/etc/systemd/system/graphical.target.wants"
ln -sfn /etc/systemd/system/gs101-phosh.service \
    "$M2/etc/systemd/system/graphical.target.wants/gs101-phosh.service"
rm -f "$M2/etc/systemd/system/getty.target.wants/getty@tty1.service" \
      "$M2/etc/systemd/user/default.target.wants/phosh-session.service" \
      "$M2/home/user/.config/systemd/user/default.target.wants/phosh-session.service"
install -D -o 0 -g 0 -m 0644 \
    "$REPO_ROOTFS/etc/systemd/user/phosh-session.service" \
    "$M2/etc/systemd/user/phosh-session.service"
install -D -o 0 -g 0 -m 0644 \
    "$REPO_ROOTFS/etc/systemd/user/mobi.phosh.Shell.service.d/90-unlocked.conf" \
    "$M2/etc/systemd/user/mobi.phosh.Shell.service.d/90-unlocked.conf"
if [ -d "$M2/home/user/.config/systemd/user" ]; then
    install -D -o 10000 -g 10000 -m 0644 \
        "$REPO_ROOTFS/etc/systemd/user/phosh-session.service" \
        "$M2/home/user/.config/systemd/user/phosh-session.service"
fi

if command -v glib-compile-schemas >/dev/null 2>&1 && [ -d "$M2/usr/share/glib-2.0/schemas" ]; then
    glib-compile-schemas "$M2/usr/share/glib-2.0/schemas"
    chmod 0644 "$M2/usr/share/glib-2.0/schemas/gschemas.compiled" 2>/dev/null || true
fi

# Install daily-driver audio/regulatory/curl packages via x86_64 apk.static if missing
APK_STATIC="${APK_STATIC:-/home/gregor/phone-second-life-data/mb010/image-build/work-issue1-candidate/apk.static}"
if [ -x "$APK_STATIC" ] && { [ ! -x "$M2/usr/bin/pactl" ] || [ ! -x "$M2/usr/bin/aplay" ] || [ ! -f "$M2/lib/firmware/regulatory.db" ]; }; then
    if "$APK_STATIC" --root "$M2" --arch aarch64 add --no-cache --no-scripts wireless-regdb pulseaudio-utils alsa-utils alsa-ucm-conf curl; then
        mkdir -p "$M2/etc/systemd/system/sound.target.wants"
        chmod 0755 "$M2/etc/systemd/system/sound.target.wants"
        [ -f "$M2/usr/lib/systemd/system/alsa-restore.service" ] && \
            ln -sfn /usr/lib/systemd/system/alsa-restore.service "$M2/etc/systemd/system/sound.target.wants/alsa-restore.service"
        [ -f "$M2/usr/lib/systemd/system/alsa-state.service" ] && \
            ln -sfn /usr/lib/systemd/system/alsa-state.service "$M2/etc/systemd/system/sound.target.wants/alsa-state.service"
    fi
fi

# Preserve live PSK in MINDSTORMS.nmconnection while ensuring stable MAC, DHCP hostname, and mDNS
if [ -f "$M2/etc/NetworkManager/system-connections/MINDSTORMS.nmconnection" ]; then
    python3 - "$M2/etc/NetworkManager/system-connections/MINDSTORMS.nmconnection" <<'PYEOF'
import configparser, sys
p = sys.argv[1]
cp = configparser.ConfigParser(interpolation=None)
cp.optionxform = str
cp.read(p)
cp.setdefault('connection', {})
cp['connection']['autoconnect-retries'] = '0'
cp['connection']['mdns'] = '2'
cp['connection']['llmnr'] = '2'
cp.setdefault('wifi', {})
cp['wifi']['cloned-mac-address'] = '00:90:4C:8F:C6:85'
cp.setdefault('ipv4', {})
cp['ipv4']['dhcp-client-id'] = 'mac'
cp['ipv4']['dhcp-hostname'] = 'mb010'
cp['ipv4']['dhcp-send-hostname'] = '1'
cp['ipv4']['method'] = 'auto'
cp.setdefault('ipv6', {})
cp['ipv6']['dhcp-hostname'] = 'mb010'
with open(p, 'w') as f:
    cp.write(f, space_around_delimiters=False)
PYEOF
    chown 0:0 "$M2/etc/NetworkManager/system-connections/MINDSTORMS.nmconnection"
    chmod 0600 "$M2/etc/NetworkManager/system-connections/MINDSTORMS.nmconnection"
fi

sync
umount "$M1"
umount "$M2"
rmdir "$M1" "$M2"
M1=""
M2=""

# 5. Final read-only fsck verification before detaching
PATH="$PATH:/usr/sbin:/sbin" e2fsck -n "${L_DST}p1"
PATH="$PATH:/usr/sbin:/sbin" e2fsck -n "${L_DST}p2"

losetup -d "$L_DST"
trap - EXIT
chown 1000:1000 "$DST" 2>/dev/null || true
chmod 0600 "$DST"
ROOT_REPACK

mv -f "$TMP_DST" "$DST_REAL"
echo "Repack complete: $DST_REAL"

# Run full offline audit on the newly repacked 4K image
AUDIT_ARGS=(--img "$DST_REAL" --repo-rootfs "$REPO_ROOTFS")
if [ -n "$VENDOR_BOOT" ]; then
    AUDIT_ARGS+=(--vendor-boot "$VENDOR_BOOT")
fi
bash "${SCRIPT_DIR}/audit-endimage.sh" "${AUDIT_ARGS[@]}"
