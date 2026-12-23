#!/bin/sh
# SPDX-FileCopyrightText: Chariox contributors
# SPDX-License-Identifier: GPL-2.0-only
# Cross-build the patched ath10k_core.ko for the OnePlus 6 (Mobian trixie, linux-image-6.12-sdm845 6.12.49-1).
#
#   build-module.sh TREE OUT
#
# TREE  kernel source at mobian/sdm845-6.12.49-1 with debian/patches applied, the phone's /boot/config, its
#       Module.symvers (../call-audio/gen-symvers.py) and `make modules_prepare` done: the WORK/linux that
#       ../charger/build-module.sh --cross leaves. Only read.
# OUT   receives the folder that is copied to the phone: module, MANIFEST, SHA256SUMS, wifi-module.sh
set -eu
REL=6.12-sdm845
HERE=$(cd "$(dirname "$0")" && pwd)
die() { echo "build-module: $*" >&2; exit 1; }
[ $# = 2 ] || die "usage: build-module.sh TREE OUT"
TREE=$(cd "$1" && pwd); OUT=$2
P=drivers/net/wireless/ath
[ -f "$TREE/.config" ] && [ -d "$TREE/$P/ath10k" ] || die "$TREE is not a prepared kernel tree"
[ -s "$TREE/Module.symvers" ] || die "$TREE has no Module.symvers"
[ ! -e "$OUT" ] || die "$OUT is already there"

work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
mkdir -p "$work/$P"
cp "$TREE/$P"/*.h "$work/$P/"
cp -r "$TREE/$P/ath10k" "$work/$P/"
find "$work" \( -name '*.o' -o -name '*.ko' -o -name '*.cmd' -o -name '*.mod*' \) -delete
for p in "$HERE"/patches/*.patch; do (cd "$work" && patch -s -p1 --fuzz=0 < "$p") || die "$(basename "$p") does not apply"; done
KBUILD_BUILD_USER=root KBUILD_BUILD_HOST=runner make -C "$TREE" -j"${JOBS:-3}" ARCH=arm64 CROSS_COMPILE="${CROSS_COMPILE:-aarch64-linux-gnu-}" \
	KERNELRELEASE=$REL M="$work/$P/ath10k" \
	KCFLAGS="-ffile-prefix-map=$work/=" modules
ko=$work/$P/ath10k/ath10k_core.ko
want="$REL SMP preempt mod_unload modversions aarch64"
[ "$(modinfo -F vermagic "$ko")" = "$want" ] || die "vermagic is '$(modinfo -F vermagic "$ko")', wanted '$want'"
[ "$(modprobe --dump-modversions "$ko" | wc -l)" -gt 50 ] || die "the module carries no symbol checksums"

mkdir -p "$OUT"
cp "$ko" "$HERE/wifi-module.sh" "$HERE/replaces" "$OUT/"
"${CROSS_COMPILE:-aarch64-linux-gnu-}readelf" -n "$ko" | sed -n 's/.*Build ID: //p' > "$OUT/build-id"
awk '$3 ~ /ath10k_core$/ {print $1, $2}' "$work/$P/ath10k/Module.symvers" > "$OUT/exports.txt"
{
	echo "release=$REL"
	echo "vermagic=$want"
	echo "package=linux-image-$REL 6.12.49-1"
	echo "patches=$(cd "$HERE/patches" && echo *.patch)"
} > "$OUT/MANIFEST"
(cd "$OUT" && sha256sum -- * > "$work/sums" && mv "$work/sums" SHA256SUMS)
echo "built: $OUT"
