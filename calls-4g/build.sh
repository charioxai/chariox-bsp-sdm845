#!/usr/bin/env bash
# SPDX-FileCopyrightText: Chariox contributors
# SPDX-License-Identifier: GPL-2.0-only
# Build 81voltd with only-ims.patch for the phone (needs docker), or test the same source on this machine.
#   build.sh --out DIR   writes 81voltd, LICENSE, COPYRIGHT, BSP_RELEASE, 81voltd-1.2.0-chariox-source.tar.xz, SHA256SUMS
#   build.sh --test      runs the RED check on unpatched 81voltd and the GREEN check on patched 81voltd
set -euo pipefail
IMAGE=debian:trixie
SOURCE=81voltd_1.2.0.orig.tar.gz
SOURCE_SHA256=3f0b2889d7b503f2fc27f7c976240903dce8ef73ce825db3181dadd2e7ef3f72
SOURCE_BUNDLE=81voltd-1.2.0-chariox-source.tar.xz
FILES=(main.c qvd-connection.c qvd-message.c qvd-modem.c qvd-server.c qmi_imsd.c)
FLAGS=(-include stdbool.h -O2 -g0 -Wall -fstack-protector-strong -D_FORTIFY_SOURCE=3 -fPIE)
LINK=(-pie -Wl,-z,relro,-z,now)
usage() { sed -n '5,6p' "${BASH_SOURCE[0]}" >&2; exit 2; }

packages() {
  export DEBIAN_FRONTEND=noninteractive
  apt-get -qq update >/dev/null
  apt-get -qq install -y --no-install-recommends "$@" >/tmp/apt.log 2>&1 || { tail -n 5 /tmp/apt.log >&2; exit 1; }
}

unpack() { # DIR
  mkdir -p "$1"
  tar -xzf "/src/$SOURCE" -C "$1" --strip-components=1
}

in_container_build() {
  dpkg --add-architecture arm64
  packages patch gcc-aarch64-linux-gnu libc6-dev-arm64-cross pkgconf \
    libmm-glib-dev:arm64 libqrtr-dev:arm64 libqmi-glib-dev:arm64
  unpack /b/new; cd /b/new
  patch -s -p1 < /src/only-ims.patch
  export PKG_CONFIG_LIBDIR=/usr/lib/aarch64-linux-gnu/pkgconfig:/usr/share/pkgconfig
  read -ra libs < <(pkg-config --cflags --libs mm-glib qmi-glib qrtr)
  aarch64-linux-gnu-gcc "${FLAGS[@]}" -ffile-prefix-map="$PWD=." -o 81voltd "${FILES[@]}" "${libs[@]}" "${LINK[@]}"
  aarch64-linux-gnu-strip 81voltd
  aarch64-linux-gnu-readelf -h 81voltd | grep -q AArch64
  install -m 0755 81voltd /out/81voltd
  install -m 0644 LICENSE /out/LICENSE
}

ask() { # PROGRAM APN FAMILY WANTED: one request, then a good one; the program must still run
  local dir pid got again next=waits alive=yes
  dir=$(mktemp -d)
  export FAKE_QRTR=$dir
  LD_PRELOAD=/b/modem.so "/b/$1/81voltd" >"$dir/log" 2>&1 & pid=$!
  for _ in $(seq 60); do [[ -S $dir/server ]] && break; sleep 0.05; done
  got=$(/b/client "$2" "$3") || got="error $?"
  again=$(/b/client ims 6) || again="error $?"
  kill -0 "$pid" 2>/dev/null || alive=no
  kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true
  [[ $2:$3 == ims:6 ]] && next=accepted # the same request again: already there
  if [[ "$got $again $alive" == "$4 $next yes" ]]; then echo "ok   $1 '$2' ipv$3: $got"
  else echo "FAIL $1 '$2' ipv$3: $got, then ims: $again, running: $alive"; cat "$dir/log"; return 1; fi
}

