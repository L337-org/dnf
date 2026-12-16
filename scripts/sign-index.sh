#!/usr/bin/env bash
#
# Signs the index of each directory, and checks each signature against the published key.
#
# Usage: RPM_GPG_PRIVATE_KEY=... scripts/sign-index.sh <directory> <public key>
#
# The directory holds packages/repodata/repomd.xml and the same under testing/, and each gets a
# repomd.xml.asc beside it.  The key is the base64 of an export of the signing subkey alone, as
# architecture/signing-key.md makes it.  Needs gpg.

set -euo pipefail

index="${1:?usage: sign-index.sh <directory> <public key>}"
public="${2:?usage: sign-index.sh <directory> <public key>}"
secret="${RPM_GPG_PRIVATE_KEY:-}"
unset RPM_GPG_PRIVATE_KEY

fail() {
  echo "::error::sign-index: $*" >&2
  exit 1
}

[ -n "$secret" ] || fail "RPM_GPG_PRIVATE_KEY is empty; it must be a secret of the rpm-signing environment, which the job must declare"
[ -f "$public" ] || fail "$public does not exist"

work="$(mktemp -d)"
signer="$work/signer"
user="$work/user"
mkdir -m 700 "$signer" "$user"

# However this ends, the secret key does not stay on the disk.  Only the key files gpg made in
# this script's own new directory are deleted, one by one; the rest of it holds nothing secret.
forget_key() {
  GNUPGHOME="$signer" gpgconf --kill all >/dev/null 2>&1 || true
  GNUPGHOME="$user" gpgconf --kill all >/dev/null 2>&1 || true
  local file
  for file in "$signer"/private-keys-v1.d/*.key; do
    [ ! -f "$file" ] || rm -- "$file"
  done
}
trap forget_key EXIT

# gpg's message says what is wrong with a key it refuses, and never quotes the key.
printf '%s' "$secret" | base64 -d 2>"$work/log" | GNUPGHOME="$signer" gpg --batch --import 2>>"$work/log" ||
  fail "the key could not be imported; it must be the base64 of an exported secret subkey: $(tr '\n' ' ' <"$work/log")"
unset secret
# Field 15 of a secret key's record is # when its secret half is absent.
held="$(GNUPGHOME="$signer" gpg --batch --with-colons --list-secret-keys 2>/dev/null | awk -F: '$1 == "sec" { print $15 }')"
[ "$held" = '#' ] ||
  fail "the key must be one signing subkey without the main key's secret half; if it holds that half, treat the main key as leaked"
GNUPGHOME="$user" gpg --batch --import "$public" 2>"$work/log" ||
  fail "gpg cannot import $public: $(tr '\n' ' ' <"$work/log")"

for directory in packages testing; do
  repomd="$index/$directory/repodata/repomd.xml"
  [ -s "$repomd" ] || fail "$repomd does not exist or is empty"
  [ ! -e "$repomd.asc" ] || fail "$repomd.asc already exists; sign a newly built index"
  GNUPGHOME="$signer" gpg --batch --pinentry-mode error --armor --detach-sign --output "$repomd.asc" "$repomd" 2>"$work/log" ||
    fail "signing $directory's index failed: $(tr '\n' ' ' <"$work/log")"
  # Against the key users have, so a subkey that is not in it, or is revoked there, is caught
  # here rather than by their dnf.  gpg exits 0 for a revoked key, so its status is read.
  GNUPGHOME="$user" gpg --batch --status-fd 1 --verify "$repomd.asc" "$repomd" >"$work/status" 2>"$work/log" || true
  grep -q '^\[GNUPG:\] GOODSIG ' "$work/status" ||
    fail "$directory's signature does not verify against $public: $(tr '\n' ' ' <"$work/log")"
  echo "sign-index: $directory's index is signed, and verifies against the published key"
done
