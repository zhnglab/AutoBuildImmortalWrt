#!/bin/sh

# ImmortalWrt restores kept configuration before uci-defaults and removes
# the restore archive later in boot. Retire these factory defaults on upgrade.
if [ -f /sysupgrade.tgz ] || [ -f /tmp/sysupgrade.tar ]; then
    exit 0
fi

# Some non-x86 workflows only include the uci-defaults directory.
if [ -r /lib/mzwrt/x86-network-defaults.sh ]; then
    . /lib/mzwrt/x86-network-defaults.sh || exit 1
    mzwrt_x86_network_defaults || exit 1
fi

LOGFILE="/etc/config/uci-defaults-log.txt"
echo "Starting MzWrt defaults at $(date)" >> "$LOGFILE"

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


if [ -f /usr/lib/lua/luci/controller/advancedplus.lua ]; then
    sed -i '/\/usr\/bin\/zsh/d' /etc/profile
    sed -i '/\/bin\/zsh/d' /etc/init.d/advancedplus
    sed -i '/\/usr\/bin\/zsh/d' /etc/init.d/advancedplus
fi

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
