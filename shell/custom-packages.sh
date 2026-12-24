#!/bin/bash
# MzWrt x86 默认插件（ImmortalWrt 24.10 / IPK）
CUSTOM_PACKAGES=""
CUSTOM_PACKAGES="$CUSTOM_PACKAGES luci-app-store luci-app-quickstart luci-i18n-quickstart-zh-cn"
CUSTOM_PACKAGES="$CUSTOM_PACKAGES luci-app-partexp luci-i18n-partexp-zh-cn"
CUSTOM_PACKAGES="$CUSTOM_PACKAGES luci-app-turboacc"
CUSTOM_PACKAGES="$CUSTOM_PACKAGES luci-app-openclash luci-compat kmod-tun kmod-inet-diag kmod-nft-tproxy bash curl ip-full unzip"
CUSTOM_PACKAGES="$CUSTOM_PACKAGES geoview xray-core sing-box hysteria luci-app-passwall luci-i18n-passwall-zh-cn"

# Native firewall4 transparency: explicitly select Kconfig-only dependencies.
CUSTOM_PACKAGES="$CUSTOM_PACKAGES firewall4 nftables-json kmod-nft-tproxy kmod-nft-socket kmod-nft-nat ipt2socks kmod-nf-reject kmod-nf-reject6"
