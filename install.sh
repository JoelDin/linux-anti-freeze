#!/bin/bash
# linux-anti-freeze installer
# Makes systemd-oomd kill the app (or terminal window) that is eating memory
# BEFORE the desktop freezes, never kills the login session, and enables
# the Magic SysRq emergency keys.
#
# Tunable through environment variables:
#   PRESSURE_LIMIT     memory pressure that triggers a kill   (default 50%)
#   PRESSURE_DURATION  how long it must last                   (default 10s)
#   SWAP_LIMIT         swap usage that triggers a kill         (default 80%)
set -euo pipefail

PRESSURE_LIMIT="${PRESSURE_LIMIT:-50%}"
PRESSURE_DURATION="${PRESSURE_DURATION:-10s}"
SWAP_LIMIT="${SWAP_LIMIT:-80%}"

if [ "$(id -u)" -ne 0 ]; then
    echo "Run it with sudo: sudo bash $0" >&2
    exit 1
fi

if ! command -v oomctl >/dev/null 2>&1; then
    echo "systemd-oomd is not installed (Debian/Ubuntu: apt install systemd-oomd)." >&2
    exit 1
fi

echo "[1/6] Magic SysRq keys (Alt+SysRq+F, REISUB)"
cat > /etc/sysctl.d/90-sysrq.conf <<'EOF'
# 244 = keyboard (R) + sync (S) + remount ro (U) + signals/OOM kill (E, I, F) + reboot (B)
kernel.sysrq = 244
EOF
sysctl -q -p /etc/sysctl.d/90-sysrq.conf

echo "[2/6] React sooner: ${PRESSURE_LIMIT} memory pressure for ${PRESSURE_DURATION}, or swap ${SWAP_LIMIT} full"
mkdir -p /etc/systemd/oomd.conf.d
cat > /etc/systemd/oomd.conf.d/50-anti-freeze.conf <<EOF
[OOM]
SwapUsedLimit=${SWAP_LIMIT}
DefaultMemoryPressureLimit=${PRESSURE_LIMIT}
DefaultMemoryPressureDurationSec=${PRESSURE_DURATION}
EOF

echo "[3/6] Watch swap usage system-wide"
mkdir -p /etc/systemd/system/-.slice.d
cat > /etc/systemd/system/-.slice.d/50-oomd-swap.conf <<'EOF'
[Slice]
ManagedOOMSwap=kill
EOF

echo "[4/6] Watch memory pressure of everything in user sessions"
mkdir -p /etc/systemd/system/user@.service.d
cat > /etc/systemd/system/user@.service.d/50-oomd-pressure.conf <<EOF
[Service]
ManagedOOMMemoryPressure=kill
ManagedOOMMemoryPressureLimit=${PRESSURE_LIMIT}
EOF

echo "[5/6] Never kill the login session (compositor, bar, ...)"
mkdir -p /etc/systemd/system/session-.scope.d
cat > /etc/systemd/system/session-.scope.d/50-oomd-omit.conf <<'EOF'
[Scope]
ManagedOOMPreference=omit
EOF

echo "[6/6] Reloading systemd and restarting systemd-oomd"
systemctl daemon-reload
systemctl enable --quiet systemd-oomd
systemctl restart systemd-oomd
sleep 1

echo
echo "Done. Log out and back in (or reboot) so the running session gets the"
echo "'never kill' flag. Current oomd state:"
echo
oomctl | grep -vE 'Pgscan|Memory (Min|Low)|Pressure: Avg' | head -40
