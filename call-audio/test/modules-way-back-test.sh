#!/bin/sh
# SPDX-FileCopyrightText: Chariox contributors
# SPDX-License-Identifier: GPL-2.0-only
# Test of ../call-audio-modules.sh: install, back and remove, with real modules, modinfo and depmod. It writes below
# /lib/modules, /etc/kernel and /var/lib, so it runs only where these are throwaway:
#   CHARIOX_THROWAWAY_ROOT=1 modules-way-back-test.sh SET     SET: a real build of build-modules.sh (or of a release)
set -eu
[ "${CHARIOX_THROWAWAY_ROOT:-}" = 1 ] || { echo "run it in a throwaway container only (CHARIOX_THROWAWAY_ROOT=1)" >&2; exit 2; }
here=$(cd "$(dirname "$0")/.." && pwd)
SET=$(cd "${1:?usage: modules-way-back-test.sh SET}" && pwd)
REL=$(sed -n 's/^release=//p' "$SET/MANIFEST")
BUILD=$(sed -n 's/^build=//p' "$SET/MANIFEST")
[ ! -e "/lib/modules/$REL" ] || { echo "/lib/modules/$REL is already there: not a throwaway place" >&2; exit 2; }
work=$(mktemp -d)
failed=0
is() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: '$2', wanted '$3'"; failed=1; fi; }

# The phone's kernel name, and a stock set: the same modules at their stock places.
mkdir "$work/bin"
printf '%s\n' '#!/bin/sh' "case \"\$1\" in -r) echo '$REL';; -v) echo '$BUILD';; *) exit 1;; esac" > "$work/bin/uname"
chmod +x "$work/bin/uname"
PATH=$work/bin:$PATH
S=/lib/modules/$REL/kernel/sound/soc
mkdir -p "$S/qcom/qdsp6" "$S/codecs" /etc/kernel/postinst.d /var/lib
cp "$SET"/snd-q6dsp-common.ko "$SET"/q6*.ko "$S/qcom/qdsp6/"
cp "$SET/snd-soc-sdm845.ko" "$S/qcom/"; cp "$SET/snd-soc-wcd934x.ko" "$S/codecs/"
for n in one two three; do
	cp -r "$SET" "$work/$n"
	sed -i "s/^patches=.*/patches=$n/" "$work/$n/MANIFEST"
	(cd "$work/$n" && sha256sum -- *.ko MANIFEST > SHA256SUMS)
done
U=/lib/modules/$REL/updates/chariox-call-audio
tool() { sh "$here/call-audio-modules.sh" "$@" > "$work/log" 2>&1; }
now() { sed -n 's/^patches=//p' "$U/MANIFEST" 2>/dev/null || true; }
loads() { modinfo -k "$REL" -F filename q6adm; }

if tool back; then r=accepted; else r=refused; fi
is "back without an earlier set is refused" "$r/$(now)" "refused/"
tool install "$work/one"; is "the first set is in place" "$(now)" one
is "and the kernel's tools find it" "$(loads)" "$U/q6adm.ko"
tool install "$work/two"; is "the second set replaces it" "$(now)" two
is "each module is found once" "$(grep -c 'q6adm.ko:' "/lib/modules/$REL/modules.dep")" 1
tool install "$work/two"; is "the same set again changes nothing" "$(sed -n 's/^patches=//p' /var/lib/chariox-call-audio/before/MANIFEST)" one
tool back; is "back brings the first set" "$(now)" one
tool back; is "back again brings the second" "$(now)" two
cp -r "$work/three" "$work/damaged"; echo x >> "$work/damaged/q6adm.ko"
if tool install "$work/damaged"; then r=accepted; else r=refused; fi
is "a damaged set is refused and nothing changes" "$r/$(now)" refused/two
if tool install "$work/nowhere"; then r=accepted; else r=refused; fi
is "a folder that is not there is refused" "$r/$(now)" refused/two
echo x >> /var/lib/chariox-call-audio/before/q6adm.ko
if tool back; then r=accepted; else r=refused; fi
is "a damaged earlier set is refused and nothing changes" "$r/$(now)" refused/two
tool remove; is "remove leaves the stock modules" "$(loads)" "$S/qcom/qdsp6/q6adm.ko"
is "and no guard" "$(ls /etc/kernel/postinst.d)" ""
rm -rf "${work:?}"
[ "$failed" = 0 ] && echo "PASS" || { echo "FAILED"; exit 1; }
