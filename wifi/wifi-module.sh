#!/bin/sh
# SPDX-FileCopyrightText: Chariox contributors
# SPDX-License-Identifier: GPL-2.0-only
# wifi-module.sh check | install | undo | proof     On the phone, as root, from the folder build-module.sh wrote.
#
# install  puts the patched ath10k_core.ko and mac80211.ko into /lib/modules/6.12-sdm845/updates. What was there before,
#          and this folder, are kept in /var/lib/chariox-wifi-driver, so the way back needs no network:
#              /var/lib/chariox-wifi-driver/kit/wifi-module.sh undo      then restart the phone
#          The next start is a trial: Wi-Fi for one minute, then the phone leaves its access point once while no call is on
#          (only that uses the new key code) and must have Wi-Fi for another minute, without a crash of the modem and with a
#          good proof. Otherwise, or after 5 minutes without Wi-Fi, the phone goes back and restarts once by itself.
#          After two starts that never got so far, the third one goes back before the modules load.
#          A new kernel package takes the modules out again (hook in /etc/kernel/postinst.d): they fit one package only.
# undo     puts the kept modules back; where there was none, the kernel's own one is used again.
# proof    says which build runs, and that the 2.4 and 5 GHz abilities are as intended.
# The kernel's own modules are never touched. Everything takes effect at the next start. ROOT and SYS are for tests.
set -u
H=$(cd "$(dirname "$0")" && pwd); R=${ROOT:-}; S=${SYS:-/sys}; K=6.12-sdm845; ALL="mac80211 ath10k_core"
HOOK=$R/etc/kernel/postinst.d/00-chariox-wifi-driver; UNITS=$R/etc/systemd/system
V=$R/var/lib/chariox-wifi-driver; BEFORE=$V/before; BAND=$V/5ghz-before; TRIAL=$V/trial
# /lib is a link on the phone and depmod answers with real paths, also when updates is not there yet.
U=$(readlink -f "$R/lib/modules/$K")/updates; [ ! -d "$U" ] || U=$(readlink -f "$U")

die() { echo "STOP: $*"; exit 1; }
sum() { sha256sum < "$1" | cut -c1-64; }
real() { [ -z "$1" ] || readlink -f "$1"; }
used() { real "$(modinfo -b "$R/" -k $K -F filename "$1" 2>/dev/null)"; }
orig() { real "$(find "$R/lib/modules/$K/kernel/" -name "$1.ko*" | head -n 1)"; }
sums() { (cd "$H" && sha256sum -c --quiet SHA256SUMS) || die "this folder is not as built"; }
band() { iw phy | awk -v w="$1:" '/^[[:space:]]*Band /{b=$2} b==w && /Capabilities|HT20|HT40|SGI|MCS|streams|STBC|LDPC|AMPDU|A-MPDU|AMSDU|A-MSDU/{sub(/^[ \t]+/,""); print}'; }
new_in_place() { for m in $ALL; do cmp -s "$U/$m.ko" "$H/$m.ko" && [ "$(used $m)" = "$U/$m.ko" ] || return 1; done; }
put() { # put FOLDER MODULE...: in use from the next start; a power cut leaves the old or the new one, never half
	from=$1; shift; for m in "$@"; do cp "$from/$m.ko" "$U/$m.ko.new" && chmod 644 "$U/$m.ko.new" && sync "$U/$m.ko.new" && mv "$U/$m.ko.new" "$U/$m.ko" || return 1; done
	depmod -b "$R/" $K && sync; }
