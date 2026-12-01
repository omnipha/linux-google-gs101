#!/bin/sh
# Bind mainline s6sy761 to the Raven panel and ensure continuous sensing
modprobe s6sy761_core
modprobe s6sy761_spi
i=0
while [ ! -e /sys/bus/spi/devices/spi0.0 ] && [ "$i" -lt 20 ]; do i=$((i+1)); sleep 0.5; done
cur=$(readlink /sys/bus/spi/devices/spi0.0/driver 2>/dev/null)
cur=${cur##*/}
if [ "$cur" != "s6sy761" ]; then
    [ -n "$cur" ] && echo spi0.0 > /sys/bus/spi/drivers/$cur/unbind
    echo s6sy761 > /sys/bus/spi/devices/spi0.0/driver_override
    echo spi0.0 > /sys/bus/spi/drivers/s6sy761/bind
fi
echo on > /sys/bus/spi/devices/spi0.0/power/control
