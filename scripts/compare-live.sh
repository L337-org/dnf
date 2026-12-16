#!/usr/bin/env bash
#
# Says whether https://dnf.l337.org/ serves the site in a directory.
#
# Usage: scripts/compare-live.sh [--wait] <site directory>
#
# Exits 0 if it does, 3 if it does not, and 1 if it could not tell.  With --wait it tries for up
# to ten minutes, because just after a publish an address can still serve the copy before it.
#
# It compares every file but the packages and the index files named by their own checksum: each
# repomd.xml lists those by checksum, so when it is the same, so are they.  A file that is served but
# no longer in the site shows as a difference in files.txt, which build-site.sh makes.  Needs curl.

set -euo pipefail

attempts=1
if [ "${1:-}" = --wait ]; then
  attempts=21
  shift
fi
site="${1:?usage: compare-live.sh [--wait] <site directory>}"
readonly URL=https://dnf.l337.org
served="$(mktemp)"
trap 'rm -- "$served"' EXIT

files=()
while IFS= read -r file; do files+=("${file#"$site/"}"); done < <(
  find "$site" -type f ! -name '*.rpm' ! -path '*/repodata/*' | sort
  find "$site" -type f -path '*/repodata/repomd.xml*' | sort
)
if ((${#files[@]} == 0)); then
  echo "::error::compare-live: $site holds no files to compare" >&2
  exit 1
fi

for ((attempt = 1; attempt <= attempts; attempt++)); do
  ((attempt == 1)) || sleep 30
  differs=
  for file in "${files[@]}"; do
    code=3
    if ! status="$(curl -sSL --max-time 30 --retry 2 --proto '=https' --proto-redir '=https' -o "$served" -w '%{http_code}' "$URL/$file")"; then
      differs="$file could not be fetched" code=1
    elif [ "$status" = 404 ]; then
      differs="$file is not there"
    elif [ "$status" != 200 ]; then
      differs="$file was answered with HTTP $status" code=1
    elif ! cmp -s "$served" "$site/$file"; then
      differs="$file is different"
    fi
    [ -z "$differs" ] || break
  done
  if [ -z "$differs" ]; then
    echo "compare-live: $URL serves this site"
    exit 0
  fi
  echo "compare-live: attempt $attempt of $attempts: $differs at $URL"
done
exit "$code"
