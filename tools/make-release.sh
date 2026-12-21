#!/usr/bin/env bash
# SPDX-FileCopyrightText: Chariox contributors
# SPDX-License-Identifier: GPL-2.0-only
# Package one BSP release: the call-audio modules built by call-audio/build-modules.sh for the phone kernel, and
# the complete corresponding source of this repository at the same commit (the GPL-2.0 source offer).
#   tools/make-release.sh --tag TAG --modules DIR --out DIR
# DIR must hold the .ko files, MANIFEST and SHA256SUMS that build-modules.sh wrote. TAG must point at HEAD.
# Writes chariox-bsp-sdm845-TAG-call-audio-modules.tar.xz, chariox-bsp-sdm845-TAG-source.tar.xz and SHA256SUMS.
set -euo pipefail
usage() { echo "usage: make-release.sh --tag TAG --modules DIR --out DIR" >&2; exit 2; }
TAG=; MODULES=; OUT=
while [[ $# -gt 0 ]]; do
  case "$1" in
    --tag) TAG=${2:?}; shift 2 ;;
    --modules) MODULES=${2:?}; shift 2 ;;
    --out) OUT=${2:?}; shift 2 ;;
    *) usage ;;
  esac
done
[[ -n $TAG && -n $MODULES && -n $OUT ]] || usage
repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
[[ -z $(git -C "$repo" status --porcelain --untracked-files=no) ]] || { echo "make-release: tracked changes in $repo" >&2; exit 1; }
head=$(git -C "$repo" rev-parse HEAD)
tagged=$(git -C "$repo" rev-parse --verify --quiet "refs/tags/$TAG^{commit}") || { echo "make-release: no tag $TAG" >&2; exit 1; }
[[ $tagged == "$head" ]] || { echo "make-release: tag $TAG is $tagged, HEAD is $head" >&2; exit 1; }
"$repo/tools/check-licences.sh"
(cd "$MODULES" && sha256sum --quiet -c SHA256SUMS) || { echo "make-release: $MODULES does not match its SHA256SUMS" >&2; exit 1; }
grep -q '^release=' "$MODULES/MANIFEST" || { echo "make-release: $MODULES/MANIFEST names no kernel release" >&2; exit 1; }
mkdir -p "$OUT"
epoch=$(git -C "$repo" log -1 --format=%ct "$head")
name="chariox-bsp-sdm845-$TAG"
stage=$(mktemp -d "${TMPDIR:-/tmp}/bsp-release.XXXXXX")
trap 'rm -rf -- "${stage:?}"' EXIT
mkdir -p "$stage/$name-call-audio-modules"
install -m 0644 "$MODULES"/*.ko "$MODULES/MANIFEST" "$MODULES/SHA256SUMS" "$stage/$name-call-audio-modules/"
{ echo "bsp_tag=$TAG"; echo "bsp_commit=$head"; echo "source=$name-source.tar.xz (GPL-2.0-only, complete corresponding source)"; } \
  > "$stage/$name-call-audio-modules/BSP_RELEASE"
install -m 0644 "$repo/LICENSE" "$stage/$name-call-audio-modules/LICENSE"
tar --sort=name --mtime="@$epoch" --owner=0 --group=0 --numeric-owner -C "${stage:?}" -cf - "$name-call-audio-modules" \
  | xz -T1 -6 > "$OUT/$name-call-audio-modules.tar.xz"
git -C "$repo" archive --format=tar --prefix="$name-source/" "$head" | xz -T1 -6 > "$OUT/$name-source.tar.xz"
(cd "$OUT" && sha256sum "$name-call-audio-modules.tar.xz" "$name-source.tar.xz" > "$name.SHA256SUMS" && cat "$name.SHA256SUMS")
