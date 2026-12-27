#!/bin/bash
# linux-anti-freeze installer
#
#   sudo bash install.sh safe          kill early, touch nothing else (default)
#   sudo bash install.sh performance   use as much memory as possible, kill late
#
# Run it again with the other name to switch profile. See README.md for details.
#
# Tunable through environment variables (defaults: safe / performance):
#   PRESSURE_LIMIT     memory pressure that triggers a kill    (50% / 60%)
#   PRESSURE_DURATION  how long it must last                   (10s / 20s)
#   SWAP_LIMIT         RAM and swap usage that trigger a kill  (80% / 90%)
#   ZRAM_SIZE          performance only: zram size             (ram)
#   DESKTOP_RESERVE    performance only: RAM kept for desktop  (8%)
set -euo pipefail

PROFILE="${1:-safe}"
case "$PROFILE" in
    safe)        limit=50% duration=10s swap=80% ;;
    performance) limit=60% duration=20s swap=90% ;;
    *) echo "Usage: sudo bash $0 [safe|performance]" >&2; exit 2 ;;
esac
PRESSURE_LIMIT="${PRESSURE_LIMIT:-$limit}"
PRESSURE_DURATION="${PRESSURE_DURATION:-$duration}"
SWAP_LIMIT="${SWAP_LIMIT:-$swap}"
ZRAM_SIZE="${ZRAM_SIZE:-ram}"
DESKTOP_RESERVE="${DESKTOP_RESERVE:-8%}"

ZRAM_CONF=/etc/systemd/zram-generator.conf.d/50-anti-freeze.conf
VM_CONF=/etc/sysctl.d/90-anti-freeze-vm.conf
RESERVE_DIRS=(/etc/systemd/system/user.slice.d
              /etc/systemd/system/user-.slice.d
              /etc/systemd/system/session-.scope.d)

if [ "$(id -u)" -ne 0 ]; then
    echo "Run it with sudo: sudo bash $0 $PROFILE" >&2
    exit 1
fi

if ! command -v oomctl >/dev/null 2>&1; then
    echo "systemd-oomd is not installed (Debian/Ubuntu: apt install systemd-oomd)." >&2
    exit 1
fi

# Recreate zram0 with the new settings now, if its contents safely fit in RAM.
reload_zram() {
    local avail used
    avail=$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo)
    used=$(awk '/^SwapTotal:/ {t=$2} /^SwapFree:/ {f=$2} END {print t-f}' /proc/meminfo)
    if [ "$avail" -lt $((used * 3 / 2 + 1048576)) ]; then
        echo "      Not enough free RAM to rebuild zram now: reboot to apply its new size."
        return
    fi
    echo "      Rebuilding zram (can take a few seconds)..."
    if systemctl stop dev-zram0.swap &&
       systemctl restart systemd-zram-setup@zram0.service; then
        :
    else
        echo "      Could not rebuild zram now: reboot to apply its new size." >&2
    fi
    systemctl start dev-zram0.swap || echo "      Swap is off until you reboot." >&2
}

echo "Profile: $PROFILE"
echo "[1/7] Magic SysRq keys (Alt+SysRq+F, REISUB)"
cat > /etc/sysctl.d/90-sysrq.conf <<'EOF'
# 244 = keyboard (R) + sync (S) + remount ro (U) + signals/OOM kill (E, I, F) + reboot (B)
kernel.sysrq = 244
EOF
sysctl -q -p /etc/sysctl.d/90-sysrq.conf

echo "[2/7] Kill at ${PRESSURE_LIMIT} memory pressure for ${PRESSURE_DURATION}, or RAM and swap both over ${SWAP_LIMIT}"
# File names used by early versions. The first one would override ours.
rm -f /etc/systemd/oomd.conf.d/50-anticongelamiento.conf \
      /etc/systemd/system/user@.service.d/50-oomd-presion.conf
