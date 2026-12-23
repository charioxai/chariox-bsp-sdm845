#!/bin/bash
# SPDX-FileCopyrightText: Chariox contributors
# SPDX-License-Identifier: GPL-2.0-only
# Tries wifi-module.sh in a made-up root, without a phone. About 20 s.
#   wifi-module-test.sh NEW BEFORE STOCK
# NEW     folder from build-module.sh
# BEFORE  the ath10k_core.ko named in ../replaces
# STOCK   folder with the kernel's own ath10k_core, ath10k_snoc, ath, cfg80211, mac80211, libarc4 and rfkill (.ko)
set -u
NEW=$(readlink -f "$1"); BEFORE=$(readlink -f "$2"); STOCK=$(readlink -f "$3"); K=6.12-sdm845; M=ath10k_core; n=0; bad=0
D=$(mktemp -d); trap 'rm -r "$D"' EXIT; R=$D/r; L=$R/lib/modules/$K; T=$L/updates/$M.ko; V=$R/var/lib/chariox-wifi-driver
t() { local want=$1 out; shift; out=$("$@" 2>&1); n=$((n+1)); if grep -q -- "$want" <<< "$out"; then echo "ok   $n $want"; else bad=$((bad+1)); echo "FAIL $n wanted '$want', got: $out"; fi; }
new() { rm -rf "$R"; A=$L/kernel/drivers/net/wireless/ath; mkdir -p "$A/ath10k" "$L/kernel/net" "$R/boot"; cp "$STOCK"/ath10k_{core,snoc}.ko "$A/ath10k/"; cp "$STOCK/ath.ko" "$A/"; cp "$STOCK"/{cfg80211,mac80211,libarc4,rfkill}.ko "$L/kernel/net/"; touch "$L"/modules.{order,builtin,builtin.modinfo}; depmod -b "$R/" $K; }
phone() { new; mkdir -p "$L/updates" "$V"; cp "$BEFORE" "$T"; printf 'as before\n' > "$V/5ghz-before"; bands > "$V/5ghz-before"; depmod -b "$R/" $K; }  # as the phone is today
bands() { iw phy | awk '/Band 2/{b=1} b && /Capabilities|HT20/{sub(/^[ \t]+/,""); print}'; }
used() { modinfo -b "$R/" -k $K -F filename $M; }
same() { cmp -s "$1" "$2" && echo same || echo other; }
runs() { local x=$D/sys/module/$M/notes; mkdir -p "$x"; { printf '\4\0\0\0\24\0\0\0\3\0\0\0GNU\0'; printf "$(sed 's/../\\x&/g' <<< "$1")"; } > "$x/.note.gnu.build-id"; }
iwtext() { printf 'Wiphy phy0\n\tBand 1:\n\t\tCapabilities: %s\n\t\t\tHT20%s\n\t\tFrequencies:\n\tBand 2:\n\t\tCapabilities: 0x19ef\n\t\t\t%s\n\t\tVHT Capabilities (0x339071b2):\n' "$1" "$2" "$3" > "$D/iw.txt"; }
mkdir "$D/bin"; printf '#!/bin/sh\ncat %s\n' "$D/iw.txt" > "$D/bin/iw"; chmod +x "$D/bin/iw"; export PATH="$D/bin:$PATH"; iwtext 0x19ad "" HT20/HT40
W="env SYS=$D/sys ROOT=$R $NEW/wifi-module.sh"; BACK="env SYS=$D/sys ROOT=$R $V/kit/wifi-module.sh"

echo "== from today's driver, and the way back without the folder it came from"
phone; t "CHECK GOOD" $W check; t same same "$T" "$BEFORE"; t "all .* symbol checksums fit" $W check
t "INSTALLED; works.*kit/wifi-module.sh undo" $W install; t same same "$T" "$NEW/$M.ko"; t updates/ath10k_core.ko used
t same same "$V/before/$M.ko" "$BEFORE"; t "ALREADY INSTALLED" $W install; t same same "$V/before/$M.ko" "$BEFORE"
t "PUT BACK $(sha256sum < "$BEFORE" | cut -c1-64)" $BACK undo; t same same "$T" "$BEFORE"; t updates/ath10k_core.ko used; t "NOTHING TO UNDO" $BACK undo
t "INSTALLED; works" $BACK install; t same same "$T" "$NEW/$M.ko"; t "PUT BACK" $BACK undo
echo "== damage"
phone; t "INSTALLED; works" $W install; echo x >> "$V/before/$M.ko"; t "kept module is damaged; nothing was changed" $BACK undo; t same same "$T" "$NEW/$M.ko"
phone; t "INSTALLED; works" $W install; echo x >> "$T"; t "changed by somebody" $BACK undo; t "does not know" $W install; t same same "$V/before/$M.ko" "$BEFORE"
phone; t "INSTALLED; works" $W install; rm "$T"; depmod -b "$R/" $K; t "PUT BACK" $BACK undo; t same same "$T" "$BEFORE"
phone; echo x >> "$T"; t "does not know" $W install; t "No such file" ls "$V/kit"
cp -r "$NEW" "$D/damaged"; echo >> "$D/damaged/replaces"; phone; t "not as built" env ROOT="$R" "$D/damaged/wifi-module.sh" install; t same same "$T" "$BEFORE"
phone; python3 - "$A/ath10k/$M.ko" <<'P'
import sys
p = sys.argv[1]; b = bytearray(open(p, "rb").read()); i = b.find(b"ieee80211_alloc_hw_nm\0"); assert i > 0; b[i - 8] ^= 1; open(p, "wb").write(b)
P
t "does not fit this kernel.*ieee80211_alloc_hw_nm" $W install; t same same "$T" "$BEFORE"
echo "== a phone with the kernel's own driver"
new; t "INSTALLED; works" $W install; t updates/ath10k_core.ko used; t "REMOVED" $BACK undo; t kernel/drivers used; t "NOTHING TO UNDO" $BACK undo
new; for f in "$A"/ath10k/*.ko "$A"/*.ko "$L"/kernel/net/*.ko; do xz -q "$f"; done; depmod -b "$R/" $K; t "INSTALLED; works" $W install; t "REMOVED" $BACK undo
echo "== proof"
phone; t "INSTALLED; works" $W install; t "not loaded" $W proof; runs 0123456789012345678901234567890123456789; t "another build runs" $W proof
runs "$(cat "$NEW/build-id")"; t "PROOF GOOD" $W proof; iwtext 0x19ad "" HT20; t "5 GHz changed" $W proof; iwtext 0x19ef /HT40 HT20/HT40; t "NOT GOOD" $W proof
echo "$((n-bad))/$n PASS"; [ $bad = 0 ]
