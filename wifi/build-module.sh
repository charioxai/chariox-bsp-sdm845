#!/bin/sh
# SPDX-FileCopyrightText: Chariox contributors
# SPDX-License-Identifier: GPL-2.0-only
# Cross-build the patched ath10k_core.ko and mac80211.ko for the OnePlus 6 (Mobian trixie, linux-image-6.12-sdm845 6.12.49-1).
#
#   build-module.sh TREE OUT
#
# TREE  kernel source at mobian/sdm845-6.12.49-1 with debian/patches applied, the phone's /boot/config, its
#       Module.symvers (../call-audio/gen-symvers.py) and `make modules_prepare` done: the WORK/linux that
#       ../charger/build-module.sh --cross leaves. Only read.
# OUT   receives the folder that is copied to the phone: modules, MANIFEST, SHA256SUMS, wifi-module.sh
set -eu
REL=6.12-sdm845
HERE=$(cd "$(dirname "$0")" && pwd)
die() { echo "build-module: $*" >&2; exit 1; }
[ $# = 2 ] || die "usage: build-module.sh TREE OUT"
TREE=$(cd "$1" && pwd); OUT=$2
P=drivers/net/wireless/ath
[ -f "$TREE/.config" ] && [ -d "$TREE/$P/ath10k" ] && [ -d "$TREE/net/mac80211" ] || die "$TREE is not a prepared kernel tree"
[ -s "$TREE/Module.symvers" ] || die "$TREE has no Module.symvers"
[ ! -e "$OUT" ] || die "$OUT is already there"
want="$REL SMP preempt mod_unload modversions aarch64"

work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
mkdir -p "$work/$P" "$work/net" "$work/out"
cp "$TREE/$P"/*.h "$work/$P/"
cp -r "$TREE/$P/ath10k" "$work/$P/"
cp -r "$TREE/net/mac80211" "$work/net/"
find "$work" \( -name '*.o' -o -name '*.ko' -o -name '*.cmd' -o -name '*.mod*' \) -delete
for p in "$HERE"/patches/*.patch "$HERE"/mac80211/*.patch; do (cd "$work" && patch -s -p1 --fuzz=0 < "$p") || die "$(basename "$p") does not apply"; done
for d in "$P/ath10k" net/mac80211; do
	KBUILD_BUILD_USER=root KBUILD_BUILD_HOST=runner make -C "$TREE" -j"${JOBS:-3}" ARCH=arm64 CROSS_COMPILE="${CROSS_COMPILE:-aarch64-linux-gnu-}" \
		KERNELRELEASE=$REL M="$work/$d" \
		KCFLAGS="-ffile-prefix-map=$work/=" modules
done
for ko in "$work/$P/ath10k/ath10k_core.ko" "$work/net/mac80211/mac80211.ko"; do
	m=$(basename "$ko" .ko)
	[ "$(modinfo -F vermagic "$ko")" = "$want" ] || die "vermagic of $m is '$(modinfo -F vermagic "$ko")', wanted '$want'"
	[ "$(modprobe --dump-modversions "$ko" | wc -l)" -gt 50 ] || die "$m carries no symbol checksums"
	cp "$ko" "$work/out/"
	echo "$m $("${CROSS_COMPILE:-aarch64-linux-gnu-}readelf" -n "$ko" | sed -n 's/.*Build ID: //p')" >> "$work/out/build-id"
	awk -v m="$m" '$3 ~ m "$" {print $1, $2}' "${ko%/*}/Module.symvers" > "$work/out/exports-$m.txt"
	[ -s "$work/out/exports-$m.txt" ] || die "$m offers no symbols"
done
cp "$HERE/wifi-module.sh" "$HERE/replaces" "$work/out/"
{
	echo "release=$REL"
	echo "vermagic=$want"
	echo "package=linux-image-$REL 6.12.49-1"
	echo "patches=$(cd "$HERE" && echo patches/*.patch mac80211/*.patch)"
} > "$work/out/MANIFEST"
(cd "$work/out" && sha256sum -- * > "$work/sums" && mv "$work/sums" SHA256SUMS)
cp -r "$work/out" "$OUT"
echo "built: $OUT"