mkdir -p /etc/systemd/oomd.conf.d
cat > /etc/systemd/oomd.conf.d/50-anti-freeze.conf <<EOF
[OOM]
SwapUsedLimit=${SWAP_LIMIT}
DefaultMemoryPressureLimit=${PRESSURE_LIMIT}
DefaultMemoryPressureDurationSec=${PRESSURE_DURATION}
EOF

echo "[3/7] Watch swap usage system-wide"
mkdir -p /etc/systemd/system/-.slice.d
cat > /etc/systemd/system/-.slice.d/50-oomd-swap.conf <<'EOF'
[Slice]
ManagedOOMSwap=kill
EOF

echo "[4/7] Watch memory pressure of everything in user sessions"
mkdir -p /etc/systemd/system/user@.service.d
cat > /etc/systemd/system/user@.service.d/50-oomd-pressure.conf <<EOF
[Service]
ManagedOOMMemoryPressure=kill
ManagedOOMMemoryPressureLimit=${PRESSURE_LIMIT}
EOF

echo "[5/7] Never kill the login session (compositor, bar, ...)"
mkdir -p /etc/systemd/system/session-.scope.d
cat > /etc/systemd/system/session-.scope.d/50-oomd-omit.conf <<'EOF'
[Scope]
ManagedOOMPreference=omit
EOF

zram_changed=no
if [ "$PROFILE" = performance ]; then
    echo "[6/7] More usable memory: bigger zram, and RAM reserved for the desktop"
    # The reservation only works if every parent cgroup has it too.
    for d in "${RESERVE_DIRS[@]}"; do
        mkdir -p "$d"
        case "$d" in *.scope.d) section=Scope ;; *) section=Slice ;; esac
        printf '[%s]\nMemoryLow=%s\n' "$section" "$DESKTOP_RESERVE" > "$d/50-anti-freeze-reserve.conf"
    done

    # These values are only good for swap in RAM, so skip them without zram.
    if [ -e /usr/lib/systemd/system-generators/zram-generator ]; then
        mkdir -p "$(dirname "$ZRAM_CONF")"
        new_conf="[zram0]
zram-size = ${ZRAM_SIZE}
compression-algorithm = zstd"
        if [ "$(cat "$ZRAM_CONF" 2>/dev/null)" != "$new_conf" ] ||
           ! grep -qF '[zstd]' /sys/block/zram0/comp_algorithm 2>/dev/null; then
            echo "$new_conf" > "$ZRAM_CONF"
            zram_changed=yes
        fi
        cat > "$VM_CONF" <<'EOF'
# Tuned for zram (swap in compressed RAM). Do not use with swap on disk.
vm.swappiness = 100
vm.page-cluster = 0
vm.watermark_scale_factor = 125
vm.watermark_boost_factor = 0
EOF
        sysctl -q -p "$VM_CONF"
    else
        echo "      zram-generator not found: leaving swap and vm.* settings alone."
    fi
else
    echo "[6/7] Default swap settings, no RAM reservation"
    for d in "${RESERVE_DIRS[@]}"; do rm -f "$d/50-anti-freeze-reserve.conf"; done
    if [ -e "$ZRAM_CONF" ]; then
        rm -f "$ZRAM_CONF"
        zram_changed=yes
    fi
    if [ -e "$VM_CONF" ]; then
        rm -f "$VM_CONF"
        echo "      Reboot to go back to the default vm.* values."
    fi
fi

echo "[7/7] Reloading systemd and restarting systemd-oomd"
systemctl daemon-reload
if [ "$zram_changed" = yes ]; then reload_zram; fi
systemctl enable --quiet systemd-oomd
systemctl restart systemd-oomd
sleep 1

echo
echo "Done. Log out and back in (or reboot) so the running session gets the"
echo "'never kill' flag and the RAM reservation. Current state:"
echo
swapon --show
echo
oomctl | sed -n '1,/^Swap Monitored/p' | head -n -1
