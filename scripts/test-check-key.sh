#!/usr/bin/env bash
#
# Tests check-key.sh: that it passes this repository's key, and refuses each key or document it
# exists to refuse, for the reason expected.  The keys are throwaway ones, each in a keyring of
# its own because they share a name.  Needs gpg.

set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
readonly NAME="L337.org RPM signing key"
# Left for the system to clear: its keys are throwaway ones.  Short, because gpg's agent has a socket in each keyring, and a socket's path has a length limit.
work="$(mktemp -d)"
stop_agents() {
  for home in "$work"/k/*; do
    GNUPGHOME="$home" gpgconf --kill all >/dev/null 2>&1 || true
  done
}
trap stop_agents EXIT
mkdir "$work/k"
failures=0

# in_keyring <case> <gpg arguments>: gpg's own error is shown, and ends the tests.
in_keyring() {
  local home="$work/k/$1"
  shift
  GNUPGHOME="$home" gpg --batch --quiet --pinentry-mode loopback --passphrase '' "$@" 2>"$work/log" ||
    { echo "gpg $* failed: $(cat "$work/log")" >&2; exit 1; }
}

# make_key <case> [<main key's use> <its expiry> <type> <name>]: sets fingerprint to the new key's.
make_key() {
  mkdir -m 700 "$work/k/$1"
  in_keyring "$1" --quick-gen-key "${5:-$NAME}" "${4:-rsa4096}" "${2:-cert}" "${3:-never}"
  fingerprint="$(in_keyring "$1" --with-colons --list-keys | awk -F: '$1 == "fpr" { print $10; exit }')"
  [ -n "$fingerprint" ] || { echo "gpg made no key for $1" >&2; exit 1; }
}
add_subkey() { in_keyring "$1" --quick-add-key "$fingerprint" "${3:-rsa4096}" sign "${2:-never}"; }

# lay_out <case>: a directory like this repository's, holding and documenting that case's key.
lay_out() {
  mkdir -p "$work/$1/site" "$work/$1/architecture"
  for document in README.md site/index.html architecture/signing-key.md; do
    echo "Fingerprint $fingerprint" >"$work/$1/$document"
  done
  in_keyring "$1" --armor --export "$fingerprint" >"$work/$1/site/l337-rpm.asc"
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

make_key good
add_subkey good
lay_out good
expect "a key of the right shape" passes "$work/good"
good="$fingerprint"

# variant <case>: a copy of the good case, for a test to spoil.
variant() { cp -R "$work/good" "$work/$1"; }

variant secret
in_keyring good --armor --export-secret-keys "$good" >"$work/secret/site/l337-rpm.asc"
expect "a secret key" "SECRET key" "$work/secret"

variant binary
in_keyring good --export-secret-keys "$good" >"$work/binary/site/l337-rpm.asc"
expect "a secret key that is not armoured" "SECRET key" "$work/binary"

variant garbage
echo "not a key" >"$work/garbage/site/l337-rpm.asc"
expect "a file that is not a key" "gpg cannot read" "$work/garbage"

for document in README.md site/index.html architecture/signing-key.md; do
  stale="stale-$(basename "$document")"
  variant "$stale"
  echo "Formerly AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA" >>"$work/$stale/$document"
  expect "an old fingerprint left in $document" "$document gives the fingerprint" "$work/$stale"
done

# What replacing a leaked subkey produces.  Revoking a subkey can only be done by answering
# gpg's questions: which subkey, then yes, the reason, no description, and yes again.
# The agent is stopped first, so that its sockets are not in the copy.
GNUPGHOME="$work/k/good" gpgconf --kill all
cp -R "$work/k/good" "$work/k/replaced"
fingerprint="$good"
printf 'key 1\nrevkey\ny\n1\n\ny\nsave\n' |
  GNUPGHOME="$work/k/replaced" gpg --no-tty --status-fd 1 --command-fd 0 --pinentry-mode loopback \
    --passphrase '' --edit-key "$fingerprint" >"$work/log" 2>&1 ||
  { echo "revoking a subkey failed: $(cat "$work/log")" >&2; exit 1; }
lay_out replaced
expect "a key whose only subkey is revoked" "exactly one signing subkey" "$work/replaced"
add_subkey replaced
lay_out replaced
expect "a key whose revoked subkey was replaced" passes "$work/replaced"
add_subkey replaced
lay_out replaced
expect "a key with two signing subkeys" "exactly one signing subkey" "$work/replaced"

make_key second
add_subkey second
variant two
in_keyring second --import "$work/good/site/l337-rpm.asc"
in_keyring second --armor --export >"$work/two/site/l337-rpm.asc"
expect "a file holding two keys" "exactly one key" "$work/two"

# gpg starts the certificate with a colon, so that it cannot be imported by accident.
certificate="$work/k/second/openpgp-revocs.d/$fingerprint.rev"
[ -f "$certificate" ] || { echo "gpg left no revocation certificate at $certificate" >&2; exit 1; }
sed 's/^:-----/-----/' "$certificate" >"$work/revocation.asc"
in_keyring second --import "$work/revocation.asc"
lay_out second
expect "a revoked key" "$fingerprint is revoked" "$work/second"

make_key signs sign
add_subkey signs
lay_out signs
expect "a main key that signs" "can sign by itself" "$work/signs"

make_key ends cert 1y
add_subkey ends
lay_out ends
expect "a main key that expires" "$fingerprint expires" "$work/ends"

make_key subends
add_subkey subends 1y
lay_out subends
expect "a signing subkey that expires" "subkey expires" "$work/subends"

make_key named cert never rsa4096 "Another name"
add_subkey named
lay_out named
expect "a key with another name" "named 'Another name'" "$work/named"

make_key small cert never rsa2048
add_subkey small
lay_out small
expect "a smaller main key" "is not RSA 4096" "$work/small"

make_key subtype
add_subkey subtype never ed25519
lay_out subtype
expect "a subkey of another type" "subkey is not RSA 4096" "$work/subtype"

[ "$failures" = 0 ] || { echo "$failures failed" >&2; exit 1; }
