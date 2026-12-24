#!/bin/sh
# Check the ImageBuilder output before the existing upload step.
set -eu
[ "$#" -ge 4 ] && [ "$#" -le 5 ] || { echo "Usage: $0 DIR full|lite yes|no 24|25 [family]" >&2; exit 2; }
dir=$1
edition=$2
docker=$3
series=$4
family=${5:-}
case "$edition" in full|lite) ;; *) echo "Invalid edition: $edition" >&2; exit 2;; esac
case "$docker" in yes|no) ;; *) echo "Invalid Docker policy: $docker" >&2; exit 2;; esac
case "$series" in 24|25) ;; *) echo "Invalid series: $series" >&2; exit 2;; esac
set -- "$dir"/*.manifest
[ -f "$1" ] || { echo "无法确定固件 manifest: $dir" >&2; exit 1; }
has() { awk -v p="$1" '$1 == p { found=1 } END { exit !found }' "$manifest"; }
require() { has "$1" || { echo "固件缺少 $1" >&2; exit 1; }; }
exclude() { if has "$1"; then echo "固件意外包含 $1" >&2; exit 1; fi; }
for manifest do
    [ -f "$manifest" ] || continue
    require luci-app-store
    if [ "$edition" != lite ] || [ "$family" != mt7621 ]; then
        require quickstart
        require luci-app-quickstart
    fi
    exclude luci-app-passwall2
    if [ "$edition" = full ] || [ "$edition" = lite ]; then
        for p in luci-app-passwall luci-app-openclash luci-app-partexp luci-theme-argon; do require "$p"; done
        [ "$series" != 24 ] || require luci-app-turboacc
    else
        exclude luci-app-openclash
        exclude luci-app-passwall
    fi
    if [ "$docker" = yes ]; then
        require docker
        require dockerd
        require luci-app-dockerman
    else
        exclude docker
        exclude dockerd
        exclude luci-app-dockerman
    fi
done

sh "$(dirname "$0")/check-proxy-manifest.sh" "$dir" auto
