#!/bin/bash
# SPDX-FileCopyrightText: Chariox contributors
# SPDX-License-Identifier: GPL-2.0-only
# Simulated radios with the phone's kernel, mac80211 before and after ../../mac80211: damaged beacons. In the container of ./Dockerfile.
#
#   run.sh TREE KERNEL OUT
#
# TREE    prepared kernel tree, see ../../build-module.sh. Only read.
# KERNEL  folder with the phone's Image and its cfg80211.ko, libarc4.ko and rfkill.ko
# OUT     receives the modules and one log for each case
# Good when "before" loses the connection and "after" keeps it, and both leave an AP whose whole beacons have no VHT.
set -eu
H=$(cd "$(dirname "$0")" && pwd); TREE=$(cd "$1" && pwd); K=$(cd "$2" && pwd); mkdir "$3"; O=$(cd "$3" && pwd); w=$(mktemp -d); trap 'rm -rf "${w:?}"' EXIT
for d in before after; do mkdir -p "$w/$d/net"; cp -r "$TREE/net/mac80211" "$w/$d/net/"; done
for p in "$H"/../../mac80211/*.patch; do patch -s -d "$w/after" -p1 --fuzz=0 < "$p"; done
S=drivers/net/wireless/virtual; mkdir -p "$w/sim/$S"; cp "$TREE/$S"/mac80211_hwsim.[ch] "$w/sim/$S/"; patch -s -d "$w/sim" -p1 --fuzz=0 < "$H/hwsim.patch"; echo 'obj-m := mac80211_hwsim.o' > "$w/sim/$S/Makefile"
for m in before/net/mac80211 after/net/mac80211 "sim/$S"; do KBUILD_BUILD_USER=root KBUILD_BUILD_HOST=runner make -C "$TREE" -j"${JOBS:-3}" ARCH=arm64 CROSS_COMPILE=aarch64-linux-gnu- KERNELRELEASE=6.12-sdm845 M="$w/$m" modules > "$O/build-${m%%/*}.log" 2>&1; done
crc() { modprobe --dump-modversions "$w/$1/net/mac80211/mac80211.ko" | sort; awk '{print $1, $2}' "$w/$1/net/mac80211/Module.symvers" | sort; }
[ "$(crc before)" = "$(crc after)" ] || { echo "FAIL the symbol checksums changed"; exit 1; }
f=$w/fs; mkdir -p "$f/t"; for d in /arm/deb/*.deb; do dpkg-deb -x "$d" "$f"; done
for d in bin sbin lib; do cp -a "$f/$d/." "$f/usr/$d/"; rm -r "${f:?}/$d"; ln -s "usr/$d" "$f/$d"; done
for a in cat sed seq grep sleep tail dmesg insmod; do [ -e "$f/usr/bin/$a" ] || [ -e "$f/usr/sbin/$a" ] || ln -s /bin/busybox "$f/usr/bin/$a"; done
mkdir -p "$f"/{proc,sys,run,tmp,dev}; install -m 755 "$H/init" "$f/init"; cp "$K"/{cfg80211,libarc4,rfkill}.ko "$w/sim/$S/mac80211_hwsim.ko" "$f/t/"
for v in before after; do cp "$w/$v/net/mac80211/mac80211.ko" "$f/t/mac80211-$v.ko"; cp "$f/t/mac80211-$v.ko" "$O/"; done
truncate -s 400M "$w/fs.img"; mkfs.ext4 -q -F -d "$f" "$w/fs.img"
bad=0; for c in single row join whole; do for v in before after; do (
	cp --sparse=always "$w/fs.img" "$w/$v-$c.img"; timeout 280 qemu-system-aarch64 -M virt -cpu cortex-a57 -smp 2 -m 640 -display none -nic none -monitor none -serial "file:$O/$v-$c.log" -kernel "$K/Image" \
		-drive if=none,id=d,format=raw,file="$w/$v-$c.img" -device qemu-xhci -device usb-storage,drive=d -append "console=ttyAMA0 root=/dev/sda rootwait rw init=/init loglevel=7 panic=3 mac=$v case=$c" </dev/null >/dev/null 2>&1 || true) & done; wait; done
for c in single row join whole; do for v in before after; do l=$O/$v-$c.log; n=$(grep -c " FAIL " "$l" || true); want=green; [ $v = after ] || [ $c = whole ] || want=red
	if ! grep -q "T $v/$c END" "$l"; then r=BROKEN; elif [ "$n" = 0 ]; then r=green; elif grep -q "FAIL .*connections lost: [1-9]" "$l"; then r=red; else r=BROKEN; fi
	[ $r = $want ] && g=ok || { g=FAIL; bad=1; }; echo "$g $v/$c: $r, wanted $want. $(grep -aE "^T .*(connections lost|FAIL)" "$l" | tr -d '\r' | sed 's/^T [^ ]* //' | tr '\n' ';')"; done; done; exit $bad
