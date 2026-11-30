#!/usr/bin/env bash
# gs101-nat-setup.sh - Idempotent Host-NAT and IP Forwarding Setup for Google Tensor GS101 (raven)
# Configures host masquerading and IP forwarding for the USB CDC-NCM device network (172.16.42.0/24).
# Supports host reboot persistence via systemd service or iptables-persistent.
set -euo pipefail

SCRIPT_PATH="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/$(basename "${BASH_SOURCE[0]}")"
DEV_SUBNET="${DEV_SUBNET:-172.16.42.0/24}"
DEV_HOST_IP="${DEV_HOST_IP:-172.16.42.2}"
SYSCTL_FILE="/etc/sysctl.d/99-gs101-nat.conf"
SYSTEMD_SERVICE_FILE="/etc/systemd/system/gs101-nat.service"

IPTABLES=$(command -v iptables || echo "/usr/sbin/iptables")
SYSCTL=$(command -v sysctl || echo "/sbin/sysctl")
IP_CMD=$(command -v ip || echo "/sbin/ip")

# Help display
if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
    echo "Usage: $0 [--install-service | --status | -h | --help]"
    echo ""
    echo "Options:"
    echo "  --install-service  Install and enable ${SYSTEMD_SERVICE_FILE} for host reboot persistence"
    echo "  --status           Check current IP forwarding, iptables NAT/FORWARD rules, and service status"
    echo "  (none)             Idempotently apply sysctl forwarding and iptables rules"
    exit 0
fi

# Status check
if [ "${1:-}" = "--status" ]; then
    echo "=== Google Tensor GS101 Host NAT Status ==="
    echo -n "IPv4 forwarding (net.ipv4.ip_forward): "
    $SYSCTL -n net.ipv4.ip_forward 2>/dev/null || cat /proc/sys/net/ipv4/ip_forward 2>/dev/null || echo "0"
    echo -n "Sysctl config (${SYSCTL_FILE}): "
    if [ -f "${SYSCTL_FILE}" ]; then
        echo "Present ($(cat "${SYSCTL_FILE}"))"
    else
        echo "Missing"
    fi
    echo -n "Systemd unit (${SYSTEMD_SERVICE_FILE}): "
    if [ -f "${SYSTEMD_SERVICE_FILE}" ]; then
        if systemctl is-enabled gs101-nat.service >/dev/null 2>&1; then
            echo "Installed and Enabled"
        else
            echo "Installed, but Disabled"
        fi
    else
        echo "Not installed (use --install-service)"
    fi
    echo ""
    echo "Active NAT PREROUTING rules for ${DEV_SUBNET}:"
    sudo "${IPTABLES}" -t nat -L PREROUTING -v -n --line-numbers 2>/dev/null | grep -E "172\.16\.42\.0" || echo "  (none found)"
    echo "Active NAT POSTROUTING rules for ${DEV_SUBNET}:"
    sudo "${IPTABLES}" -t nat -L POSTROUTING -v -n --line-numbers 2>/dev/null | grep -E "MASQUERADE.*172\.16\.42\.0" || echo "  (none found)"
    echo "Active FORWARD rules for ${DEV_SUBNET}:"
    sudo "${IPTABLES}" -L FORWARD -v -n --line-numbers 2>/dev/null | grep -E "172\.16\.42\.0" || echo "  (none found)"
    exit 0
fi

# Service install
if [ "${1:-}" = "--install-service" ]; then
    echo "--> Installing persistent systemd service at ${SYSTEMD_SERVICE_FILE} ..."
    cat << EOF | sudo tee "${SYSTEMD_SERVICE_FILE}" >/dev/null
[Unit]
Description=Google Tensor GS101 Host NAT and IP Forwarding
After=network.target network-online.target
Wants=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=${SCRIPT_PATH}

[Install]
WantedBy=multi-user.target
EOF
    sudo chmod 0644 "${SYSTEMD_SERVICE_FILE}"
    sudo systemctl daemon-reload
    sudo systemctl enable gs101-nat.service
    echo "--> Successfully installed and enabled gs101-nat.service."
fi

# Auto-detect default outbound WAN interface if not specified
if [ -z "${WAN_IFACE:-}" ]; then
    WAN_IFACE=$($IP_CMD route show default 2>/dev/null | awk '/default/ {print $5}' | head -n 1 || echo "wlo1")
fi

echo "=== Google Tensor GS101 Host-NAT Configuration ==="
echo "Target Subnet:   ${DEV_SUBNET}"
echo "Host Gateway IP: ${DEV_HOST_IP}"
echo "Outbound WAN:    ${WAN_IFACE}"

# 1. IP Forwarding Check & Configuration
echo "[1/4] Checking IPv4 forwarding (net.ipv4.ip_forward) ..."
CURRENT_FWD=$($SYSCTL -n net.ipv4.ip_forward 2>/dev/null || cat /proc/sys/net/ipv4/ip_forward 2>/dev/null || echo 0)

