#!/bin/sh
# These four iStore packages are published in the architecture-independent feed.
set -eu
case "$1" in
    ipk) base=https://istore.istoreos.com/repo/all/store; suffix='_all\.ipk'; sep=_ ;;
    apk) base=https://istore.istoreos.com/repo-apk/all/store; suffix='\.apk'; sep=- ;;
    *) exit 1 ;;
esac
index=$(mktemp)
trap 'rm -f "$index"' EXIT
curl -fsSL --retry 3 "$base/" -o "$index"
mkdir -p packages
for pkg in luci-app-store luci-lib-taskd luci-lib-xterm taskd; do
    file=$(sed -nE "s/.*href=\"(${pkg}${sep}[0-9][A-Za-z0-9._+~-]*${suffix})\".*/\1/p" "$index")
    [ "$(printf '%s\n' "$file" | awk 'NF { n++ } END { print n+0 }')" = 1 ] || {
        echo "无法确定 iStore 通用包 $pkg ($1)" >&2; exit 1
    }
    curl -fsSL --retry 3 "$base/$file" -o "packages/$file"
done
