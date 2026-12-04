#!/bin/sh

LOGFILE="/etc/config/uci-defaults-log.txt"
echo "Starting MzWrt ARM wireless defaults at $(date)" >> "$LOGFILE"

# Set the requested default root password on first boot.
if printf '%s\n' 'root:888888' | chpasswd; then
    echo "Default root password configured." >> "$LOGFILE"
else
    echo "Failed to configure default root password." >> "$LOGFILE"
    exit 1
fi

uci set firewall.@zone[1].input='ACCEPT'


uci add dhcp domain
uci set "dhcp.@domain[-1].name=time.android.com"
uci set "dhcp.@domain[-1].ip=203.107.6.88"

SETTINGS_FILE="/etc/config/pppoe-settings"
if [ -f "$SETTINGS_FILE" ]; then
    . "$SETTINGS_FILE"
else
    echo "PPPoE settings file not found. Skipping." >> "$LOGFILE"
fi

IP_VALUE_FILE="/etc/config/custom_router_ip.txt"
if [ -s "$IP_VALUE_FILE" ]; then
    CUSTOM_IP=$(cat "$IP_VALUE_FILE")
else
    CUSTOM_IP="192.168.88.1"
fi
uci set network.lan.proto='static'
uci set network.lan.ipaddr="$CUSTOM_IP"
uci set network.lan.netmask='255.255.255.0'

if [ "$enable_pppoe" = "yes" ]; then
    uci set network.wan.proto='pppoe'
    uci set network.wan.username="$pppoe_account"
    uci set network.wan.password="$pppoe_password"
    uci set network.wan.peerdns='1'
    uci set network.wan.auto='1'
fi

uci -q delete ttyd.@ttyd[0].interface
uci set dropbear.@dropbear[0].Interface=''
uci commit



if command -v dockerd >/dev/null 2>&1; then
    FW_FILE="/etc/config/firewall"
    uci -q delete firewall.docker
    for idx in $(uci show firewall | grep "=forwarding" | cut -d[ -f2 | cut -d] -f1 | sort -rn); do
        src=$(uci get firewall.@forwarding[$idx].src 2>/dev/null)
        dest=$(uci get firewall.@forwarding[$idx].dest 2>/dev/null)
        if [ "$src" = "docker" ] || [ "$dest" = "docker" ]; then
            uci delete firewall.@forwarding[$idx]
        fi
    done
    uci commit firewall
    cat <<'EOF' >> "$FW_FILE"

config zone 'docker'
  option input 'ACCEPT'
  option output 'ACCEPT'
  option forward 'ACCEPT'
  option name 'docker'
  list subnet '172.16.0.0/12'

config forwarding
  option src 'docker'
  option dest 'lan'

config forwarding
  option src 'docker'
  option dest 'wan'

config forwarding
  option src 'lan'
  option dest 'docker'
EOF
fi

exit 0
