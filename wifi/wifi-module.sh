#!/bin/sh
# SPDX-FileCopyrightText: Chariox contributors
# SPDX-License-Identifier: GPL-2.0-only
# wifi-module.sh check | install | undo | proof     On the phone, as root, from the folder build-module.sh wrote.
#
# install  puts the patched ath10k_core.ko into /lib/modules/6.12-sdm845/updates. The module that was there before, and
#          this folder, are kept in /var/lib/chariox-wifi-driver, so the way back needs no network:
#              /var/lib/chariox-wifi-driver/kit/wifi-module.sh undo      then restart the phone
#          A new kernel package takes the module out again (hook in /etc/kernel/postinst.d): it fits one package only.
# undo     puts the kept module back, or leaves the kernel's own one in use when there was none.
# proof    says which build runs, and that the 2.4 and 5 GHz abilities are as intended.
# The kernel's own module is never touched. Everything takes effect at the next start. ROOT and SYS are for tests.
set -u
H=$(cd "$(dirname "$0")" && pwd); R=${ROOT:-}; S=${SYS:-/sys}; K=6.12-sdm845; M=ath10k_core
HOOK=$R/etc/kernel/postinst.d/00-chariox-wifi-driver
V=$R/var/lib/chariox-wifi-driver; BEFORE=$V/before; BAND=$V/5ghz-before
# /lib is a link on the phone and depmod answers with real paths, also when updates is not there yet.
U=$(readlink -f "$R/lib/modules/$K")/updates; [ ! -d "$U" ] || U=$(readlink -f "$U"); T=$U/$M.ko

die() { echo "STOP: $*"; exit 1; }
sum() { sha256sum < "$1" | cut -c1-64; }
real() { [ -z "$1" ] || readlink -f "$1"; }
used() { real "$(modinfo -b "$R/" -k $K -F filename $M 2>/dev/null)"; }
orig() { real "$(find "$R/lib/modules/$K/kernel/" -name "$M.ko*" | head -n 1)"; }
sums() { (cd "$H" && sha256sum -c --quiet SHA256SUMS) || die "this folder is not as built"; }
band() { iw phy | awk -v w="$1:" '/^[[:space:]]*Band /{b=$2} b==w && /Capabilities|HT20|HT40|SGI|MCS|streams|STBC|LDPC|AMPDU|A-MPDU|AMSDU|A-MSDU/{sub(/^[ \t]+/,""); print}'; }
put() { # put FILE: the module in use from the next start; a power cut leaves the old or the new one, never half
	cp "$1" "$T.new" && chmod 644 "$T.new" && sync "$T.new" && mv "$T.new" "$T" && depmod -b "$R/" $K && sync; }
drop() { # out of use first, then out of the folder: at a power cut the list never names a file that is gone
	D=$(mktemp -d) || return 1
	for d in lib run etc; do cp "$R/$d"/depmod.d/*.conf "$D/" 2>/dev/null; done
	O=$(orig); O=${O#*"/lib/modules/$K/"}; echo "override $M $K ${O%/*}" > "$D/zz-chariox.conf"
	depmod -C "$D" -b "$R/" $K && sync; e=$?; rm -r "$D"; [ $e = 0 ] || return 1
	rm -f "$T" && depmod -b "$R/" $K && sync && [ "$(used)" = "$(orig)" ]; }
guard() { # a new kernel package keeps the name $K but not the symbol checksums, and updates/ would still win: no Wi-Fi
	mkdir -p "${HOOK%/*}" && cat > "$HOOK.new" <<EOF && chmod 755 "$HOOK.new" && mv "$HOOK.new" "$HOOK" && sync
#!/bin/sh
# Installed by wifi-module.sh: the Wi-Fi driver in $U fits one kernel package only.
[ "\$1" = $K ] || exit 0
rm -rf "$BEFORE"
[ -e "$T" ] || exit 0
rm -f "$T"
depmod -b "$R/" $K || true
echo "chariox-wifi-driver: took the Wi-Fi driver out (kernel package changed); the kernel's own one works after the next start. Build it again for the new kernel." >&2
EOF
}

# Every symbol checksum the new module asks for must be one the phone's own modules ask for, and the other way round.
HEX='{h=tolower($1); sub(/^0x0*/,"",h); print "x" h, $2}'
crc() { modprobe --dump-modversions "$1" | awk "$HEX"; }
fits() {
	D=$(mktemp -d) || die mktemp; W=$(dirname "$O")
	crc "$H/$M.ko" | sort -k2 > "$D/new"
	for f in "$O" "$W"/ath10k_snoc.ko* "$W"/../ath.ko* $(find "$R/lib/modules/$K/kernel/net" -name 'mac80211.ko*' -o -name 'cfg80211.ko*'); do crc "$f"; done | sort -u > "$D/phone"
	BAD=$(awk 'NR==FNR{p[$2]=1;q[$2 $1]=1;c[$2]++;next} !($2 in p){print $2 " unknown";next} !(($2 $1) in q)||c[$2]>1{print $2 " different"}' "$D/phone" "$D/new")
	crc "$W"/ath10k_snoc.ko* > "$D/snoc"; awk "$HEX" "$H/exports.txt" > "$D/exports"
	BAD=$BAD$(awk 'NR==FNR{p[$2]=$1;next} ($2 in p)&&p[$2]!=$1{print $2 " different for ath10k_snoc"}' "$D/exports" "$D/snoc")
	N=$(wc -l < "$D/new"); rm -r "$D"
	[ "$N" -gt 50 ] || die "checksums not readable"
	[ -z "$BAD" ] || die "does not fit this kernel: $BAD"
	echo "all $N symbol checksums fit this phone"; }
