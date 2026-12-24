#!/bin/sh
# SPDX-FileCopyrightText: Chariox contributors
# SPDX-License-Identifier: GPL-2.0-only
# Test of ../kernel-tree.sh with real git and a small source of its own: a kept tree gets a patch that came later.
#   kernel-tree-test.sh        needs git; no phone, no network
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "${work:?}"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
failed=0
is() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: '$2', wanted '$3'"; failed=1; fi; }

# A source with one Debian patch, and three patches of ours.
src=$work/src; tools=$work/tools; tree=$work/w/linux
mkdir -p "$src/debian/patches" "$tools/patches"
cd "$src"
git init -q .
echo upstream > driver.c
printf '%s\n' '--- a/driver.c' '+++ b/driver.c' '@@ -1 +1,2 @@' ' upstream' '+debian' > debian/patches/d.patch
printf '%s\n' '# a comment' d.patch > debian/patches/series
git add -A; git commit -q -m base; git tag t1
git checkout -q -b ours
printf '%s\n' upstream debian > driver.c; git commit -q -a -m debian
for n in 2 3 4; do echo "ours $n" >> driver.c; git commit -q -a -m "ours $n"; done
git format-patch -q --start-number 2 -3 -o "$work/patches"
cp "$here/kernel-tree.sh" "$tools/"
cp "$work"/patches/0002-* "$work"/patches/0003-* "$tools/patches/"
make_tree() { "$tools/kernel-tree.sh" "$tree" t1 "file://$src" > "$work/log" 2>&1; }

make_tree
is "a new tree has the Debian patch and ours" "$(tr '\n' ',' < "$tree/driver.c")" "upstream,debian,ours 2,ours 3,"
head=$(git -C "$tree" rev-parse HEAD); echo built > "$tree/driver.o"
make_tree
is "the same patches change nothing" "$(git -C "$tree" rev-parse HEAD)" "$head"
cp "$work"/patches/0004-* "$tools/patches/"
make_tree
is "a kept tree gets a new patch" "$(tr '\n' ',' < "$tree/driver.c")" "upstream,debian,ours 2,ours 3,ours 4,"
is "what was built before stays" "$(cat "$tree/driver.o")" built
rm "$tree/.git/chariox-patches"; git -C "$tree" reset -q --hard HEAD~1
make_tree
is "a tree of an older build script gets it too" "$(tail -1 "$tree/driver.c")" "ours 4"
rm "$tools"/patches/0004-*
make_tree
is "a patch that is gone is gone from the tree" "$(tail -1 "$tree/driver.c")" "ours 3"
printf '%s\n' broken > "$tools/patches/0004-broken.patch"
if make_tree; then r=accepted; else r=refused; fi
is "a patch that does not apply is refused" "$r" refused
if make_tree; then r=accepted; else r=refused; fi
is "and refused again, not taken for done" "$r" refused
rm "$tools/patches/0004-broken.patch"; cp "$work"/patches/0004-* "$tools/patches/"
make_tree
is "after a refusal the right patches go in" "$(tail -1 "$tree/driver.c")" "ours 4"
[ "$failed" = 0 ] && echo "PASS" || { echo "FAILED"; exit 1; }
