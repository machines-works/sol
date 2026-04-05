#!/usr/bin/env bash
# init-host.sh — one-time host networking setup for sol.
# Enables IP forwarding and sets up NAT MASQUERADE so guest VMs
# can reach the internet via the host's primary interface.
#
# Usage: sudo ./init-host.sh [WAN_INTERFACE]
# If WAN_INTERFACE is not provided, uses the default route interface.

set -euo pipefail

WAN_IFACE="${1:-$(ip route show default | awk '/default/ {print $5; exit}')}"

if [[ -z "${WAN_IFACE}" ]]; then
  echo "ERROR: could not determine WAN interface. Pass it as argument."
  exit 1
fi

echo "==> Using WAN interface: ${WAN_IFACE}"

# Enable IP forwarding (persistent)
echo "==> Enabling IP forwarding..."
echo 'net.ipv4.ip_forward=1' > /etc/sysctl.d/99-sol.conf
sysctl -p /etc/sysctl.d/99-sol.conf

# Install NAT rule (idempotent)
echo "==> Setting up NAT MASQUERADE..."
if ! iptables -t nat -C POSTROUTING -o "${WAN_IFACE}" -j MASQUERADE 2>/dev/null; then
  iptables -t nat -A POSTROUTING -o "${WAN_IFACE}" -j MASQUERADE
  echo "   Added MASQUERADE rule for ${WAN_IFACE}"
else
  echo "   MASQUERADE rule already present"
fi

# Allow forwarding for tap-* devices
if ! iptables -C FORWARD -i 'tap+' -j ACCEPT 2>/dev/null; then
  iptables -A FORWARD -i 'tap+' -j ACCEPT
fi
if ! iptables -C FORWARD -o 'tap+' -j ACCEPT 2>/dev/null; then
  iptables -A FORWARD -o 'tap+' -j ACCEPT
fi

# Persist iptables rules across reboots
if command -v iptables-save >/dev/null; then
  mkdir -p /etc/iptables
  iptables-save > /etc/iptables/rules.v4
  echo "==> Saved iptables rules to /etc/iptables/rules.v4"
fi

echo "==> Host networking ready for sol."
echo "    WAN interface: ${WAN_IFACE}"
echo "    IP forwarding: enabled"
echo "    NAT: MASQUERADE on ${WAN_IFACE}"