in_container_test() {
  packages gcc patch libc6-dev pkgconf dbus libmm-glib-dev libqrtr-dev libqmi-glib-dev
  local libs name apn failed=0
  read -ra libs < <(pkg-config --cflags --libs mm-glib qmi-glib qrtr)
  for name in plain new; do
    unpack "/b/$name"; cd "/b/$name"
    [[ $name == plain ]] || patch -s -p1 < /src/only-ims.patch
    gcc "${FLAGS[@]}" -o 81voltd "${FILES[@]}" "${libs[@]}" "${LINK[@]}"
  done
  gcc -shared -fPIC -o /b/modem.so /src/test/modem.c
  gcc -I/b/new -o /b/client /src/test/client.c /b/new/qmi_imsd.c -lqrtr
  DBUS_SYSTEM_BUS_ADDRESS=$(dbus-daemon --session --fork --print-address)
  export DBUS_SYSTEM_BUS_ADDRESS
  echo "=== RED check: unpatched 81voltd opens non-ims connections ==="
  for apn in sos internet; do
    if ask plain "$apn" 6 refused >/dev/null 2>&1; then
      echo "FAIL plain '$apn' ipv6: unexpectedly refused before patch"; failed=1
    else
      ask plain "$apn" 6 waits || failed=1
    fi
  done
  echo "=== GREEN check: patched 81voltd allows only ims and refuses everything else ==="
  for apn in ims IMS ims.mnc001.mcc001.gprs; do ask new "$apn" 6 waits || failed=1; done
  ask new ims 4 waits || failed=1
  for apn in sos SOS internet imsx xims im '' ims. ims.sos ims.emergency ims.sos.mnc001.mcc001.gprs ims.emergency.mnc001.mcc001.gprs ims.e911 ims.e112 ims.foo ims.mnc01.mcc001.gprs ims.mnc001.mcc001.gprs.extra; do ask new "$apn" 6 refused || failed=1; done
  ask new sos 4 refused || failed=1
  return "$failed"
}

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
case "${1:-}" in
  --in-container-build) in_container_build; exit ;;
  --in-container-test) in_container_test; exit ;;
  --out|--test) ;;
  *) usage ;;
esac
echo "$SOURCE_SHA256  $here/$SOURCE" | sha256sum --quiet -c
if [[ $1 == --test ]]; then exec docker run --rm -v "$here:/src:ro" "$IMAGE" bash /src/build.sh --in-container-test; fi
out=${2:?}
[[ -z $(git -C "$here" status --porcelain -- .) ]] || { echo "build.sh: uncommitted changes in $here" >&2; exit 1; }
mkdir -p "$out"; out=$(cd -- "$out" && pwd)
docker run --rm -v "$here:/src:ro" -v "$out:/out" "$IMAGE" bash /src/build.sh --in-container-build
install -m 0644 "$here/COPYRIGHT" "$out/COPYRIGHT"
commit=$(git -C "$here" rev-parse HEAD)
epoch=$(git -C "$here" log -1 --format=%ct "$commit")
{
  echo "bsp_commit=$commit"
  echo "source=$SOURCE_BUNDLE (calls-4g/ of this commit: $SOURCE and only-ims.patch, GPL-2.0-or-later)"
} > "$out/BSP_RELEASE"
stage=$(mktemp -d "${TMPDIR:-/tmp}/81voltd-src.XXXXXX")
trap 'rm -rf -- "${stage:?}"' EXIT
mkdir -p "$stage/81voltd-1.2.0-chariox-source"
install -m 0644 "$here/$SOURCE" "$here/only-ims.patch" "$here/COPYRIGHT" "$out/LICENSE" "$out/BSP_RELEASE" \
  "$stage/81voltd-1.2.0-chariox-source/"
install -m 0755 "$here/build.sh" "$stage/81voltd-1.2.0-chariox-source/"
tar --sort=name --mtime="@$epoch" --owner=0 --group=0 --numeric-owner -C "${stage:?}" -cf - "81voltd-1.2.0-chariox-source" \
  | xz -T1 -6 > "$out/$SOURCE_BUNDLE"
(cd "$out" && sha256sum 81voltd LICENSE COPYRIGHT BSP_RELEASE "$SOURCE_BUNDLE" > SHA256SUMS && cat SHA256SUMS)
