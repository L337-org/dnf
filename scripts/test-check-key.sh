#!/usr/bin/env bash
#
# Tests check-key.sh: that it passes this repository's key, and refuses each key or document it
# exists to refuse, for the reason expected.  The keys are throwaway ones.  Needs gpg.

set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"
export GNUPGHOME="$work/g"
mkdir -m 700 "$GNUPGHOME"
trap 'gpgconf --kill all >/dev/null 2>&1 || true; rm -rf "$work"' EXIT
failures=0

run_gpg() { gpg --batch --quiet --pinentry-mode loopback --passphrase '' "$@" 2>/dev/null; }

# make_key <name> <main key's use> <main key's expiry>: prints its fingerprint.
make_key() {
  run_gpg --quick-gen-key "$1" ed25519 "$2" "$3"
  gpg --batch --with-colons --list-keys "$1" 2>/dev/null | awk -F: '$1 == "fpr" { print $10; exit }'
}

# lay_out <name> <fingerprint>: a directory like this repository's, documenting that key.
lay_out() {
  mkdir -p "$work/$1/site" "$work/$1/architecture"
  for document in README.md site/index.html architecture/signing-key.md; do
    echo "Fingerprint $2" >"$work/$1/$document"
  done
}

# expect <description> <text its output must hold> <directory>: "passes" expects success.
expect() {
  local out status=0
  out="$("$here/check-key.sh" "$3" 2>&1)" || status=$?
  if [ "$2" = passes ]; then
    [ "$status" = 0 ] && echo "ok: $1" && return
  elif [ "$status" = 1 ] && [[ "$out" == *"$2"* ]]; then
    echo "ok: $1" && return
  fi
  echo "FAILED: $1: exit $status, said: $out" >&2
  failures=$((failures + 1))
}

expect "this repository's own key" passes "$here/.."

good="$(make_key good cert never)"
run_gpg --quick-add-key "$good" ed25519 sign never
lay_out good "$good"
run_gpg --armor --export "$good" >"$work/good/site/l337-rpm.asc"
expect "a key of the right shape" passes "$work/good"

lay_out secret "$good"
run_gpg --armor --export-secret-keys "$good" >"$work/secret/site/l337-rpm.asc"
expect "a secret key" "SECRET key" "$work/secret"

lay_out binary "$good"
run_gpg --export-secret-keys "$good" >"$work/binary/site/l337-rpm.asc"
expect "a secret key that is not armoured" "SECRET key" "$work/binary"

lay_out garbage "$good"
echo "not a key" >"$work/garbage/site/l337-rpm.asc"
expect "a file that is not a key" "gpg cannot read" "$work/garbage"

for document in README.md site/index.html architecture/signing-key.md; do
  cp -R "$work/good" "$work/stale"
  echo "Formerly AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" >>"$work/stale/$document"
  expect "an old fingerprint left in $document" "$document gives the fingerprint" "$work/stale"
  rm -rf "$work/stale"
done

nosub="$(make_key nosub cert never)"
lay_out nosub "$nosub"
run_gpg --armor --export "$nosub" >"$work/nosub/site/l337-rpm.asc"
expect "a key with no signing subkey" "exactly one signing subkey" "$work/nosub"

signs="$(make_key signs sign never)"
run_gpg --quick-add-key "$signs" ed25519 sign never
lay_out signs "$signs"
run_gpg --armor --export "$signs" >"$work/signs/site/l337-rpm.asc"
expect "a main key that signs" "can sign by itself" "$work/signs"

ends="$(make_key ends cert 1y)"
run_gpg --quick-add-key "$ends" ed25519 sign never
lay_out ends "$ends"
run_gpg --armor --export "$ends" >"$work/ends/site/l337-rpm.asc"
expect "a main key that expires" "$ends expires" "$work/ends"

subends="$(make_key subends cert never)"
run_gpg --quick-add-key "$subends" ed25519 sign 1y
lay_out subends "$subends"
run_gpg --armor --export "$subends" >"$work/subends/site/l337-rpm.asc"
expect "a signing subkey that expires" "subkey expires" "$work/subends"

revoked="$(make_key revoked cert never)"
run_gpg --quick-add-key "$revoked" ed25519 sign never
# gpg starts the certificate with a colon, so that it cannot be imported by accident.
sed 's/^:-----/-----/' "$GNUPGHOME/openpgp-revocs.d/$revoked.rev" >"$work/revocation.asc"
run_gpg --import "$work/revocation.asc"
lay_out revoked "$revoked"
run_gpg --armor --export "$revoked" >"$work/revoked/site/l337-rpm.asc"
expect "a revoked key" "$revoked is revoked" "$work/revoked"

[ "$failures" = 0 ] || { echo "$failures failed" >&2; exit 1; }
