#!/bin/sh
# Run on the customer's router. No install/update/modprobe/restart/rule changes.
# Restrict output to firmware/kernel/dependency evidence; no subscriptions or UCI dump.
set -u
export LC_ALL=C
section() { printf '\n[%s]\n' "$1"; }
section 'Firmware and kernel (branding alone does not prove origin)'
uname -srmo
for f in /etc/openwrt_release /rom/etc/openwrt_release; do
    if [ -r "$f" ]; then
        printf '%s\n' "$f"
        awk '/^DISTRIB_(ID|RELEASE|REVISION|TARGET|ARCH|DESCRIPTION)=/' "$f"
    fi
done
if command -v ubus >/dev/null 2>&1 && command -v jsonfilter >/dev/null 2>&1; then
    ubus call system board 2>/dev/null | jsonfilter -e '@.model' -e '@.board_name' -e '@.kernel'
fi
section 'Installed dependency records'
pattern='^(kernel|firewall4|nftables|nftables-json|nftables-nojson|luci-app-openclash|luci-app-passwall|dnsmasq-full|ip-full|bash|curl|ca-bundle|ruby|ruby-yaml|unzip|luci-compat|ipt2socks|kmod-(nft-core|nft-tproxy|nf-tproxy|nf-conntrack|nft-socket|nf-socket|nft-nat|nf-nat|nf-reject|nf-reject6|tun|inet-diag))$'
if command -v opkg >/dev/null 2>&1; then
    opkg --version 2>/dev/null
    opkg list-installed 2>/dev/null | awk -v p="$pattern" '$1 ~ p'
fi
if command -v apk >/dev/null 2>&1; then
    apk --version 2>/dev/null
    apk info 2>/dev/null | awk -v p="$pattern" '$1 ~ p'
    # Record versions from the installed DB where the text-format DB is available.
    if [ -r /lib/apk/db/installed ]; then
        awk -v p="$pattern" 'BEGIN {RS=""; FS="\n"}
          {n=""; v=""; for(i=1;i<=NF;i++) {
            if($i ~ /^P:/) n=substr($i,3); if($i ~ /^V:/) v=substr($i,3)
          } if(n ~ p) print n " - " v}' /lib/apk/db/installed
    fi
fi
section 'Module files for RUNNING kernel'
k=$(uname -r)
modules="/lib/modules/$k"
if [ -d "$modules" ]; then
    find "$modules" -type f \( -name 'nft_tproxy.ko*' -o -name 'nft_socket.ko*' \
      -o -name 'nf_tproxy_ipv*.ko*' -o -name 'nf_socket_ipv*.ko*' \
      -o -name 'nf_tables.ko*' -o -name 'tun.ko*' \) -print
    if [ -r "$modules/modules.builtin" ]; then
        awk '/\/(nft_tproxy|nft_socket|nf_tproxy_ipv[46]|nf_socket_ipv[46]|tun)\.ko/' "$modules/modules.builtin"
    fi
else
    printf 'No module directory for running kernel: %s\n' "$modules"
fi
printf 'Available kernel module directories:\n'
for d in /lib/modules/*; do [ ! -d "$d" ] || printf '%s\n' "$d"; done
section 'Loaded modules (absence here does not prove missing support)'
if [ -r /proc/modules ]; then
    awk '$1 ~ /^(nft_tproxy|nft_socket|nf_tproxy_ipv[46]|nf_socket_ipv[46]|nf_tables|tun)$/' /proc/modules
fi
section 'Kernel configuration (y=built-in, m=module)'
if [ -r /proc/config.gz ] && command -v zcat >/dev/null 2>&1; then
    zcat /proc/config.gz | awk '/^(CONFIG_(NFT_TPROXY|NFT_SOCKET|NF_TPROXY_IPV[46]|NF_SOCKET_IPV[46]|NF_TABLES|TUN)=|# CONFIG_(NFT_TPROXY|NFT_SOCKET|NF_TPROXY_IPV[46]|NF_SOCKET_IPV[46]|NF_TABLES|TUN) is not set)/'
else
    printf 'Kernel config unavailable; built-in support cannot be excluded.\n'
fi
section 'Tool versions and dnsmasq build features'
if command -v nft >/dev/null 2>&1; then nft --version 2>/dev/null; fi
if command -v dnsmasq >/dev/null 2>&1; then dnsmasq --version 2>/dev/null | head -n 3; fi
section 'Selected OpenClash mode flags'
if command -v uci >/dev/null 2>&1; then
    for opt in enable en_mode enable_udp_proxy ipv6_enable ipv6_mode enable_v6_udp_proxy; do
        value=$(uci -q get "openclash.config.$opt" 2>/dev/null) || value='unset'
        printf '%s=%s\n' "$opt" "$value"
    done
fi
section 'Counts of relevant kernel errors (no arbitrary log payloads)'
# Do not echo whole log lines: unrelated payloads can contain client identifiers.
dmesg 2>/dev/null | awk '
  /[Uu]nknown symbol/ {symbol++}
  /[Ii]nvalid module format|version magic|disagrees about version/ {abi++}
  /nft_tproxy|nft_socket|nf_tproxy|nf_socket/ {proxy++}
  END {printf "unknown_symbol=%d abi_error=%d proxy_module_mentions=%d\n", symbol, abi, proxy}'
printf '\nRead-only collection complete. No module load or functional TPROXY test performed.\n'
