#!/bin/sh
# ImageBuilder installed-package manifests only; never scan the package cache.
# Policy: native firewall4/nftables images, stock modular kernels, IPv6 enabled.
# Usage: check-proxy-manifest.sh TARGET_DIR [auto|both]
set -eu
[ "$#" -ge 1 ] && [ "$#" -le 2 ] || { echo "Usage: $0 TARGET_DIR [auto|both]" >&2; exit 2; }
dir=$1
[ -d "$dir" ] || { echo "Not a target directory: $dir" >&2; exit 1; }
expected=${2:-auto}
case "$expected" in auto|both) ;; *) echo "Invalid expectation: $expected" >&2; exit 2;; esac
set -- "$dir"/*.manifest
[ -f "$1" ] || { echo "No installed-package manifest: $dir" >&2; exit 1; }
failed=0
has() { awk -v p="$1" '$1 == p { found=1 } END { exit !found }' "$manifest"; }
require() {
    if ! has "$1"; then
        echo "FAIL [$manifest]: missing $1" >&2
        failed=1
    fi
}
for manifest do
    [ -f "$manifest" ] || continue
    echo "Checking transparent-proxy dependencies: $manifest"
    if [ "$expected" = both ]; then
        require luci-app-openclash
        require luci-app-passwall
    fi
    if ! has luci-app-openclash && ! has luci-app-passwall; then
        [ "$expected" != auto ] || echo "SKIP [$manifest]: no OpenClash or PassWall"
        continue
    fi
    # nftables is a virtual package; manifests contain a concrete provider.
    if ! has nftables-json && ! has nftables-nojson && ! has nftables; then
        echo "FAIL [$manifest]: missing nftables provider (json/nojson)" >&2
        failed=1
    fi
    for p in firewall4 ip-full dnsmasq-full kmod-nft-core kmod-nft-nat \
        kmod-nf-nat kmod-nft-tproxy kmod-nf-tproxy kmod-nf-conntrack; do
        require "$p"
    done
    if has luci-app-openclash; then
        # OpenClash Makefile: runtime DEPENDS + PACKAGE_kmod-inet-diag.
        for p in bash curl ca-bundle ruby ruby-yaml unzip luci-compat \
            kmod-tun kmod-inet-diag; do require "$p"; done
    fi
    if has luci-app-passwall; then
        # PassWall's Nftables_Transparent_Proxy Kconfig selections.
        for p in ipt2socks kmod-nft-socket kmod-nf-socket \
            kmod-nf-reject kmod-nf-reject6; do require "$p"; done
    fi
done
[ "$failed" -eq 0 ] || exit 1
echo "PASS: installed-package transparency checks completed"
