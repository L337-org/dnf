#!/usr/bin/env bash
#
# Checks every collected package's signature, then builds the index of each directory.
#
# Usage: scripts/build-site.sh <site directory>
#
# The directory holds l337-rpm.asc, packages/ and testing/, freshly collected and not yet indexed.
# Nothing is indexed unless every package is signed by that key.  The index is left unsigned:
# sign-index.sh signs it, in a job that handles no package.
#
# Needs createrepo_c, zstd, and an rpm that can read the signatures rpm 6 makes.  Ubuntu 24.04's
# cannot, and takes those packages for unsigned.
#
# It deletes nothing: its small temporary directory is left for the system to clear.

set -euo pipefail

site="${1:?usage: build-site.sh <site directory>}"
key="$site/l337-rpm.asc"
# GitHub Pages allows a site 1 GB.
readonly MAX_SITE_MB="${MAX_SITE_MB:-950}"
export LC_ALL=C

fail() {
  echo "::error::build-site: $*" >&2
  exit 1
}

for tool in createrepo_c rpm rpmkeys zstd; do
  command -v "$tool" >/dev/null || fail "$tool is not installed"
done
for needed in "$key" "$site/packages" "$site/testing"; do
  [ -e "$needed" ] || fail "$needed does not exist"
done
for directory in packages testing; do
  [ ! -e "$site/$directory/repodata" ] ||
    fail "$site/$directory/repodata already exists; start from a new site directory"
done

work="$(mktemp -d)"
# A database of its own, so that only this key counts, whatever this system trusts.
mkdir "$work/db"
rpmkeys --dbpath "$work/db" --import "$key" 2>"$work/log" ||
  fail "rpm cannot import $key: $(tr '\n' ' ' <"$work/log")"

shopt -s nullglob
refused=0
for rpm in "$site"/packages/*.rpm "$site"/testing/*.rpm; do
  # The level makes a missing signature an error.  rpm otherwise passes an unsigned package,
  # because its digests match, so the answer is read as well.
  if ! answer="$(rpmkeys --dbpath "$work/db" --define '_pkgverify_level all' --checksig --verbose "$rpm" 2>&1)" ||
    ! grep -qiE 'signature, .*: OK$' <<<"$answer"; then
    echo "::error::build-site: ${rpm#"$site/"} is not signed by the key in l337-rpm.asc; rpm said: $(tr -s '\n ' ' ' <<<"$answer")" >&2
    refused=$((refused + 1))
  fi
done
[ "$refused" = 0 ] || fail "$refused package(s) refused, so nothing is published"

for directory in packages testing; do
  # The index records each file's time, and its own.  Both are taken from when the packages were
  # built, so that the same packages always give the same index, which is how compare-live.sh
  # knows whether there is anything to publish.
  newest=0
  count=0
  for rpm in "$site/$directory"/*.rpm; do
    built="$(rpm -qp --nosignature --qf '%{BUILDTIME}' "$rpm")"
    [[ "$built" =~ ^[0-9]+$ ]] || fail "${rpm#"$site/"} has no build time; rpm said: $built"
    touch -d "@$built" "$rpm"
    if ((built > newest)); then newest="$built"; fi
    count=$((count + 1))
  done
  createrepo_c --quiet --no-database --compress-type zstd --revision "$newest" --set-timestamp-to-revision "$site/$directory" ||
    fail "createrepo_c could not index $directory"
  indexed="$(zstd -dcq "$site/$directory"/repodata/*-primary.xml.zst | sed -n 's/.* packages="\([0-9]*\)".*/\1/p')"
  [ "$indexed" = "$count" ] || fail "$directory holds $count package(s), but its index lists ${indexed:-an unreadable number}"
  echo "build-site: $directory holds $count package(s), all signed by the key"
done

size="$(du -sm "$site" | cut -f1)"
((size <= MAX_SITE_MB)) ||
  fail "the site is $size MB, over the limit of $MAX_SITE_MB; lower keep_last_n or keep_last_n_testing in repos.yaml"
