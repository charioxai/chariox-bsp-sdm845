#!/bin/bash
# SPDX-FileCopyrightText: Chariox contributors
# SPDX-License-Identifier: GPL-2.0-only
# Tries wifi-module.sh in a made-up root, without a phone. About 2 minutes.
#   wifi-module-test.sh NEW BEFORE STOCK
# NEW     folder from build-module.sh
# BEFORE  the ath10k_core.ko named in ../replaces
# STOCK   folder with the kernel's own ath10k_core, ath10k_snoc, ath, cfg80211, mac80211, libarc4 and rfkill (.ko)
set -u
NEW=$(readlink -f "$1"); BEFORE=$(readlink -f "$2"); STOCK=$(readlink -f "$3"); K=6.12-sdm845; n=0; bad=0
D=$(mktemp -d); trap 'rm -r "$D"' EXIT; R=$D/r; L=$R/lib/modules/$K; U=$L/updates; V=$R/var/lib/chariox-wifi-driver; HOOK=$R/etc/kernel/postinst.d/00-chariox-wifi-driver
t() { local want=$1 out; shift; out=$("$@" 2>&1); n=$((n+1)); if grep -q -- "$want" <<< "$out"; then [ -n "${QUIET:-}" ] || echo "ok   $n $want"; else bad=$((bad+1)); echo "FAIL $n wanted '$want', got: $out"; fi; }
same() { cmp -s "$1" "$2" && echo same || echo other; }
used() { modinfo -b "$R/" -k $K -F filename "$1"; }
iwtext() { printf 'Wiphy phy0\n\tBand 1:\n\t\tCapabilities: %s\n\t\t\tHT20%s\n\t\tFrequencies:\n\tBand 2:\n\t\tCapabilities: 0x19ef\n\t\t\t%s\n\t\tVHT Capabilities (0x339071b2):\n' "$1" "$2" "$3" > "$D/iw.txt"; }
mkdir "$D/bin" "$D/cut"; p() { cat > "$D/bin/$1"; chmod +x "$D/bin/$1"; }
p iw <<< "#!/bin/sh
if [ \"\$1\" = dev ] && [ -s $D/later ]; then sed -i 1d $D/later; elif [ \"\$1\" = dev ]; then cat $D/link; else cat $D/iw.txt; fi"
p ip <<< "#!/bin/sh
cat $D/addr"
p systemctl <<< "#!/bin/sh
echo \"\$*\" >> $D/systemctl.log"
p mmcli <<< "#!/bin/sh
[ \"\$1\" != -L ] || { cat $D/modems; exit 0; }
echo '    /org/freedesktop/ModemManager1/Modem/0 [x] y' > $D/modems
[ -s $D/calls ] || { echo 'No calls were found'; exit 0; }
c=\$(head -n 1 $D/calls); sed -i 1d $D/calls; [ \"\$c\" != fails ] || exit 1; [ \"\$c\" != nomodem ] || { echo 'No modems were found' > $D/modems; exit 1; }; echo \"\$c\""
p nmcli <<< "#!/bin/sh
# join again: at once, later (by itself, after the command failed), never, or refused (it never left)
echo \"\$*\" >> $D/nmcli.log; case \"\$*\" in *' show '*) echo home-uuid; exit;; esac
[ ! -s $D/on-return ] || cp $D/on-return $D/dmesg
case \$(cat $D/join) in later) seq 5 > $D/later; exit 4;; never) : > $D/link; exit 4;; refused) exit 4;; esac"
p dmesg <<< "#!/bin/sh
cat $D/dmesg"
p lsinitramfs <<< "#!/bin/sh
cat $D/initrd"
p sleep <<< "#!/bin/sh
exit 0"
export PATH="$D/bin:$PATH"; iwtext 0x19ad "" HT20/HT40; : > "$D/link"; : > "$D/addr"; : > "$D/calls"; : > "$D/dmesg"; : > "$D/on-return"; : > "$D/join"; : > "$D/later"; : > "$D/modems"
bands() { iw phy | awk '/Band 2/{b=1} b && /Capabilities|HT20/{sub(/^[ \t]+/,""); print}'; }
OTHERS="chariox_modem_guard.ko chariox-call-audio/q6adm.ko"
boot() { mkdir -p "$R/proc/sys/kernel/random"; echo "$1" > "$R/proc/sys/kernel/random/boot_id"; }
new() { # a phone with the kernel's own Wi-Fi, and other modules of ours in updates
	rm -rf "$R"; mkdir -p "$R/usr/lib"; [ -n "${PLAIN:-}" ] || ln -s usr/lib "$R/lib"; A=$L/kernel/drivers/net/wireless/ath; mkdir -p "$A/ath10k" "$L/kernel/net/mac80211" "$R/boot"
	cp "$STOCK"/ath10k_{core,snoc}.ko "$A/ath10k/"; cp "$STOCK/ath.ko" "$A/"; cp "$STOCK/mac80211.ko" "$L/kernel/net/mac80211/"; cp "$STOCK"/{cfg80211,libarc4,rfkill}.ko "$L/kernel/net/"; touch "$L"/modules.{order,builtin,builtin.modinfo}
	[ -n "${PLAIN:-}" ] || { mkdir -p "$U/chariox-call-audio"; for o in $OTHERS; do cp "$STOCK/rfkill.ko" "$U/$o"; done; }; boot first; depmod -b "$R/" $K; }
