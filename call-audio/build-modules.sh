#!/bin/sh
# SPDX-FileCopyrightText: Chariox contributors
# SPDX-License-Identifier: GPL-2.0-only
# Build the call-audio sound modules for exactly the kernel the phone runs (OnePlus 6, Mobian trixie,
# linux-image-6.12-sdm845 6.12.49-1).
#
#   build-modules.sh OUT [WORK]           Native build ON THE PHONE, about 10 minutes the first time. Needs git make
#                                         gcc-12 bc flex bison python3 (apt-get install --no-install-recommends git make
#                                         gcc-12 bc flex bison: no package is upgraded by it).
#   build-modules.sh --cross OUT [WORK]   The same modules on another machine. Needs from the phone:
#                                         KERNEL_CONFIG=/path/to/its /boot/config-6.12-sdm845,
#                                         SYMVERS=/path/to/Module.symvers (gen-symvers.py run on its stock modules),
#                                         KERNEL_BUILD='<its uname -v>'.
#
# OUT receives the .ko files, MANIFEST and SHA256SUMS (call-audio-modules.sh install OUT). WORK keeps the kernel tree
# between builds (default /var/cache/chariox/call-audio-build); kernel-tree.sh gives it the patches of this directory.
#
# The source is the Debian kernel the image was built from: Mobian's qcom-linux at the tag of the installed
# package, with its debian/patches series, plus patches/0002-0008 of this directory (0001 changes apr.c, which is
# built into the kernel image, so it is not part of a module build). linux-headers for 6.12.49-1 is no longer
# published and the kernel has CONFIG_MODVERSIONS=y, so Module.symvers is rebuilt from the symbol CRCs recorded in
# the stock modules (gen-symvers.py).
set -eu
REL=6.12-sdm845
PACKAGE=linux-image-$REL
PACKAGE_VERSION=6.12.49-1
TAG=mobian/sdm845-$PACKAGE_VERSION
REPO=https://salsa.debian.org/Mobian-team/devices/kernels/qcom-linux.git
HERE=$(cd "$(dirname "$0")" && pwd)
USAGE="usage: build-modules.sh [--cross] OUT [WORK]"

die() { echo "build-modules: $*" >&2; exit 1; }
abs_path() { case "$1" in /*) printf '%s\n' "$1" ;; *) printf '%s/%s\n' "$PWD" "$1" ;; esac; }

CROSS=
if [ "${1:-}" = --cross ]; then CROSS=1; shift; fi
OUT=$(abs_path "${1:?$USAGE}")
WORK=$(abs_path "${2:-/var/cache/chariox/call-audio-build}")

# The modules must match the phone's kernel build to the symbol CRC: refuse anything else.
if [ -n "$CROSS" ]; then
	[ -s "${KERNEL_CONFIG:-}" ] || die "--cross needs KERNEL_CONFIG=/path/to/config-$REL of the phone. Nothing was built."
	[ -s "${SYMVERS:-}" ] || die "--cross needs SYMVERS=/path/to/Module.symvers of the phone (gen-symvers.py). Nothing was built."
	[ -n "${KERNEL_BUILD:-}" ] || die "--cross needs KERNEL_BUILD, the phone's 'uname -v'. Nothing was built."
	CONFIG=$(abs_path "$KERNEL_CONFIG")
	SYMVERS=$(abs_path "$SYMVERS")
	BUILD=$KERNEL_BUILD
	MAKE="make ARCH=arm64 CROSS_COMPILE=${CROSS_COMPILE:-aarch64-linux-gnu-} KERNELRELEASE=$REL"
	stock_vermagic="$REL SMP preempt mod_unload modversions aarch64"
else
	[ "$(uname -r)" = "$REL" ] || die "this phone runs kernel $(uname -r); this build is for $REL ($PACKAGE $PACKAGE_VERSION). Nothing was built."
	have=$(dpkg-query -W -f '${Version}' "$PACKAGE" 2>/dev/null || true)
	[ "$have" = "$PACKAGE_VERSION" ] || die "this phone has $PACKAGE ${have:-not installed}; the patches and the kernel tag are for $PACKAGE_VERSION. Nothing was built. Port the patches to the new kernel tag first."
	CONFIG=/boot/config-$REL
	SYMVERS=
	BUILD=$(uname -v)
	MAKE="make CC=gcc-12 KERNELRELEASE=$REL"
	stock_vermagic=$(modinfo -F vermagic "/lib/modules/$REL/kernel/sound/soc/qcom/qdsp6/q6voice.ko"*)
fi

"$HERE/kernel-tree.sh" "$WORK/linux" "$TAG" "$REPO" || die "the kernel tree $WORK/linux does not have the patches. Nothing was built."
cd "$WORK/linux"
cp "$CONFIG" .config
$MAKE olddefconfig
$MAKE -j"$(nproc)" modules_prepare
if [ -n "$SYMVERS" ]; then cp "$SYMVERS" Module.symvers; else python3 "$HERE/gen-symvers.py" "/lib/modules/$REL" > Module.symvers; fi
$MAKE -j"$(nproc)" W=1 M=sound/soc/qcom modules
# Only the codec module patches 0006-0007 change, not the whole codecs directory.
$MAKE W=1 M=sound/soc/codecs snd-soc-wcd934x.ko

stage="${OUT:?}.new"
rm -rf "${stage:?}"
mkdir -p "$stage"
# The modules the patches change; the others of the directory are the same as stock.
for m in snd-q6dsp-common q6afe q6asm q6adm q6afe-dai q6routing q6asm-dai q6cvs q6voice q6voice-dai; do
	cp "sound/soc/qcom/qdsp6/$m.ko" "$stage/"
done
cp sound/soc/qcom/snd-soc-sdm845.ko sound/soc/codecs/snd-soc-wcd934x.ko "$stage/"
for ko in "$stage"/*.ko; do
	got=$(modinfo -F vermagic "$ko")
	[ "$got" = "$stock_vermagic" ] || die "$(basename "$ko") was built with vermagic '$got', the kernel has '$stock_vermagic'; nothing was written to $OUT"
done
{
	echo "release=$REL"
	echo "build=$BUILD"
	echo "vermagic=$stock_vermagic"
	echo "package=$PACKAGE $PACKAGE_VERSION"
	echo "patches=$(cd "$HERE/patches" && ls 000[2-9]-*.patch | tr '\n' ' ' | sed 's/ $//')"
	echo "source=$REPO $TAG $(git rev-parse HEAD)"
} > "$stage/MANIFEST"
(cd "$stage" && sha256sum -- *.ko MANIFEST > SHA256SUMS)
rm -rf "${OUT:?}"
mv "${stage:?}" "${OUT:?}"
echo "built: $OUT (on the phone: call-audio-modules.sh install $OUT, then restart the phone)"
