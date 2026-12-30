#!/usr/bin/env bash
# Copies the package bacnet_mstp (folder mstp/) into a clone of its own repository, bacnet-mstp.blood, from which users
# add it. It is written here and only published there: what changes is that `bacnet` comes from its git repository, at the
# tag of the version here, and that the package has a version of its own. Commits, tags and pushes nothing (docs/publishing.md).
#
# Usage: tests/export_mstp.sh FOLDER VERSION    the clone of bacnet-mstp.blood, its version (such as 0.1.0)
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
fail() {
    echo "export_mstp.sh: $*" >&2
    exit 1
}

[ $# -eq 2 ] || fail "usage: tests/export_mstp.sh FOLDER VERSION"
target=$1
own_version=$2
[[ "$own_version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "$own_version is no version"
[ -d "$target/.git" ] || fail "$target is no git clone"
grep -qs 'name: "bacnet_mstp"' "$target/package.blood" || [ ! -e "$target/package.blood" ] || fail "$target holds another package"

version=$(sed -n 's/^ *version: "\(.*\)"$/\1/p' "$root/mstp/package.blood")
[ -n "$version" ] || fail "mstp/package.blood has no version"
source_line='source: .Path { path: ".." }'
[ "$(grep -cF "$source_line" "$root/mstp/package.blood")" -eq 1 ] || fail "mstp/package.blood does not name bacnet by path once"

# a file that is gone here is gone there
find "$target" -mindepth 1 -maxdepth 1 -type f -name '*.blood' ! -name workspace.blood -delete
cp "$root"/mstp/*.blood "$target/"
{
    echo "// Made by tests/export_mstp.sh of https://github.com/Wobi848/bacnet.blood, where this package is written: change it there."
    grep -v '^//' "$root/mstp/package.blood" \
        | sed "s#source: .Path { path: \"..\" }#source: .Git { url: \"https://github.com/Wobi848/bacnet.blood.git\", tag: \"v$version\" }#; s#^\( *version: \)\".*\"#\1\"$own_version\"#"
} >"$target/package.blood"
echo "ok: bacnet_mstp $own_version, with bacnet $version, is in $target"