drop() { # drop MODULE...: out of use first, then out of the folder: at a power cut the list never names a file that is gone
	D=$(mktemp -d) || return 1
	for d in lib run etc; do cp "$R/$d"/depmod.d/*.conf "$D/" 2>/dev/null; done
	for m in "$@"; do O=$(orig "$m"); O=${O#*"/lib/modules/$K/"}; echo "override $m $K ${O%/*}"; done > "$D/zz-chariox.conf"
	depmod -C "$D" -b "$R/" $K && sync; e=$?; rm -r "$D"; [ $e = 0 ] || return 1
	for m in "$@"; do rm -f "$U/$m.ko"; done; depmod -b "$R/" $K && sync; }
trial_on() { # the two units of the trial start; they exist only until it is decided
	mkdir -p "$UNITS/sysinit.target.wants" "$UNITS/multi-user.target.wants" && printf '0\n' > "$TRIAL" || return 1
	cat > "$UNITS/chariox-wifi-trial-start.service" <<EOF || return 1
[Unit]
Description=New Wi-Fi modules on trial: go back before they load when two starts got no Wi-Fi
DefaultDependencies=no
RequiresMountsFor=/var/lib/chariox-wifi-driver
After=systemd-remount-fs.service
Before=systemd-udev-trigger.service systemd-modules-load.service sysinit.target
ConditionPathExists=/var/lib/chariox-wifi-driver/trial
[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/var/lib/chariox-wifi-driver/kit/wifi-module.sh trial-start
[Install]
WantedBy=sysinit.target
EOF
	cat > "$UNITS/chariox-wifi-trial.service" <<EOF || return 1
[Unit]
Description=New Wi-Fi modules on trial: go back and restart once when there is no Wi-Fi 5 minutes after the start
ConditionPathExists=/var/lib/chariox-wifi-driver/trial
[Service]
ExecStart=/var/lib/chariox-wifi-driver/kit/wifi-module.sh trial-watch
[Install]
WantedBy=multi-user.target
EOF
	ln -sf ../chariox-wifi-trial-start.service "$UNITS/sysinit.target.wants/" && ln -sf ../chariox-wifi-trial.service "$UNITS/multi-user.target.wants/" && sync; }
trial_off() { rm -f "$TRIAL" "$UNITS"/sysinit.target.wants/chariox-wifi-trial-start.service "$UNITS"/multi-user.target.wants/chariox-wifi-trial.service "$UNITS"/chariox-wifi-trial-start.service "$UNITS"/chariox-wifi-trial.service; sync; }
note() { echo "$*"; echo "$(date -u +%FT%TZ) $*" >> "$V/trial.log"; sync; }
wifi() { iw dev wlan0 link 2>/dev/null | grep -q '^Connected' && ip -4 addr show dev wlan0 2>/dev/null | grep -q ' inet '; }
call() { # 0: a call is on, 1: none, 2: ModemManager does not answer, so nobody knows, 3: it answers and sees no modem
	command -v mmcli > /dev/null || return 1
	X=$(timeout 20 mmcli -m any --voice-list-calls 2>/dev/null) || { timeout 20 mmcli -L 2>/dev/null | grep -q '^No modems were found' && return 3; return 2; }
	echo "$X" | grep '/Call/' | grep -qv '(terminated)'; }
gone=0
no_call() { # a modem that crashed and stays away ends every call; one minute of looks, because ModemManager needs time to find a modem
	call; A=$?; if [ $A = 3 ]; then gone=$((gone+1)); [ $gone -ge 12 ]; else gone=0; [ $A = 1 ]; fi; }
crash() { X=$(dmesg) || return 1; echo "$X" | grep -E 'remoteproc.*(crash detected|fatal error)|ath10k.*firmware crashed' | tail -n 1; } # the last one, with its time; the kernel's log drops old lines, so a count says nothing
leave() { # starts the connection in use anew: leaves the access point and joins again; when that fails NetworkManager goes on trying
	C=$(nmcli -g GENERAL.CON-UUID device show wlan0 2>/dev/null) && [ -n "$C" ] || return 1
	nmcli -w 60 connection up uuid "$C" ifname wlan0 > /dev/null 2>&1 || ! wifi; }
guard() { # a new kernel package keeps the name $K but not the symbol checksums, and updates/ would still win: no Wi-Fi
	mkdir -p "${HOOK%/*}" && cat > "$HOOK.new" <<EOF && chmod 755 "$HOOK.new" && mv "$HOOK.new" "$HOOK" && sync
#!/bin/sh
# Installed by wifi-module.sh: the Wi-Fi modules in $U fit one kernel package only.
[ "\$1" = $K ] || exit 0
rm -rf "$BEFORE" "$TRIAL"
[ -e "$U/mac80211.ko" ] || [ -e "$U/ath10k_core.ko" ] || exit 0
rm -f "$U/mac80211.ko" "$U/ath10k_core.ko"
depmod -b "$R/" $K || true
echo "chariox-wifi-driver: took the Wi-Fi modules out (kernel package changed); the kernel's own ones work after the next start. Build them again for the new kernel." >&2
EOF
}

# Every symbol checksum the new modules ask for must be one the phone's own modules ask for, and what they offer must be what the others ask for.
HEX='{h=tolower($1); sub(/^0x0*/,"",h); print "x" h, $2}'
crc() { modprobe --dump-modversions "$1" | awk "$HEX"; }
fits() {
	D=$(mktemp -d) || die mktemp; W=$(dirname "$(orig ath10k_core)"); N=0; BAD=
	for f in "$W"/ath10k_core.ko* "$W"/ath10k_snoc.ko* "$W"/../ath.ko* $(find "$R/lib/modules/$K/kernel/net" -name 'mac80211.ko*' -o -name 'cfg80211.ko*'); do crc "$f"; done | sort -u > "$D/phone"
	for m in $ALL; do
		crc "$H/$m.ko" | sort -k2 > "$D/new"; n=$(wc -l < "$D/new"); [ "$n" -gt 50 ] || die "checksums of $m not readable"; N=$((N+n))
		BAD=$BAD$(awk 'NR==FNR{p[$2]=1;q[$2 $1]=1;c[$2]++;next} !($2 in p){print $2 " unknown";next} !(($2 $1) in q)||c[$2]>1{print $2 " different"}' "$D/phone" "$D/new")
		awk "$HEX" "$H/exports-$m.txt" > "$D/exports"
		BAD=$BAD$(awk 'NR==FNR{p[$2]=$1;next} ($2 in p)&&p[$2]!=$1{print $2 " different for the others"}' "$D/exports" "$D/phone")
	done; rm -r "$D"
	[ -z "$BAD" ] || die "does not fit this kernel: $BAD"
	echo "all $N symbol checksums fit this phone"; }
