#!/bin/sh

# Skip optional keys that the upstream version or profile did not generate.
mzwrt_delete_uci_key() {
    if uci -q get "$1" >/dev/null; then
        uci -q delete "$1"
    fi
}

# An explicit x86 board script can match a DMI-derived name even on generic images.
# Probe it with a separate board.json so its result can be distinguished from 99-default_network.
mzwrt_x86_network_defaults() (
    root="${1:-}"
    [ -r "$root/etc/openwrt_release" ] || return 0
    [ "$(unset DISTRIB_TARGET; . "$root/etc/openwrt_release"; printf '%s' "$DISTRIB_TARGET")" = x86/64 ] || return 0

    network=$(uci -q show network) || return 0
    [ "$(uci -q get network.lan)" = interface ] &&
        [ "$(uci -q get network.lan.proto)" = static ] &&
        [ "$(uci -q get network.lan.device)" = br-lan ] || return 0
    printf '%s\n' "$network" | grep -Eq '=(bridge-vlan|switch|switch_vlan|atm-bridge)$' && return 0
    bridge=$(printf '%s\n' "$network" | sed -n 's/^\(network\.[^.]*\)=device$/\1/p')
    [ "$(uci -q get "$bridge.name")" = br-lan ] &&
        [ "$(uci -q get "$bridge.type")" = bridge ] &&
        [ "$(uci -q get "$bridge.ports")" = eth0 ] || return 0

    for section in $(printf '%s\n' "$network" | sed -n 's/^network\.\([^.]*\)=interface$/\1/p'); do
        case "$section" in
            loopback|lan|wan|wan6) ;;
            planb) [ "$(uci -q get network.planb.device)" = br-lan ] || return 0 ;;
            *) return 0 ;;
        esac
    done
    for section in wan wan6; do
        if uci -q get "network.$section" >/dev/null; then
            [ "$(uci -q get "network.$section")" = interface ] &&
                [ "$(uci -q get "network.$section.device")" = eth1 ] || return 0
        fi
    done

    lan_ports=
    found_eth0=
    for path in "$root"/sys/class/net/*; do
        [ ! -e "$path/dsa" ] && [ -z "$(cat "$path/phys_switch_id" 2>/dev/null)" ] || return 0
        [ -e "$path/device" ] && [ "$(cat "$path/type" 2>/dev/null)" = 1 ] || continue
        [ ! -d "$path/wireless" ] && [ ! -e "$path/phy80211" ] || continue
        if [ -L "$path/master" ]; then
            [ "$(basename "$(readlink "$path/master")")" = br-lan ] || return 0
        fi
        port=${path##*/}
        case "$port" in eth*) ;; *) return 0 ;; esac
        case "${port#eth}" in ''|*[!0-9]*) return 0 ;; esac
        if [ "$port" = eth0 ]; then
            found_eth0=1
        else
            lan_ports="${lan_ports:+$lan_ports }$port"
        fi
    done
    [ -n "$found_eth0" ] || return 0

    board_script="$root/etc/board.d/02_network"
    [ -r "$board_script" ] || return 0
    probe=$(mktemp -d /tmp/mzwrt-x86-board.XXXXXX) || return 0
    rollback_keys=
    trap '
        if [ "$?" -ne 0 ]; then
            set -f
            for key in $rollback_keys; do
                uci -q revert "$key" || :
            done
        fi
        rm -f "$probe/board.json"
        rmdir "$probe"
    ' EXIT
    CFG="$probe/board.json" sh "$board_script" >/dev/null 2>&1 || return 0
    jsonfilter -i "$probe/board.json" -e '@.model' >/dev/null 2>&1 || return 0
    for section in network network_device bridge switch; do
        if jsonfilter -i "$probe/board.json" -e "@.$section" >/dev/null 2>&1; then
            return 0
        fi
    done

    if [ -z "$lan_ports" ]; then
        dhcp=$(uci -q show dhcp) || return 1
        rollback_keys='network.lan network.wan network.wan6'
        uci -q set network.lan.proto=dhcp || return 1
        for option in ipaddr netmask broadcast gateway dns ip6addr ip6gw ip6assign ip6hint ip6ifaceid ip6class; do
            mzwrt_delete_uci_key "network.lan.$option" || return 1
        done
        for section in wan wan6; do
            mzwrt_delete_uci_key "network.$section" || return 1
        done
        for pool in $(printf '%s\n' "$dhcp" | sed -n 's/^\(dhcp\.[^.]*\)=dhcp$/\1/p'); do
            [ "$(uci -q get "$pool.interface")" = lan ] || continue
            rollback_keys="$rollback_keys $pool"
            uci -q set "$pool.ignore=1" || return 1
            for option in dhcpv4 dhcpv6 ra ndp; do
                uci -q set "$pool.$option=disabled" || return 1
            done
        done
        return 0
    fi

    rollback_keys="$bridge.ports network.wan network.wan6"
    uci -q delete "$bridge.ports" || return 1
    for port in $lan_ports; do
        uci -q add_list "$bridge.ports=$port" || return 1
    done
    for section in wan wan6; do
        if ! uci -q get "network.$section" >/dev/null; then
            case "$section" in wan) protocol=dhcp ;; wan6) protocol=dhcpv6 ;; esac
            uci -q set "network.$section=interface" &&
                uci -q set "network.$section.proto=$protocol" || return 1
        fi
        uci -q set "network.$section.device=eth0" || return 1
    done
)