early() { # a module in the early start image would win over the updates folder
	I=$R/boot/initrd.img-$K
	[ -f "$I" ] && command -v lsinitramfs >/dev/null || { echo "NOTE: early start image not read"; return; }
	lsinitramfs "$I" | grep -q "/$M\.ko" && die "$M is in the early start image, look first"
	echo "not in the early start image"; }

case "${1:-}" in
check|install)
	sums
	[ -n "$R" ] || [ "$(uname -r)" = $K ] || die "other kernel: $(uname -r)"
	command -v iw >/dev/null || die "iw is missing, the proof needs it"
	O=$(orig); [ -n "$O" ] || die "the kernel's own $M was not found"
	C=$(used); [ "$C" = "$O" ] || [ "$C" = "$T" ] || die "another $M is in use: $C"
	if [ -e "$T" ] && ! cmp -s "$T" "$H/$M.ko"; then
		cut -c1-64 "$H/replaces" | grep -qx "$(sum "$T")" || die "$T is a build this one does not know"
	fi
	fits; early
	echo "in use after a start: $C $(sum "$C")"; echo "new: $(sum "$H/$M.ko")"
	[ "$1" = install ] || { echo "CHECK GOOD"; exit 0; }
	if cmp -s "$T" "$H/$M.ko" 2>/dev/null && [ "$C" = "$T" ]; then guard || die "the hook for a kernel update could not be written"; echo "ALREADY INSTALLED"; exit 0; fi
	mkdir -p "$U" "$V" || die "not written"
	[ "$C" = "$O" ] && { band 2 > "$BAND" && [ -s "$BAND" ] || die "5 GHz abilities not readable"; }
	[ -s "$BAND" ] || die "$BAND is missing, the proof needs it"
	rm -rf "$V/kit.new"
	if [ ! -e "$T" ]; then rm -rf "$BEFORE"
	elif ! cmp -s "$T" "$H/$M.ko"; then
		rm -rf "$BEFORE" && mkdir "$BEFORE" && cp "$T" "$BEFORE/$M.ko" && (cd "$BEFORE" && sha256sum $M.ko > SHA256SUMS) && cmp -s "$T" "$BEFORE/$M.ko" || die "the module in use could not be kept"
	fi
	[ "$H" = "$V/kit" ] || { mkdir "$V/kit.new" && cp "$H"/* "$V/kit.new/" && rm -rf "$V/kit" && mv "$V/kit.new" "$V/kit" || die "the way back could not be kept"; }
	guard || die "the hook for a kernel update could not be written"
	put "$H/$M.ko" && [ "$(used)" = "$T" ] || { "$0" undo; die "the phone would not take the new module; taken back"; }
	echo "kept: $(cut -c1-64 "$BEFORE/SHA256SUMS" 2>/dev/null || echo "nothing, the kernel's own one was in use")"
	echo "INSTALLED; works after the next start. Way back: ${V#"$R"}/kit/wifi-module.sh undo" ;;
undo)
	sums
	if [ -e "$BEFORE/$M.ko" ]; then
		(cd "$BEFORE" && sha256sum -c --quiet SHA256SUMS) || die "the kept module is damaged; nothing was changed"
		cmp -s "$T" "$BEFORE/$M.ko" && { echo "NOTHING TO UNDO"; exit 0; }
		[ ! -e "$T" ] || cmp -s "$T" "$H/$M.ko" || die "$T was changed by somebody; nothing was changed"
		put "$BEFORE/$M.ko" && [ "$(used)" = "$T" ] || die "not written, run undo again"
		echo "PUT BACK $(sum "$T"); works after the next start"; exit 0
	fi
	if [ ! -e "$T" ]; then
		[ "$(used)" != "$(orig)" ] || { echo "NOTHING TO UNDO"; exit 0; }
		depmod -b "$R/" $K && sync && [ "$(used)" = "$(orig)" ] || die "the kernel's own module is not in use, look at depmod"
		rm -f "$HOOK"; echo "the module list was old, repaired; the kernel's own module works after the next start"; exit 0
	fi
	cmp -s "$T" "$H/$M.ko" || die "$T was changed by somebody; nothing was changed"
	drop || die "the kernel's own module is not in use, run undo again"
	rm -f "$HOOK"
	echo "REMOVED; the kernel's own module works after the next start" ;;
proof)
	L=$(od -An -v -tx1 "$S/module/$M/notes/.note.gnu.build-id" 2>/dev/null | tr -d ' \n'); [ -n "$L" ] || die "$M is not loaded"
	case $L in *"$(cat "$H/build-id")") echo "the new driver runs";; *) echo "PROOF NOT GOOD: another build runs"; exit 1;; esac
	B=$(band 1); echo "$B" | grep -q '^HT20$' || { echo "PROOF NOT GOOD: 2.4 GHz not readable"; exit 1; }
	if echo "$B" | grep -q 'HT20/HT40\|HT40 SGI'; then echo "PROOF NOT GOOD: 2.4 GHz still offers 40 MHz"; exit 1; fi
	[ "$(band 2)" = "$(cat "$BAND")" ] || { echo "PROOF NOT GOOD: 5 GHz changed"; exit 1; }
	echo "PROOF GOOD: 2.4 GHz only 20 MHz, 5 GHz as before" ;;
*) sed -n '4,12s/^# \{0,1\}//p' "$0"; exit 2 ;;
esac
