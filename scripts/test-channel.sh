#!/usr/bin/env bash
#
# Tests build-site.sh, sign-index.sh and check-channel.sh together, and what each supported
# distribution's dnf does with the result, using throwaway packages and keys.
#
# Usage: scripts/test-channel.sh [<image>...]
#
# The images are the distributions to install on, by default every supported one.  Needs docker.

set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
images=("$@")
((${#images[@]})) || images=(quay.io/fedora/fedora:latest quay.io/centos/centos:stream10)
# Left for the system to clear: its packages and keys are throwaway ones.
work="$(mktemp -d)"

echo "== building and refusing"
docker run --rm --interactive --volume "$here/..:/repo:ro" --volume "$work:/w" public.ecr.aws/ubuntu/ubuntu:26.04 bash -euo pipefail -s <<'INSIDE'
  export DEBIAN_FRONTEND=noninteractive LC_ALL=C
  { apt-get update && apt-get install -y createrepo-c gnupg rpm zstd; } >/tmp/apt.log 2>&1 || { tail -20 /tmp/apt.log; exit 1; }
  failures=0

  # key <name>: a key like the organisation's, its main key only certifying.
  key() {
    export GNUPGHOME="/tmp/$1"
    mkdir -m 700 "$GNUPGHOME"
    gpg --batch --quiet --passphrase '' --quick-gen-key "L337.org RPM signing key" rsa3072 cert never 2>/dev/null
    local fingerprint
    fingerprint="$(gpg --with-colons -k 2>/dev/null | awk -F: '$1 == "fpr" { print $10; exit }')"
    gpg --batch --quiet --passphrase '' --quick-add-key "$fingerprint" rsa3072 sign never 2>/dev/null
    gpg --armor --export >"/tmp/$1.asc"
    gpg --batch --export-secret-subkeys | base64 -w0 >"/tmp/$1.secret"
    gpg --batch --export-secret-keys | base64 -w0 >"/tmp/$1.main"
  }
  # package <version> <signing key, or none> <file>
  package() {
    printf '%s\n' 'Name: l337-demo' "Version: $1" 'Release: 1' 'Summary: A test' 'License: MIT' 'BuildArch: noarch' \
      '%description' 'A test.' '%files' >/tmp/demo.spec
    rpmbuild --quiet -bb --define "_topdir /tmp/build" \
      --define '_build_name_fmt demo.rpm' --define "_rpmdir /tmp/out-$3" /tmp/demo.spec 2>/tmp/log || { cat /tmp/log; exit 1; }
    cp "/tmp/out-$3/demo.rpm" "/tmp/$3.rpm"
    [ "$2" = none ] || GNUPGHOME="/tmp/$2" rpmsign --define "__gpg $(command -v gpg)" \
      --define '_gpg_name L337.org RPM signing key' --addsign "/tmp/$3.rpm" >/tmp/log 2>&1 || { cat /tmp/log; exit 1; }
  }
  # site <name> <key> [<directory>/<package>...]
  site() {
    local at="/w/$1" from="$2" item
    shift 2
    mkdir "$at" "$at/packages" "$at/testing"
    cp /repo/site/*.repo "$at/"
    cp "/tmp/$from.asc" "$at/l337-rpm.asc"
    for item in "$@"; do cp "/tmp/${item#*/}.rpm" "$at/${item%/*}/l337-demo-${item#*/}.rpm"; done
  }
  # expect <description> <exit status> <text in the output> <command...>
  expect() {
    local description="$1" wanted="$2" text="$3" out status=0
    shift 3
    out="$("$@" 2>&1)" || status=$?
    if [ "$status" = "$wanted" ] && [[ "$out" == *"$text"* ]]; then
      echo "ok: $description"
    else
      echo "FAILED: $description: exit $status, said: $out" >&2
      failures=$((failures + 1))
    fi
  }
  build() { /repo/scripts/build-site.sh "/w/$1"; }
  sign() { RPM_GPG_PRIVATE_KEY="$(cat "/tmp/$2")" /repo/scripts/sign-index.sh "/w/$1" "/w/$1/l337-rpm.asc"; }

  key org
  key other
  package '1.0~rc1' org rc
  package 1.0 org one
  package 1.1 org two
  package '2.0~rc1' org next
  package 1.2 none unsigned
  package 1.2 other foreign
  package 1.2 other rekeyed

  site old org packages/one testing/rc
  expect "a site is indexed" 0 "packages holds 1 package(s)" build old
  expect "its index is signed" 0 "testing's index is signed" sign old org.secret
  expect "a site is not indexed twice" 1 "repodata already exists" build old
  # The same packages, copied at another time, and one file more.
  site again org packages/one testing/rc
  touch /w/again/packages/*.rpm
  echo extra >/w/again/extra.html
  expect "the same packages are indexed again" 0 "packages holds 1 package(s)" build again
  for directory in packages testing; do
    expect "$directory's index is the same each time" 0 "" cmp "/w/old/$directory/repodata/repomd.xml" "/w/again/$directory/repodata/repomd.xml"
  done
  expect "a different set of files changes the list of them" 1 "differ" cmp /w/old/files.txt /w/again/files.txt
  mkdir /tmp/older
  printf '#!/bin/sh\necho "RPM version 4.18.2"\n' >/tmp/older/rpm
  chmod +x /tmp/older/rpm
  expect "an rpm that may not see the signatures" 1 "this is 'RPM version 4.18.2'" env PATH="/tmp/older:$PATH" /repo/scripts/build-site.sh /w/again
  expect "an index is not signed twice" 1 "already exists" sign old org.secret
  site new org packages/one packages/two testing/next
  expect "a later site is indexed" 0 "packages holds 2 package(s)" build new
  expect "its index is signed too" 0 "packages's index is signed" sign new org.secret
  site rekeyed other packages/rekeyed
  expect "a site is indexed with a replacement key" 0 "packages holds 1 package(s)" build rekeyed
  expect "its index is signed with that key" 0 "packages's index is signed" sign rekeyed other.secret

  site refused-unsigned org packages/one testing/unsigned
  expect "an unsigned package is refused by name" 1 "testing/l337-demo-unsigned.rpm is not signed by the key" build refused-unsigned
  site refused-foreign org packages/foreign
  expect "a package signed by another key is refused by name" 1 "packages/l337-demo-foreign.rpm is not signed by the key" build refused-foreign
  [ ! -e /w/refused-foreign/packages/repodata ] || { echo "FAILED: a refused site was indexed" >&2; failures=$((failures + 1)); }
  site damaged org packages/one
  # Near its end, in the files it holds: the signature's own header has padding nothing checks.
  damaged=/w/damaged/packages/l337-demo-one.rpm
  printf 'damage' | dd of="$damaged" bs=1 seek="$(($(stat -c %s "$damaged") - 20))" conv=notrunc status=none
  expect "a damaged package is refused by name" 1 "packages/l337-demo-one.rpm is not signed by the key" build damaged
  site large org packages/one
  expect "a site too large for GitHub Pages is refused" 1 "over the limit of 0" env MAX_SITE_MB=0 /repo/scripts/build-site.sh /w/large

  site keys org packages/one
  build keys >/dev/null
  : >/tmp/empty
  echo 'bm90IGEga2V5' >/tmp/garbage
  expect "no key" 1 "RPM_GPG_PRIVATE_KEY is empty" sign keys empty
  expect "something that is not a key" 1 "could not be imported" sign keys garbage
  expect "the main key's secret half" 1 "treat the main key as leaked" sign keys org.main
  expect "a key users do not have" 1 "does not verify against" sign keys other.secret
  stores="$(find /tmp -type d -path '*/signer/private-keys-v1.d')"
  found="$(find /tmp -path '*/signer/private-keys-v1.d/*')"
  if [ -n "$stores" ] && [ -z "$found" ]; then
    echo "ok: no secret key is left behind"
  else
    echo "FAILED: secret keys were in '$stores', and left behind: '$found'" >&2
    failures=$((failures + 1))
  fi

  # What reaches users if the checks above are got past.
  cp -r /w/old /w/tampered
  echo '<!-- changed -->' >>/w/tampered/packages/repodata/repomd.xml
  site unsigned org packages/unsigned
  for directory in packages testing; do createrepo_c --quiet "/w/unsigned/$directory"; done
  sign unsigned org.secret >/dev/null

  chmod -R a+rX /w
  [ "$failures" = 0 ] || { echo "$failures failed" >&2; exit 1; }
INSIDE

for image in "${images[@]}"; do
  echo "== $image"
  "$here/check-channel.sh" "$image" "$work/new"
  if out="$("$here/check-channel.sh" "$image" "$work/tampered" 2>&1)" || [[ "$out" != *"index was refused"* ]]; then
    echo "FAILED: check-channel.sh did not report a tampered index: $out" >&2
    exit 1
  fi
  echo "ok: check-channel.sh reports a tampered index"
  docker run --rm --interactive --volume "$work:/w:ro" "$image" bash -euo pipefail -s <<'INSIDE'
    fail() { echo "FAILED: $*" >&2; tail -15 /tmp/log >&2; exit 1; }
    # serve <site>: what dnf.l337.org serves from now on.
    serve() { ln -sfn "/w/$1" /served; }
    add() { sed 's#https://dnf.l337.org/#file:///served/#' "/served/$1.repo" >"/etc/yum.repos.d/$1.repo"; }
    run() { dnf -y "$@" >/tmp/log 2>&1; }
    version() { rpm -q --qf '%{EVR}' l337-demo; }

    serve tampered
    add l337
    ! run install l337-demo || fail "a package was installed from a tampered index"
    run install which || fail "a tampered index stopped dnf installing from other repositories"
    echo "ok: a tampered index is refused, and the rest of dnf still works"

    serve unsigned
    run clean all
    ! run install l337-demo || fail "an unsigned package was installed"
    grep -q 'not signed' /tmp/log || fail "an unsigned package was refused for another reason"
    echo "ok: an unsigned package is refused"

    serve old
    run clean all
    run install l337-demo || fail "the package does not install"
    [ "$(version)" = 1.0-1 ] || fail "$(version) was installed, not the full release"
    serve new
    run --refresh upgrade || fail "dnf upgrade failed"
    [ "$(version)" = 1.1-1 ] || fail "dnf upgrade left $(version)"
    echo "ok: dnf upgrade takes the newer full release, and no pre-release"
    add l337-testing
    run --refresh upgrade || fail "dnf upgrade failed with the testing repository"
    [ "$(version)" = '2.0~rc1-1' ] || fail "dnf upgrade left $(version) with the testing repository"
    echo "ok: the testing repository adds pre-releases"

    # A replaced key, from the README's commands alone.
    run remove l337-demo
    serve rekeyed
    key="$(rpm -q gpg-pubkey --qf '%{name}-%{version}-%{release} %{summary}\n' | awk '/L337.org RPM signing key/ { print $1 }')"
    rpm -e $key
    rpm --import /served/l337-rpm.asc
    run --refresh install l337-demo || fail "a replaced key is not accepted"
    echo "ok: a replaced key works after the documented commands"
INSIDE
done
echo "All passed."
