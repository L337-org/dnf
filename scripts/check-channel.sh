#!/usr/bin/env bash
#
# Installs every package the repository offers on a clean system, as its README says to.
#
# Usage: scripts/check-channel.sh <image> [<site directory>]
#
# The image is a distribution's, such as quay.io/fedora/fedora:latest.  It checks
# https://dnf.l337.org/, or a site directory if one is given.  Each of packages/ and testing/ gets a
# new container, so a package in both is installed from each.  Needs docker.

set -euo pipefail

image="${1:?usage: check-channel.sh <image> [<site directory>]}"
site="${2:-}"
mount=()
if [ -n "$site" ]; then
  mount=(--volume "$(cd "$site" && pwd):/site:ro")
fi

offered=0
for repo in l337 l337-testing; do
  echo "== $image, $repo"
  # The last line it prints is how many packages it installed.
  output="$(docker run --rm --interactive "${mount[@]+"${mount[@]}"}" --env "REPO=$repo" "$image" bash -euo pipefail -s <<'INSIDE'
    fail() { echo "::error::check-channel: $REPO: $*" >&2; exit 1; }

    # A user's dnf carries on without this repository if it is broken.  Here that is a failure.
    strict=()
    files=(l337)
    [ "$REPO" = l337 ] || files+=("$REPO")
    for file in "${files[@]}"; do
      strict+=("--setopt=$file.skip_if_unavailable=0")
      if [ -d /site ]; then
        sed 's#https://dnf.l337.org/#file:///site/#' "/site/$file.repo" >"/etc/yum.repos.d/$file.repo"
      else
        curl -fsSLo "/etc/yum.repos.d/$file.repo" --retry 2 "https://dnf.l337.org/$file.repo" ||
          fail "https://dnf.l337.org/$file.repo could not be fetched"
      fi
    done

    listing="$(dnf -y "${strict[@]}" repoquery --repo="$REPO" --latest-limit=1 --qf 'PKG|%{name}|%{evr}\n' 2>/tmp/log)" ||
      fail "its index was refused or not found: $(tail -3 /tmp/log | tr '\n' ' ')"
    installed=0
    while IFS='|' read -r _ name evr; do
      # The documented command, for a full release.  A pre-release is named by version, because
      # once its final release is out, that is what dnf would choose.
      wanted="$name"
      [ "$REPO" = l337 ] || wanted="$name-$evr"
      dnf -y "${strict[@]}" install "$wanted" >/tmp/log 2>&1 </dev/null ||
        fail "$wanted does not install: $(tail -5 /tmp/log | tr '\n' ' ')"
      got="$(rpm -q --qf '%{EVR}' "$name")"
      [ "$got" = "$evr" ] || fail "it offers $name $evr, but $got was installed"
      from="$(dnf -q repoquery --installed --qf 'FROM|%{from_repo}\n' "$name" 2>/dev/null </dev/null | sed -n 's/^FROM|//p')"
      [ "$from" = "$REPO" ] || fail "$name was installed from '$from'"
      echo "$name $got installed from $from"
      installed=$((installed + 1))
    done < <(grep '^PKG|' <<<"$listing" | sort -u)
    echo "$installed"
INSIDE
  )" || { printf '%s\n' "$output"; exit 1; }
  count="$(tail -1 <<<"$output")"
  sed '$d' <<<"$output"
  echo "$count package(s) offered by $repo, and installed"
  offered=$((offered + count))
done
# Either may be empty, when no project has a release of that kind, but not both.
((offered > 0)) || { echo "::error::check-channel: the repository offers no packages at all" >&2; exit 1; }
