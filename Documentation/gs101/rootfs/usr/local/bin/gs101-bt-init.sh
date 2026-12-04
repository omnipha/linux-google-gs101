#!/bin/sh
# Reload GS101-patched Bluetooth UART modules (btbcm, hci_uart) after
# switch_root whenever the vendor_boot initramfs pre-loaded older unpatched
# copies via mdev before rootfs /lib/modules/.../extra/ was mounted.
set -eu

PATH=/usr/sbin:/usr/bin:/sbin:/bin
export PATH

want_uart=$(modinfo -F srcversion hci_uart 2>/dev/null || true)
want_bcm=$(modinfo -F srcversion btbcm 2>/dev/null || true)
cur_uart=$(cat /sys/module/hci_uart/srcversion 2>/dev/null || true)
cur_bcm=$(cat /sys/module/btbcm/srcversion 2>/dev/null || true)

bd_addr=$(hciconfig hci0 2>/dev/null | awk '/BD Address:/ {print $3; exit}' || true)
if [ -n "$want_uart" ] && [ -n "$want_bcm" ] && \
   [ "$cur_uart" = "$want_uart" ] && [ "$cur_bcm" = "$want_bcm" ] && \
   [ -n "$bd_addr" ] && [ "$bd_addr" != "00:00:00:00:00:00" ] && \
   [ "$bd_addr" != "AA:AA:AA:AA:AA:AA" ]; then
    echo "gs101-bt-init: patched hci_uart ($cur_uart) and btbcm ($cur_bcm) active ($bd_addr)"
    exit 0
fi

echo "gs101-bt-init: reloading BT modules (loaded hci_uart=${cur_uart:-none} btbcm=${cur_bcm:-none} bd_addr=${bd_addr:-none}; disk hci_uart=${want_uart:-none} btbcm=${want_bcm:-none})"

for mod in hci_uart btbcm; do
    if [ -d "/sys/module/$mod" ]; then
        i=0
        while [ -d "/sys/module/$mod" ] && [ "$i" -lt 20 ]; do
            rmmod "$mod" 2>/dev/null && break
            i=$((i + 1))
            sleep 0.5
        done
    fi
done

modprobe btbcm
modprobe hci_uart

new_uart=$(cat /sys/module/hci_uart/srcversion 2>/dev/null || true)
new_bcm=$(cat /sys/module/btbcm/srcversion 2>/dev/null || true)
echo "gs101-bt-init: loaded hci_uart=${new_uart:-none} btbcm=${new_bcm:-none}"
