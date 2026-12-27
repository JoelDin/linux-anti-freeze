#!/bin/bash
# Removes everything install.sh created and goes back to the distro defaults.
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
    echo "Run it with sudo: sudo bash $0" >&2
    exit 1
fi

rm -fv \
    /etc/sysctl.d/90-sysrq.conf \
    /etc/systemd/oomd.conf.d/50-anti-freeze.conf \
    /etc/systemd/system/-.slice.d/50-oomd-swap.conf \
    /etc/systemd/system/user@.service.d/50-oomd-pressure.conf \
    /etc/systemd/system/session-.scope.d/50-oomd-omit.conf \
    /etc/systemd/system/session-.scope.d/50-anti-freeze-reserve.conf \
    /etc/systemd/system/user-.slice.d/50-anti-freeze-reserve.conf \
    /etc/systemd/system/user.slice.d/50-anti-freeze-reserve.conf \
    /etc/systemd/zram-generator.conf.d/50-anti-freeze.conf \
    /etc/sysctl.d/90-anti-freeze-vm.conf \
    /etc/systemd/oomd.conf.d/50-anticongelamiento.conf \
    /etc/systemd/system/user@.service.d/50-oomd-presion.conf  # last two: early versions

# Remove the drop-in folders only if they are now empty.
for d in /etc/systemd/oomd.conf.d \
         /etc/systemd/system/-.slice.d \
         /etc/systemd/system/user@.service.d \
         /etc/systemd/system/session-.scope.d \
         /etc/systemd/system/user-.slice.d \
         /etc/systemd/system/user.slice.d \
         /etc/systemd/zram-generator.conf.d; do
    rmdir "$d" 2>/dev/null || true
done

sysctl -q --system
systemctl daemon-reload
systemctl try-restart systemd-oomd

echo "Removed. Distro defaults are back (reboot to finish: zram, vm.* and the session flag)."
