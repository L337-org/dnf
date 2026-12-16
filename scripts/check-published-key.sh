#!/usr/bin/env bash
#
# Checks that the key's address serves exactly the key this repository holds.
#
# Usage: scripts/check-published-key.sh
#
# It waits up to five minutes for a match, because just after a publish the address can still
# serve the copy before it.  Needs curl.

set -euo pipefail

readonly URL=https://dnf.l337.org/l337-rpm.asc
readonly ATTEMPTS=11 WAIT=30
key="$(cd "$(dirname "$0")/.." && pwd)/site/l337-rpm.asc"
served="$(mktemp)"
trap 'rm -- "$served"' EXIT

for ((attempt = 1; attempt <= ATTEMPTS; attempt++)); do
  # https alone, redirects included, so the key is never taken from an unprotected connection.
  if said="$(curl -fSL --no-progress-meter --max-time 30 --proto '=https' --proto-redir '=https' \
    "$URL" -o "$served" 2>&1)"; then
    if cmp -s "$served" "$key"; then
      echo "check-published-key: $URL serves this repository's key"
      exit 0
    fi
    said="it serves a different file, $(wc -c <"$served" | tr -d ' ') bytes long"
  fi
  echo "attempt $attempt of $ATTEMPTS: $said"
  ((attempt == ATTEMPTS)) || sleep "$WAIT"
done
echo "::error::check-published-key: $URL does not serve this repository's key: $said" >&2
exit 1
