#!/bin/sh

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

# Apply roles only to ordinary Ethernet ports. Preserve switch/VLAN topologies.
configure_ports() {
    local path port ports count wan bridge section member pool key
    # Only x86 uses automatic physical port counting. Other boards retain
    # their ImmortalWrt board-defined WAN/LAN assignment.
    local target
    target=$( . /etc/openwrt_release 2>/dev/null; printf '%s' "$DISTRIB_TARGET" )
    case "$target" in
        x86/*) ;;
        *)
            [ "$(uci -q get network.lan)" = interface ] || return 1
            CUSTOM_IP=$(cat /etc/config/custom_router_ip.txt 2>/dev/null)
            uci set network.lan.proto=static &&
                uci set "network.lan.ipaddr=${CUSTOM_IP:-192.168.88.1}" &&
                uci set network.lan.netmask=255.255.255.0 || return 1
            if [ "$enable_pppoe" = "yes" ]; then
                uci set network.wan.proto=pppoe &&
                uci set "network.wan.username=$pppoe_account" &&
                uci set "network.wan.password=$pppoe_password" &&
                uci set network.wan.peerdns=1 &&
                uci set network.wan.auto=1 &&
                uci set network.wan6.proto=none || return 1
            fi
            return 0
            ;;
    esac
    ports=""
    count=0
    for path in /sys/class/net/*; do
        [ ! -e "$path/dsa" ] && [ -z "$(cat "$path/phys_switch_id" 2>/dev/null)" ] || return 0
        [ -e "$path/device" ] && [ "$(cat "$path/type" 2>/dev/null)" = 1 ] || continue
        [ ! -d "$path/wireless" ] && [ ! -e "$path/phy80211" ] || continue
        port=${path##*/}
        case "$port" in eth[0-9]*|en[a-zA-Z0-9]*) ;; *) return 0 ;; esac
        if [ -L "$path/master" ]; then
            [ "$(basename "$(readlink "$path/master")")" = br-lan ] || return 0
        fi
        ports="${ports:+$ports }$port"
        count=$((count + 1))
    done
    [ "$count" -gt 0 ] || return 0
    [ "$(uci -q get network.lan)" = interface ] || return 0
    uci show network | grep -Eq "=(bridge-vlan|switch|switch_vlan)$|\.type='(8021q|8021ad|bonding)'" && return 0
    bridge=""
    for section in $(uci show network | sed -n 's/^\(network\.[^.]*\)=device$/\1/p'); do
        [ "$(uci -q get "$section.name")" = br-lan ] || continue
        [ -z "$bridge" ] && [ "$(uci -q get "$section.type")" = bridge ] || return 0
        bridge=$section
    done
    for member in $(uci -q get "$bridge.ports") $(uci -q get network.lan.device) $(uci -q get network.lan.ifname); do
        case " $ports " in *" $member "*) continue ;; esac
        [ "$member" = br-lan ] && continue
        # A generic single-NIC x86 image can still name an absent eth1 in factory defaults.
        if [ "$count" = 1 ] && printf '%s\n' "$member" | grep -Eq '^eth[0-9]+$' && [ ! -e "/sys/class/net/$member" ]; then
            continue
        fi
        return 0
    done

    wan=""
    if [ "$count" -gt 1 ]; then
        case "$(cat /tmp/sysinfo/board_name 2>/dev/null)" in
            radxa,e20c|friendlyarm,nanopi-r5c) wan=eth1 ;;
            *) wan=eth0 ;;
        esac
        case " $ports " in *" $wan "*) ;; *) return 0 ;; esac
    fi
    if [ -z "$bridge" ]; then
        bridge=$(uci add network device) || return 1
        bridge="network.$bridge"
        uci set "$bridge.type=bridge" && uci set "$bridge.name=br-lan" || return 1
    fi
    uci -q delete "$bridge.ports"
    for port in $ports; do
        [ "$port" = "$wan" ] || uci add_list "$bridge.ports=$port" || return 1
    done
    uci -q delete network.lan.ifname
    uci -q delete network.lan.type
    uci set network.lan.device=br-lan || return 1

    if [ "$count" -eq 1 ]; then
        uci set network.lan.proto=dhcp || return 1
        for key in ipaddr netmask broadcast gateway dns; do uci -q delete "network.lan.$key"; done
        for section in wan wan6; do
            member=$(uci -q get "network.$section.device" || uci -q get "network.$section.ifname")
            case "$member" in "$ports"|br-lan|@wan) uci -q delete "network.$section" ;; esac
        done
        for pool in $(uci -q show dhcp | sed -n 's/^\(dhcp\.[^.]*\)=dhcp$/\1/p'); do
            [ "$(uci -q get "$pool.interface")" = lan ] || continue
            uci set "$pool.ignore=1" && uci set "$pool.ra=disabled" && uci set "$pool.dhcpv6=disabled" && uci set "$pool.ndp=disabled" || return 1
        done
        return 0
    fi
    for section in wan wan6; do
        uci set "network.$section=interface" && uci set "network.$section.device=$wan" || return 1
        uci -q delete "network.$section.ifname"
    done
    uci set network.wan.proto=dhcp && uci set network.wan6.proto=dhcpv6 || return 1
    CUSTOM_IP=$(cat /etc/config/custom_router_ip.txt 2>/dev/null)
    uci set network.lan.proto=static && uci set "network.lan.ipaddr=${CUSTOM_IP:-192.168.88.1}" && uci set network.lan.netmask=255.255.255.0 || return 1
    if [ "$enable_pppoe" = "yes" ]; then
        uci set network.wan.proto=pppoe && uci set "network.wan.username=$pppoe_account" &&
        uci set "network.wan.password=$pppoe_password" && uci set network.wan.peerdns=1 &&
        uci set network.wan.auto=1 && uci set network.wan6.proto=none || return 1
    fi
    return 0
}
configure_ports || exit 1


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
