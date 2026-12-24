#!/bin/sh
# SPDX-FileCopyrightText: Chariox contributors
# SPDX-License-Identifier: GPL-2.0-only
# The kernel tree of build-modules.sh: the Debian source of one tag plus patches/0002 and later of this directory.
#
#   kernel-tree.sh TREE TAG REPO
#
# TREE stays between builds. When the patches are not the ones it was made with (one is new, changed or gone), the
# branch starts again from the Debian source and gets the patches of now; a build never leaves one out silently.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
TREE=${1:?usage: kernel-tree.sh TREE TAG REPO}
TAG=${2:?usage: kernel-tree.sh TREE TAG REPO}
REPO=${3:?usage: kernel-tree.sh TREE TAG REPO}
BRANCH=chariox/call-audio
DEBIAN="Apply debian/patches series of $TAG"

die() { echo "kernel-tree: $*" >&2; exit 1; }

mkdir -p "$(dirname "$TREE")"
[ -d "$TREE" ] || git clone --depth 1 --branch "$TAG" "$REPO" "$TREE"
cd "$TREE"
[ "$(git rev-parse --show-toplevel)" = "$(pwd -P)" ] || die "$TREE is not a kernel tree of its own"
git config user.email call-audio@chariox.invalid
git config user.name "Chariox call-audio build"

base=$(git log --format=%H --fixed-strings --grep="$DEBIAN" -1)
if [ -z "$base" ]; then
	git checkout -q -f -B "$BRANCH" "refs/tags/$TAG"
	# The Debian source is upstream plus a quilt series.
	for p in $(grep -v '^#' debian/patches/series); do git apply --index "debian/patches/$p"; done
	git commit -q -m "$DEBIAN"
	base=$(git rev-parse HEAD)
fi

want=$(cd "$HERE/patches" && sha256sum 000[2-9]-*.patch)
have=$(cat .git/chariox-patches 2>/dev/null || true)
[ "$want" != "$have" ] || exit 0
rm -f .git/chariox-patches
git am --abort 2>/dev/null || true
git checkout -q -f -B "$BRANCH" "$base"
git am "$HERE"/patches/000[2-9]-*.patch || die "a patch does not apply to $TAG"
printf '%s\n' "$want" > .git/chariox-patches
