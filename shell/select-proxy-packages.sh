#!/bin/sh
# Preserve the branch's selected applications; add dependencies only when needed.
set -eu
[ "$#" -eq 1 ] || { echo "Usage: $0 PACKAGES" >&2; exit 2; }
packages=$1
common=
case " $packages " in
    *" luci-app-openclash "*)
        common=yes
        packages="$packages dnsmasq-full ip-full bash curl ca-bundle ruby ruby-yaml unzip luci-compat kmod-tun kmod-inet-diag"
        ;;
esac
case " $packages " in
    *" luci-app-passwall "*)
        common=yes
        packages="$packages dnsmasq-full ip-full ipt2socks kmod-nft-socket kmod-nf-socket kmod-nf-reject kmod-nf-reject6"
        ;;
esac
if [ "$common" = yes ]; then
    packages="$packages firewall4 nftables-json kmod-nft-core kmod-nft-nat kmod-nf-nat kmod-nft-tproxy kmod-nf-tproxy kmod-nf-conntrack"
fi
printf '%s\n' "$packages"