phone() { new; mkdir -p "$V"; cp "$BEFORE" "$U/ath10k_core.ko"; bands > "$V/5ghz-before"; depmod -b "$R/" $K; }  # as the phone is today
W="env SYS=$D/sys ROOT=$R $NEW/wifi-module.sh"; BACK="env SYS=$D/sys ROOT=$R $V/kit/wifi-module.sh"
state() { # what the next start loads, and whether everything else is as it was
	local m f k o; for m in mac80211 ath10k_core; do f=$(used $m) && [ -e "$f" ] || { echo "$m MISSING"; continue; }; k=other; cmp -s "$f" "$NEW/$m.ko" && k=new; case $f in */kernel/*) k=stock;; esac; cmp -s "$f" "$BEFORE" && k=before; echo "$m $k"; done
	[ -n "${PLAIN:-}" ] || for o in $OTHERS; do cmp -s "$STOCK/rfkill.ko" "$U/$o" && case $(used "$(basename "$o" .ko)") in */updates/"$o") ;; *) echo "$o NOT IN USE";; esac || echo "$o CHANGED"; done; }
is() { local want="mac80211 $1 ath10k_core $2 "; t "^$want$" eval 'state | tr "\n" " "; echo'; }
units() { find "$R/etc/systemd" -name 'chariox-wifi-trial*' 2>/dev/null | wc -l; }

