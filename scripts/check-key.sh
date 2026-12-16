#!/usr/bin/env bash
#
# Checks the published key before it reaches users: that it is a public key alone, of the shape
# architecture/signing-key.md describes, and that the fingerprints given beside it are its own.
#
# Usage: scripts/check-key.sh [<directory>]
#
# The directory is laid out as this repository is, which is the default.  Needs gpg.

set -euo pipefail

root="${1:-$(cd "$(dirname "$0")/.." && pwd)}"
key="$root/site/l337-rpm.asc"
# Users remove an old copy by this name, so a replacement has to carry it too.
readonly NAME="L337.org RPM signing key"
documents=(README.md site/index.html architecture/signing-key.md)

fail() {
  echo "::error::check-key: $*" >&2
  exit 1
}

[ -f "$key" ] || fail "$key does not exist"
# First, and before gpg reads it: a secret key here would already be public once merged.
if grep -q 'PRIVATE KEY' "$key"; then
  fail "$key holds a SECRET key; do not push it, and if it has been pushed, treat the key as leaked"
fi

GNUPGHOME="$(mktemp -d)"
export GNUPGHOME
# Left for the system to clear: it is small, and holds nothing secret.
trap 'gpgconf --kill all >/dev/null 2>&1 || true' EXIT
chmod 700 "$GNUPGHOME"

listing="$(gpg --batch --with-colons --show-keys "$key" 2>"$GNUPGHOME/log")" ||
  fail "gpg cannot read $key; it said: $(tr '\n' ' ' <"$GNUPGHOME/log")"
# An armoured secret key would be caught above, and any other form of one here.
if grep -qE '^(sec|ssb):' <<<"$listing"; then
  fail "$key holds a SECRET key; do not push it, and if it has been pushed, treat the key as leaked"
fi

[ "$(grep -c '^pub:' <<<"$listing")" = 1 ] || fail "$key must hold exactly one key"
fingerprint="$(awk -F: '$1 == "fpr" { print $10; exit }' <<<"$listing")"

name="$(awk -F: '$1 == "uid" { print $10 }' <<<"$listing" | paste -sd ',' -)"
[ "$name" = "$NAME" ] || fail "$fingerprint is named '$name', not '$NAME'"

# Fields of a record: 2 validity, r for revoked; 3 size; 4 algorithm, 1 for RSA; 7 expiry, empty
# for none; 12 what it may do, in lower case for the key itself.
IFS=: read -r _ validity size algorithm _ _ expiry _ _ _ _ uses _ <<<"$(grep '^pub:' <<<"$listing")"
[ "$validity" != r ] || fail "$fingerprint is revoked"
[ -z "$expiry" ] || fail "$fingerprint expires, which would break every user's installs on that date"
[[ "$uses" != *s* ]] || fail "$fingerprint can sign by itself, but only its subkeys should"

[ "$algorithm:$size" = 1:4096 ] || fail "$fingerprint is not RSA 4096"

signers="$(awk -F: '$1 == "sub" && $2 != "r" && $12 ~ /s/ { print $4 ":" $3 ":" $7 }' <<<"$listing")"
[ "$(grep -c . <<<"$signers")" = 1 ] ||
  fail "$fingerprint must have exactly one signing subkey that is not revoked"
[ "${signers##*:}" = "" ] || fail "$fingerprint's signing subkey expires, which would break every user's installs on that date"
[ "$signers" = 1:4096: ] || fail "$fingerprint's signing subkey is not RSA 4096"

for document in "${documents[@]}"; do
  # Every fingerprint in the file, so one left behind when the key is replaced is found.
  given="$(grep -oE '\b[0-9A-F]{40}\b' "$root/$document" | sort -u | paste -sd ' ' - || true)"
  [ "$given" = "$fingerprint" ] ||
    fail "$document gives the fingerprint ${given:-of no key}, but the key's is $fingerprint"
done

echo "check-key: $fingerprint is the public key documented, of the right shape"
