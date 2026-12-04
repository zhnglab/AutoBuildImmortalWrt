#!/bin/sh

# ImmortalWrt restores kept configuration before uci-defaults and removes
# the restore archive later in boot. Retire these factory defaults on upgrade.
if [ -f /sysupgrade.tgz ] || [ -f /tmp/sysupgrade.tar ]; then
    exit 0
fi

LOGFILE="/etc/config/uci-defaults-log.txt"
echo "Starting MzWrt defaults at $(date)" >> "$LOGFILE"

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

# Leave WAN/LAN devices to ImmortalWrt board defaults and Plan B.
# Apply a management address only when the existing LAN is static.
if [ "$(uci -q get network.lan.proto)" = static ]; then
    CUSTOM_IP=$(cat /etc/config/custom_router_ip.txt 2>/dev/null)
    uci set "network.lan.ipaddr=${CUSTOM_IP:-192.168.88.1}" &&
        uci set network.lan.netmask=255.255.255.0 || exit 1
fi
if [ "$enable_pppoe" = "yes" ] && [ "$(uci -q get network.wan)" = interface ]; then
    uci set network.wan.proto=pppoe &&
        uci set "network.wan.username=$pppoe_account" &&
        uci set "network.wan.password=$pppoe_password" &&
        uci set network.wan.peerdns=1 &&
        uci set network.wan.auto=1 &&
        uci set network.wan6.proto=none || exit 1
fi


uci -q delete ttyd.@ttyd[0].interface
uci set dropbear.@dropbear[0].Interface=''
uci commit



exit 0