echo "== from today's driver, and the way back without the folder it came from"
phone; is stock before; t "CHECK GOOD" $W check; is stock before; t "^0$" units; t "all .* symbol checksums fit" $W check
t "INSTALLED; works.*kit/wifi-module.sh undo" $W install; is new new; t "^4$" units; t "ALREADY INSTALLED" $W install
t "UNDONE; works" $BACK undo; is stock before; t "^0$" units; t "No such file" ls "$V/trial"; t "00-chariox-wifi-driver" ls "$HOOK"; t "NOTHING TO UNDO" $BACK undo
t "INSTALLED; works" $BACK install; is new new; t "UNDONE" $BACK undo; is stock before
echo "== a phone with the kernel's own modules"
new; is stock stock; t "INSTALLED; works" $W install; is new new; t "UNDONE" $BACK undo; is stock stock; t "No such file" ls "$HOOK"; t "NOTHING TO UNDO" $BACK undo
new; for f in $(find "$L/kernel" -name '*.ko'); do xz -q "$f"; done; depmod -b "$R/" $K; t "INSTALLED; works" $W install; is new new; t "UNDONE" $BACK undo; is stock stock
PLAIN=1; new; t "INSTALLED; works" $W install; is new new; t "UNDONE" $BACK undo; is stock stock; PLAIN=
echo "== other modules in updates come and go in between"
phone; rm -r "$U/chariox-call-audio"; depmod -b "$R/" $K; t "INSTALLED; works" $W install; mkdir "$U/chariox-call-audio"; cp "$STOCK/rfkill.ko" "$U/chariox-call-audio/q6adm.ko"; depmod -b "$R/" $K; is new new; t "UNDONE" $BACK undo; is stock before
phone; t "INSTALLED; works" $W install; rm -r "$U/chariox-call-audio"; depmod -b "$R/" $K; t "UNDONE" $BACK undo; t "No such file" ls "$U/chariox-call-audio"; t "mac80211 stock" state; t "ath10k_core before" state
echo "== damage and unknown builds: nothing is changed"
phone; t "INSTALLED; works" $W install; echo x >> "$V/before/ath10k_core.ko"; t "kept module is damaged; nothing was changed" $BACK undo; is new new
for m in mac80211 ath10k_core; do phone; t "INSTALLED; works" $W install; echo x >> "$U/$m.ko"; t "$m.ko was changed by somebody" $BACK undo; t "does not know" $W install; done
phone; t "INSTALLED; works" $W install; rm "$U"/{mac80211,ath10k_core}.ko; depmod -b "$R/" $K; t "UNDONE" $BACK undo; is stock before
phone; echo x >> "$U/ath10k_core.ko"; t "does not know" $W install; t "No such file" ls "$V/kit"
phone; cp "$STOCK/mac80211.ko" "$U/"; echo x >> "$U/mac80211.ko"; depmod -b "$R/" $K; t "mac80211.ko is a build this one does not know" $W install
cp -r "$NEW" "$D/damaged"; echo >> "$D/damaged/replaces"; phone; t "not as built" env ROOT="$R" "$D/damaged/wifi-module.sh" install; is stock before
for f in ath10k/ath10k_core.ko:ieee80211_alloc_hw_nm ../../../../net/mac80211/mac80211.ko:cfg80211_rx_mgmt_ext; do phone; python3 - "$A/${f%:*}" "${f#*:}" <<'P'
import sys
p = sys.argv[1]; b = bytearray(open(p, "rb").read()); i = b.find(sys.argv[2].encode() + b"\0"); assert i > 0; b[i - 8] ^= 1; open(p, "wb").write(b)
P
t "does not fit this kernel.*${f#*:}" $W install; is stock before; done
echo "== a power cut at every step of install and undo: the next start always has both modules, and the same command again ends well"
cut() { # cut WORD N COMMAND: the machine stops at the N-th use of the program WORD; false when it is not used so often
	local w=$1 c=$2 real; shift 2; real=$(command -v "$w"); rm -f "$D/cut"/*; : > "$D/cut.n"
	printf '#!/bin/sh\necho >> %s; [ $(wc -l < %s) != %s ] || kill -9 0\nexec %s "$@"\n' "$D/cut.n" "$D/cut.n" "$c" "$real" > "$D/cut/$w"; chmod +x "$D/cut/$w"
	PATH="$D/cut:$PATH" setsid -w "$@" > /dev/null 2>&1; rm -f "$D/cut/$w"; [ "$(wc -l < "$D/cut.n")" -ge "$c" ]; }
QUIET=1; c0=0
for from in phone new; do [ $from = phone ] && a=before || a=stock
	for w in cp mv rm sync depmod ln mkdir; do
		i=1; while $from; cut $w $i $W install; do c0=$((c0+1)); e=$bad; t "^2$" eval 'state | grep -cE " (new|before|stock)$"'; if [ $((i%2)) = 1 ]; then t "INSTALLED" $W install; is new new; fi; $W undo > "$D/u" 2>&1; is stock $a; [ $bad = $e ] || echo "     install from $from, $w $i"; i=$((i+1)); done
		i=1; while $from; $W install > /dev/null; cut $w $i $BACK undo; do c0=$((c0+1)); e=$bad; t "^2$" eval 'state | grep -cE " (new|before|stock)$"'; t "UNDONE\|NOTHING TO UNDO" $BACK undo; is stock $a; [ $bad = $e ] || echo "     undo to $from, $w $i"; i=$((i+1)); done
	done; done; QUIET=; echo "cuts tried: $c0"; t "^[1-9][0-9]" echo $c0
echo "== the kernel package is updated"
phone; t "INSTALLED; works" $W install; t "^$" sh "$HOOK" 6.13-sdm845 /boot/x; is new new; t "took the Wi-Fi modules out" sh "$HOOK" $K /boot/x; is stock stock; t "^$" sh "$HOOK" $K /boot/x; t "NOTHING TO UNDO" $BACK undo; is stock stock; t "^0$" units
phone; t "INSTALLED; works" $W install; t "UNDONE" $BACK undo; t "took the Wi-Fi modules out" sh "$HOOK" $K /boot/x; is stock stock
new; t "INSTALLED; works" $W install; rm -f "$HOOK"; t "ALREADY INSTALLED" $W install; t "00-chariox-wifi-driver" ls "$HOOK"
echo "== proof: the loaded build of both"
runs() { local x; for x in "mac80211 $1" "ath10k_core $2"; do set -- $x; mkdir -p "$D/sys/module/$1/notes"; { printf '\4\0\0\0\24\0\0\0\3\0\0\0GNU\0'; printf "$(sed 's/../\\x&/g' <<< "$2")"; } > "$D/sys/module/$1/notes/.note.gnu.build-id"; done; }
id() { awk -v m="$1" '$1==m{print $2}' "$NEW/build-id"; }; Z=0123456789012345678901234567890123456789
phone; t "INSTALLED; works" $W install; t "not loaded" $W proof; runs $Z "$(id ath10k_core)"; t "another build of mac80211 runs" $W proof; runs "$(id mac80211)" $Z; t "another build of ath10k_core runs" $W proof
runs "$(id mac80211)" "$(id ath10k_core)"; t "PROOF GOOD" $W proof; iwtext 0x19ad "" HT20; t "5 GHz changed" $W proof; iwtext 0x19ef /HT40 HT20/HT40; t "NOT GOOD" $W proof; iwtext 0x19ad "" HT20/HT40
echo "== the early start image"
phone; echo x > "$R/boot/initrd.img-$K"; : > "$D/initrd"; t "early start image could not be read" $W install; echo usr/lib/modules/x/mac80211.ko > "$D/initrd"; t "mac80211 is in the early start image" $W install; echo usr/lib/x.ko > "$D/initrd"; t "INSTALLED; works" $W install
echo "== the trial start"
trial() { phone; $W install > /dev/null; $BACK trial-start > /dev/null; rm -f "$D/systemctl.log" "$D/nmcli.log"; echo "Connected to X" > "$D/link"; echo "    inet x" > "$D/addr"; : > "$D/dmesg"; : > "$D/on-return"; : > "$D/join"; : > "$D/later"; printf "$1" > "$D/calls"; }
stays() { is new new; t "^0$" units; t "No such file" ls "$D/systemctl.log"; }
goes() { is stock before; t "^0$" units; t "^reboot$" cat "$D/systemctl.log"; t "^0$" sh -c "wc -l < $D/calls"; }
ON='    /org/freedesktop/ModemManager1/Call/1 incoming (active)\n'
trial ""; t "TRIAL GOOD" $BACK trial-watch; stays; t "PROOF GOOD" cat "$V/trial.log"; t "^-g GENERAL.CON-UUID device show wlan0 -w 60 connection up uuid home-uuid ifname wlan0 $" eval 'tr "\n" " " < "$D/nmcli.log"'
trial "fails\n$ON$ON"; t "TRIAL GOOD" $BACK trial-watch; stays; t "^0$" sh -c "wc -l < $D/calls"; t "^2$" sh -c "wc -l < $D/nmcli.log"
trial "/Call/1 incoming (terminated)\n"; t "TRIAL GOOD" $BACK trial-watch; stays
trial "$(printf '/Call/1 outgoing (unknown)\\n%.0s' 1 2 3)"; t "TRIAL GOOD" $BACK trial-watch; stays; t "^0$" sh -c "wc -l < $D/calls"
trial ""; echo later > "$D/join"; t "TRIAL GOOD" $BACK trial-watch; stays; t "^2$" sh -c "wc -l < $D/nmcli.log"
trial ""; echo never > "$D/join"; t "no Wi-Fi for 5 minutes: going back" $BACK trial-watch; goes
trial ""; echo refused > "$D/join"; t "could not leave its access point.*going back" $BACK trial-watch; goes
CR="remoteproc remoteproc2: crash detected in 4080000.remoteproc: type fatal error"
trial ""; echo "[   12.1] $CR" > "$D/dmesg"; t "TRIAL GOOD" $BACK trial-watch; stays; t "crashed before that already: .*12.1" cat "$V/trial.log"
trial ""; echo "[   12.1] $CR" > "$D/dmesg"; echo "[   99.2] $CR" > "$D/on-return"; t "the modem crashed when the phone left" $BACK trial-watch; goes  # the old line has left the log
trial ""; echo "[   99.2] $CR" > "$D/on-return"; t "the modem crashed when the phone left" $BACK trial-watch; goes
trial ""; iwtext 0x19ef /HT40 HT20/HT40; t "NOT GOOD.*going back" $BACK trial-watch; goes; iwtext 0x19ad "" HT20/HT40
trial "fails\n$ON${ON}fails\n"; : > "$D/addr"; t "restarting once" $BACK trial-watch; t "no Wi-Fi for 5 minutes: going back" cat "$V/trial.log"; goes; t "No such file" ls "$D/nmcli.log"
echo "== the modem is gone, or ModemManager does not answer"
trial "$(printf 'nomodem\\n%.0s' $(seq 12))"; : > "$D/addr"; t "restarting once" $BACK trial-watch; goes; t "^0$" grep -c "does not answer" "$V/trial.log"
trial "$(printf 'nomodem\\n%.0s' $(seq 11))$ON"; : > "$D/addr"; t "restarting once" $BACK trial-watch; goes  # 11 looks are not enough: a call that shows up then is waited for
trial "$(printf 'nomodem\\n%.0s' $(seq 13))$ON$ON"; echo "[   99.2] $CR" > "$D/on-return"; t "the modem crashed when the phone left" $BACK trial-watch; goes  # the 12 looks before leaving do not count for the restart
trial "$(printf 'fails\\n%.0s' $(seq 40))"; : > "$D/addr"; t "restarting once" $BACK trial-watch; goes; t "^1$" grep -c "does not answer" "$V/trial.log"
trial ""; : > "$D/addr"; echo x >> "$V/before/ath10k_core.ko"; t "NOT TAKEN BACK, no restart" $BACK trial-watch; is new new; t "No such file" ls "$D/systemctl.log"
phone; boot a; t "INSTALLED; works" $W install; t "start 1" $BACK trial-start; $BACK trial-start; $BACK trial-start; is new new; t "^1$" grep -c "start [0-9]" "$V/trial.log"  # systemd started the unit three times in one start of the phone
boot b; t "start 2" $BACK trial-start; $BACK trial-start; is new new; t "^2$" grep -c "start [0-9]" "$V/trial.log"; boot c; t "going back before the modules load" $BACK trial-start; is stock before; t "^0$" units
echo "$((n-bad))/$n PASS"; [ $bad = 0 ]
