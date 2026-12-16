#!/usr/bin/env bash
#
# Tests check-images.sh: that it passes this repository, and refuses each way to name Docker Hub.

set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
failures=0
# Held in variables, so that the check does not find images in this file.
first=fedora
second=ubuntu

# expect <description> <exit status> <text in the output> <directory>
expect() {
  local out status=0
  out="$("$here/check-images.sh" "$4" 2>&1)" || status=$?
  if [ "$status" = "$2" ] && [[ "$out" == *"$3"* ]]; then
    echo "ok: $1"
  else
    echo "FAILED: $1: exit $status: $out" >&2
    failures=$((failures + 1))
  fi
}

# tree <workflow line> <script line>: a repository holding them, whose path is printed.
tree() {
  local root
  root="$(mktemp -d)"
  mkdir -p "$root/.github/workflows" "$root/scripts"
  printf '%s\n' "$1" >"$root/.github/workflows/a.yaml"
  printf '%s\n' "$2" >"$root/scripts/a.sh"
  echo "$root"
}

good="docker run --rm quay.io/fedora/$first:latest true"
expect "this repository" 0 "" "$here/.."
expect "other registries" 0 "" "$(tree "image: public.ecr.aws/ubuntu/$second:26.04" "$good")"
for image in "$first:latest" "library/$second:26.04" "docker.io/library/$first:latest" "index.docker.io/library/$first:latest" "$second@sha256:0123"; do
  expect "$image in a workflow" 1 "a.yaml:1 takes '$image' from Docker Hub" "$(tree "image: $image" "$good")"
  expect "$image in a script" 1 "a.sh:1 takes '$image' from Docker Hub" "$(tree "" "for i in quay.io/fedora/$first:latest $image; do")"
done
expect "no image at all" 1 "no image was found" "$(tree "runs-on: ubuntu-latest" "")"

[ "$failures" = 0 ] || exit 1
echo "All passed."
