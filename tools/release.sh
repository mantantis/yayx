#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Mausmann. Additional terms (GPLv3 section 7) apply, see NOTICE.md.
#
# Builds what a release consists of, for every x86-64 processor and not just the one at hand:
# the packed program, its checksum and the notes from the changelog.
#
# Usage: tools/release.sh <new directory> [tag]
# With a tag it has to be the one that belongs to the version, and the changelog has to know it.
set -eu
[ $# -ge 1 ] || { echo "usage: $0 <new directory> [tag]" >&2; exit 2; }
mkdir -- "$1"
out=$(cd -- "$1" && pwd)
tag=${2:-}
cd -- "$(dirname -- "$0")/.."

zig build -Dtarget=x86_64-linux-gnu.2.38 -Dcpu=baseline --prefix "$out/build"
version=$("$out/build/bin/yayx" --yayx-version | cut -d ' ' -f 2)
grep -qF ".version = \"$version\"" build.zig.zon || { echo "build.zig.zon does not say $version" >&2; exit 1; }
if [ -n "$tag" ] && [ "$tag" != "v$version" ]; then
    echo "the tag $tag does not belong to version $version" >&2
    exit 1
fi

# everything below the headline of this version, up to the next one
awk -v v="[$version]" '/^## /{on = ($2 == v); next} on' CHANGELOG.md > "$out/notes.md"
if [ -n "$tag" ] && ! grep -q '[^[:space:]]' "$out/notes.md"; then
    echo "CHANGELOG.md has nothing about $version" >&2
    exit 1
fi

name=yayx-$version-x86_64-linux
mkdir "$out/$name"
strip -o "$out/$name/yayx" "$out/build/bin/yayx"
cp LICENSE NOTICE.md README.md CHANGELOG.md "$out/$name/"
chmod 755 "$out/$name/yayx"
# the same commit and the same Zig give the same archive, whoever packs it and when
tar -C "$out" --sort=name --owner=0 --group=0 --numeric-owner --mode=u=rwX,go=rX \
    --mtime="@$(git log -1 --format=%ct)" -cf - "$name" | gzip -9n > "$out/$name.tar.gz"
cd "$out"
sha256sum "$name.tar.gz" > SHA256SUMS
cat SHA256SUMS