if [ "${CURRENT_FWD}" != "1" ]; then
    echo "--> Enabling net.ipv4.ip_forward runtime ..."
    sudo "$SYSCTL" -w net.ipv4.ip_forward=1
else
    echo "--> net.ipv4.ip_forward is already active (=1)."
fi

# Make IP forwarding persistent via /etc/sysctl.d/
if [ ! -f "${SYSCTL_FILE}" ] || ! grep -q "net.ipv4.ip_forward=1" "${SYSCTL_FILE}" 2>/dev/null; then
    echo "--> Persisting net.ipv4.ip_forward=1 in ${SYSCTL_FILE} ..."
    printf "# GS101 CDC-NCM host router forwarding\nnet.ipv4.ip_forward=1\n" | sudo tee "${SYSCTL_FILE}" >/dev/null
    sudo chmod 0644 "${SYSCTL_FILE}"
else
    echo "--> ${SYSCTL_FILE} already configured."
fi

# 2. Iptables NAT Masquerade Check & Configuration
echo "[2/4] Checking iptables NAT POSTROUTING rules ..."
if ! sudo "${IPTABLES}" -t nat -C POSTROUTING -s "${DEV_SUBNET}" -o "${WAN_IFACE}" -j MASQUERADE 2>/dev/null; then
    echo "--> Adding iptables MASQUERADE rule for ${DEV_SUBNET} out ${WAN_IFACE} ..."
    sudo "${IPTABLES}" -t nat -A POSTROUTING -s "${DEV_SUBNET}" -o "${WAN_IFACE}" -j MASQUERADE
else
    echo "--> iptables MASQUERADE rule already present."
fi

# 3. Iptables FORWARD Rules Check & Configuration
echo "[3/4] Checking iptables FORWARD rules ..."
if ! sudo "${IPTABLES}" -C FORWARD -s "${DEV_SUBNET}" -o "${WAN_IFACE}" -j ACCEPT 2>/dev/null; then
    echo "--> Adding FORWARD rule (outbound traffic from ${DEV_SUBNET}) ..."
    sudo "${IPTABLES}" -A FORWARD -s "${DEV_SUBNET}" -o "${WAN_IFACE}" -j ACCEPT
fi

if ! sudo "${IPTABLES}" -C FORWARD -i "${WAN_IFACE}" -d "${DEV_SUBNET}" -m state --state RELATED,ESTABLISHED 2>/dev/null; then
    echo "--> Adding FORWARD rule (inbound established traffic to ${DEV_SUBNET}) ..."
    sudo "${IPTABLES}" -A FORWARD -i "${WAN_IFACE}" -d "${DEV_SUBNET}" -m state --state RELATED,ESTABLISHED 2>/dev/null || \
    sudo "${IPTABLES}" -A FORWARD -i "${WAN_IFACE}" -d "${DEV_SUBNET}" -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT
fi

# 4. Iptables DNS 53/udp Redirection to 1.1.1.1
echo "[4/4] Checking iptables DNS 53/udp PREROUTING redirection to 1.1.1.1 ..."
if ! sudo "${IPTABLES}" -t nat -C PREROUTING -s "${DEV_SUBNET}" -p udp --dport 53 -j DNAT --to-destination 1.1.1.1:53 2>/dev/null; then
    echo "--> Adding iptables PREROUTING DNAT rule for ${DEV_SUBNET} DNS (53/udp -> 1.1.1.1:53) ..."
    sudo "${IPTABLES}" -t nat -A PREROUTING -s "${DEV_SUBNET}" -p udp --dport 53 -j DNAT --to-destination 1.1.1.1:53
else
    echo "--> iptables PREROUTING DNS rule already present."
fi

# 4. Optional iptables-persistent saving if available
if command -v netfilter-persistent >/dev/null 2>&1; then
    echo "--> Saving rules to netfilter-persistent ..."
    sudo netfilter-persistent save 2>/dev/null || true
elif [ -d "/etc/iptables" ] && command -v iptables-save >/dev/null 2>&1; then
    sudo iptables-save | sudo tee /etc/iptables/rules.v4 >/dev/null 2>&1 || true
fi

echo "=== Host NAT Setup Complete ==="
echo "Active NAT rule:"
sudo "${IPTABLES}" -t nat -L POSTROUTING -v -n --line-numbers 2>/dev/null | grep -E "MASQUERADE.*172\.16\.42\.0" || true

if [ ! -f "${SYSTEMD_SERVICE_FILE}" ]; then
    echo ""
    echo "Note: To make NAT setup survive host reboots automatically via systemd:"
    echo "  ${SCRIPT_PATH} --install-service"
fi
