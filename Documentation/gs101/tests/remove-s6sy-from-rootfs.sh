#!/usr/bin/env bash
# Documentation/gs101/tests/remove-s6sy-from-rootfs.sh
# Idempotent tool to purge legacy Samsung S6SY761 and FTS touchscreen driver residues
# from a target postmarketOS rootfs (Issue #10).
#
# Usage: remove-s6sy-from-rootfs.sh <chroot-rootfs-dir>
# Exit codes:
#   0 - Success (all steps complete and verified)
#   1 - Usage error / plausibility failure / verification failure
#   2 - depmod command missing in PATH (refusal of partial unindexed state)

set -euo pipefail

if [ $# -lt 1 ] || [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
    echo "Usage: $0 <chroot-rootfs-dir>"
    echo "Purges legacy s6sy761 module binaries, writes modprobe blacklist, and rebuilds depmod tables."
    exit 1
fi

ROOTFS_DIR="$1"

if [ ! -d "$ROOTFS_DIR" ]; then
    echo "[ERROR] Target rootfs directory '$ROOTFS_DIR' does not exist." >&2
    exit 1
fi

echo "=== S6SY761 Rootfs Removal & Hardening Tool ==="
echo "Target rootfs: $ROOTFS_DIR"

# Step 1: Plausibility of rootfs
KERNEL_VER="7.3.0-rc6-gs101"
MOD_DIR=""

if [ -d "$ROOTFS_DIR/usr/lib/modules/$KERNEL_VER" ]; then
    MOD_DIR="$ROOTFS_DIR/usr/lib/modules/$KERNEL_VER"
elif [ -d "$ROOTFS_DIR/lib/modules/$KERNEL_VER" ]; then
    MOD_DIR="$ROOTFS_DIR/lib/modules/$KERNEL_VER"
else
    echo "[ERROR] Plausibility check failed: '$ROOTFS_DIR' does not contain kernel modules for '$KERNEL_VER'" >&2
    echo "[ERROR] Expected '$ROOTFS_DIR/usr/lib/modules/$KERNEL_VER' or '$ROOTFS_DIR/lib/modules/$KERNEL_VER'." >&2
    exit 1
fi

echo "[INFO] Step 1: Rootfs plausibility confirmed. Modules located at: $MOD_DIR"

# Step 2: Remove s6sy761_core/i2c/spi.ko(.zst) under kernel/drivers/input/touchscreen/
TOUCH_DIR="$MOD_DIR/kernel/drivers/input/touchscreen"
REMOVED_COUNT=0

echo "[INFO] Step 2: Checking for legacy s6sy761 module binaries under $TOUCH_DIR..."
if [ -d "$TOUCH_DIR" ]; then
    for mod_name in s6sy761_core s6sy761_i2c s6sy761_spi; do
        for f in "$TOUCH_DIR"/${mod_name}.ko*; do
            if [ -f "$f" ]; then
                rm -f "$f"
                echo "[INFO] Removed module binary: $f"
                REMOVED_COUNT=$((REMOVED_COUNT + 1))
            fi
        done
    done
fi

if [ "$REMOVED_COUNT" -eq 0 ]; then
    echo "[INFO] Zero s6sy761 module files found (already clean)."
else
    echo "[INFO] Successfully removed $REMOVED_COUNT module binary file(s)."
fi

# Step 3: Write /etc/modprobe.d/gs101-no-s6sy761.conf idempotently
CONF_DIR="$ROOTFS_DIR/etc/modprobe.d"
CONF_FILE="$CONF_DIR/gs101-no-s6sy761.conf"

echo "[INFO] Step 3: Configuring modprobe blacklist at $CONF_FILE..."
mkdir -p "$CONF_DIR"

CONF_CONTENT="# /etc/modprobe.d/gs101-no-s6sy761.conf
# Configured on 2026-11-29 - gs101 touch driver hardening (Issue #10)
# Prevent legacy/conflicting Samsung S6SY761 and FTS touchscreen drivers from
# claiming spi0.0 (sec,sec_ts) or I2C buses under udev/kmod.
blacklist s6sy761_core
blacklist s6sy761_i2c
blacklist s6sy761_spi
blacklist fts_touch_spi"

if [ -f "$CONF_FILE" ] && [ "$(cat "$CONF_FILE")" = "$CONF_CONTENT" ]; then
    echo "[INFO] Modprobe blacklist '$CONF_FILE' is already up to date."
else
    printf '%s\n' "$CONF_CONTENT" > "$CONF_FILE"
    echo "[INFO] Wrote modprobe blacklist: $CONF_FILE"
fi

if [ "$(id -u)" -eq 0 ]; then
    chown 0:0 "$CONF_FILE"
fi

# Step 4: depmod requirement check and execution
echo "[INFO] Step 4: Evaluating module dependency table status..."

NEED_DEPMOD=0
if [ "$REMOVED_COUNT" -gt 0 ]; then
    NEED_DEPMOD=1
elif grep -q "s6sy761" "$MOD_DIR/modules.alias" 2>/dev/null || grep -q "s6sy761" "$MOD_DIR/modules.dep" 2>/dev/null; then
    NEED_DEPMOD=1
fi

if [ "$NEED_DEPMOD" -eq 1 ]; then
    echo "[INFO] Module tables require regeneration (depmod needed)."
    if ! command -v depmod >/dev/null 2>&1; then
        echo "[ERROR] 'depmod' command not found in PATH! Module dependency update cannot proceed." >&2
        echo "[ERROR] Refusing partial unindexed state. Exit code 2." >&2
        exit 2
    fi

    echo "[INFO] Rebuilding module dependencies via depmod for $KERNEL_VER..."
    if [ "$(id -u)" -ne 0 ] && command -v sudo >/dev/null 2>&1; then
        sudo depmod -b "$ROOTFS_DIR" "$KERNEL_VER"
    else
        depmod -b "$ROOTFS_DIR" "$KERNEL_VER"
    fi
    echo "[INFO] depmod execution completed successfully."
else
    echo "[INFO] Module dependency tables are already clean; depmod execution not required."
fi

# Step 5: Verification (files gone, blacklist present, alias/dep free of s6sy761)
echo "[INFO] Step 5: Verifying rootfs hardening state..."

# 5.1: Verify module files are absent
REMAINING_MODS=0
if [ -d "$TOUCH_DIR" ]; then
    for mod_name in s6sy761_core s6sy761_i2c s6sy761_spi; do
        for f in "$TOUCH_DIR"/${mod_name}.ko*; do
            if [ -f "$f" ]; then
                echo "[ERROR] Verification failed: Module file still present: $f" >&2
                REMAINING_MODS=$((REMAINING_MODS + 1))
            fi
        done
    done
fi

if [ "$REMAINING_MODS" -gt 0 ]; then
    echo "[FAIL] Verification failed: $REMAINING_MODS s6sy761 module files remain on target." >&2
    exit 1
fi

# 5.2: Verify blacklist file and contents
if [ ! -f "$CONF_FILE" ]; then
    echo "[FAIL] Verification failed: Blacklist file '$CONF_FILE' does not exist." >&2
    exit 1
fi

for rule in "blacklist s6sy761_core" "blacklist s6sy761_i2c" "blacklist s6sy761_spi" "blacklist fts_touch_spi"; do
    if ! grep -q "^$rule" "$CONF_FILE"; then
        echo "[FAIL] Verification failed: Missing blacklist entry '$rule' in '$CONF_FILE'." >&2
        exit 1
    fi
done

# 5.3: Verify modules.alias and modules.dep are clean
if grep -q "s6sy761" "$MOD_DIR/modules.alias" 2>/dev/null; then
    echo "[FAIL] Verification failed: 's6sy761' references still present in $MOD_DIR/modules.alias" >&2
    exit 1
fi

if grep -q "s6sy761" "$MOD_DIR/modules.dep" 2>/dev/null; then
    echo "[FAIL] Verification failed: 's6sy761' references still present in $MOD_DIR/modules.dep" >&2
    exit 1
fi

echo "[PASS] Rootfs successfully hardened: s6sy761 module binaries removed, modprobe blacklist active, module dependencies clean."
exit 0