early() { # a module in the early start image would win over the updates folder
	I=$R/boot/initrd.img-$K
	[ -f "$I" ] && command -v lsinitramfs >/dev/null || { echo "NOTE: early start image not read"; return; }
	L=$(lsinitramfs "$I") && [ -n "$L" ] || die "the early start image could not be read"
	for m in $ALL; do ! echo "$L" | grep -q "/$m\.ko" || die "$m is in the early start image, look first"; done
	echo "not in the early start image"; }

case "${1:-}" in
check|install)
	sums
	[ -n "$R" ] || [ "$(uname -r)" = $K ] || die "other kernel: $(uname -r)"
	command -v iw >/dev/null || die "iw is missing, the proof needs it"
	command -v nmcli >/dev/null || die "nmcli is missing, the trial needs it"
	for m in $ALL; do
		O=$(orig $m); [ -n "$O" ] || die "the kernel's own $m was not found"
		C=$(used $m); T=$U/$m.ko; [ "$C" = "$O" ] || [ "$C" = "$T" ] || die "another $m is in use: $C"
		if [ -e "$T" ] && ! cmp -s "$T" "$H/$m.ko"; then
			cut -c1-64 "$H/replaces" | grep -qx "$(sum "$T")" || die "$T is a build this one does not know"
		fi
	done
	fits; early
	for m in $ALL; do C=$(used $m); echo "$m in use after a start: $C $(sum "$C"); new: $(sum "$H/$m.ko")"; done
	[ "$1" = install ] || { echo "CHECK GOOD"; exit 0; }
	if new_in_place; then guard || die "the hook for a kernel update could not be written"; echo "ALREADY INSTALLED"; exit 0; fi
	mkdir -p "$U" "$V" || die "not written"
	[ "$(used ath10k_core)" = "$(orig ath10k_core)" ] && { band 2 > "$BAND" && [ -s "$BAND" ] || die "5 GHz abilities not readable"; }
	[ -s "$BAND" ] || die "$BAND is missing, the proof needs it"
	# Keep what is there. After an install of this same folder that a power cut stopped, some modules are the new ones already: what was kept then stays.
	keep=; some=; for m in $ALL; do [ ! -e "$U/$m.ko" ] || { keep="$keep $m"; ! cmp -s "$U/$m.ko" "$H/$m.ko" || some=1; }; done
	if [ -z "$some" ] || ! cmp -s "$BEFORE/for" "$H/SHA256SUMS"; then
		rm -rf "$BEFORE.new" && mkdir "$BEFORE.new" || die "the modules in use could not be kept"
		for m in $keep; do cp "$U/$m.ko" "$BEFORE.new/" && cmp -s "$U/$m.ko" "$BEFORE.new/$m.ko" || die "$m could not be kept"; done
		(cd "$BEFORE.new" && for m in $keep; do sha256sum "$m.ko"; done > SHA256SUMS) && cp "$H/SHA256SUMS" "$BEFORE.new/for" && sync && rm -rf "$BEFORE" && mv "$BEFORE.new" "$BEFORE" && sync || die "the modules in use could not be kept"
	fi
	rm -rf "$V/kit.new"
	[ "$H" = "$V/kit" ] || { mkdir "$V/kit.new" && cp "$H"/* "$V/kit.new/" && rm -rf "$V/kit" && mv "$V/kit.new" "$V/kit" || die "the way back could not be kept"; }
	guard || die "the hook for a kernel update could not be written"
	trial_on || { trial_off; die "the trial could not be prepared"; }
	put "$H" $ALL && new_in_place || { "$V/kit/wifi-module.sh" undo; die "the phone would not take the new modules; taken back"; }
	for m in $ALL; do echo "kept: $m $(grep " $m.ko" "$BEFORE/SHA256SUMS" 2>/dev/null | cut -c1-64 | grep . || echo "the kernel's own one was in use")"; done
	echo "INSTALLED; works after the next start, which is a trial. Way back: ${V#"$R"}/kit/wifi-module.sh undo" ;;
undo)
	sums
	[ ! -e "$BEFORE/SHA256SUMS" ] || [ ! -s "$BEFORE/SHA256SUMS" ] || (cd "$BEFORE" && sha256sum -c --quiet SHA256SUMS) || die "a kept module is damaged; nothing was changed"
	back=; out=; for m in $ALL; do
		if [ -e "$BEFORE/$m.ko" ]; then cmp -s "$U/$m.ko" "$BEFORE/$m.ko" && [ "$(used $m)" = "$U/$m.ko" ] || back="$back $m"
		elif [ -e "$U/$m.ko" ] || [ "$(used $m)" != "$(orig $m)" ]; then out="$out $m"; fi
		[ ! -e "$U/$m.ko" ] || cmp -s "$U/$m.ko" "$BEFORE/$m.ko" || cmp -s "$U/$m.ko" "$H/$m.ko" || die "$U/$m.ko was changed by somebody; nothing was changed"
	done
	[ -n "$back$out" ] || { trial_off; echo "NOTHING TO UNDO"; exit 0; }
	# shellcheck disable=SC2086 # lists of module names
	[ -z "$out" ] || drop $out || die "the kernel's own modules are not in use, run undo again"
	# shellcheck disable=SC2086
	[ -z "$back" ] || put "$BEFORE" $back || die "not written, run undo again"
	for m in $back; do [ "$(used $m)" = "$U/$m.ko" ] || die "not written, run undo again"; done
	for m in $out; do [ "$(used $m)" = "$(orig $m)" ] || die "the kernel's own $m is not in use, run undo again"; done
	[ -e "$U/ath10k_core.ko" ] || [ -e "$U/mac80211.ko" ] || rm -f "$HOOK"
	trial_off; for m in $ALL; do C=$(used $m); echo "$m after the next start: $C $(sum "$C")"; done
	echo "UNDONE; works after the next start" ;;
trial-start)
	B=$(cat "$R/proc/sys/kernel/random/boot_id"); read -r n b < "$TRIAL"; [ -z "$B" ] || [ "$b" != "$B" ] || exit 0 # systemd may start this unit again in the same start of the phone
	n=$((n+1)); echo "$n $B" > "$TRIAL"; sync; note "start $n of the trial"
	[ $n -lt 3 ] || { note "two starts came to no decision: going back before the modules load"; note "$("$0" undo 2>&1 | tail -n 1)"; } ;;
trial-watch)
	good=0; none=0; left=; before=; why=
	while [ $none -lt "${TRIAL_LOOKS:-60}" ]; do
		if wifi; then good=$((good+1)); else good=0; none=$((none+1)); why="no Wi-Fi for 5 minutes"; fi
		if [ $good -ge 12 ] && [ -n "$left" ]; then
			now=$(crash) || { why="the kernel's log cannot be read"; break; }
			[ -z "$now" ] || [ "$now" = "$before" ] || { why="the modem crashed when the phone left its access point"; break; }
			P=$("$0" proof 2>&1) || { why=$(echo "$P" | tail -n 1); break; }
			note "Wi-Fi came back after leaving the access point. $(echo "$P" | tail -n 1)"; trial_off; note "TRIAL GOOD, the modules stay"; exit 0
		elif [ $good -ge 12 ] && no_call; then
			if before=$(crash) && leave; then left=1; good=0; none=0; note "left the access point once, no call was on"; [ -z "$before" ] || note "the modem had crashed before that already: $before"
			else none=$((none+1)); why="the phone could not leave its access point, or the kernel's log cannot be read"; fi
		fi
		sleep 5
	done
	note "$why: going back"
	X=$("$0" undo 2>&1) || { note "NOT TAKEN BACK, no restart: $(echo "$X" | tail -n 1)"; exit 1; }
	note "$(echo "$X" | tail -n 1)"; said=; gone=0 # the looks from before leaving say nothing about now
	until no_call; do [ $A != 2 ] || [ -n "$said" ] || { said=1; note "ModemManager does not answer, so a call may be on: the restart waits"; }; sleep 10; done
	note "restarting once"; systemctl reboot ;;
proof)
	for m in $ALL; do
		L=$(od -An -v -tx1 "$S/module/$m/notes/.note.gnu.build-id" 2>/dev/null | tr -d ' \n'); [ -n "$L" ] || die "$m is not loaded"
		I=$(awk -v m=$m '$1==m{print $2}' "$H/build-id"); [ ${#I} = 40 ] || die "no build identity of $m in this folder"
		case $L in *"$I") echo "the new $m runs";; *) echo "PROOF NOT GOOD: another build of $m runs"; exit 1;; esac
	done
	B=$(band 1); echo "$B" | grep -q '^HT20$' || { echo "PROOF NOT GOOD: 2.4 GHz not readable"; exit 1; }
	if echo "$B" | grep -q 'HT20/HT40\|HT40 SGI'; then echo "PROOF NOT GOOD: 2.4 GHz still offers 40 MHz"; exit 1; fi
	[ "$(band 2)" = "$(cat "$BAND")" ] || { echo "PROOF NOT GOOD: 5 GHz changed"; exit 1; }
	echo "PROOF GOOD: 2.4 GHz only 20 MHz, 5 GHz as before" ;;
*) sed -n '4,16s/^# \{0,1\}//p' "$0"; exit 2 ;;
esac
