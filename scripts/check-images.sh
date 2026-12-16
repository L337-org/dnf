#!/usr/bin/env bash
#
# Fails if a workflow or script takes a distribution's image from Docker Hub, which can refuse a
# runner that has not signed in.  That includes a name with no registry, such as fedora with only a
# tag, because docker looks for those there.
#
# Usage: scripts/check-images.sh [<repository directory>]
#
# It finds images by the distribution's name and a tag or digest, so it misses one whose last part
# is not a distribution listed below, or that gives neither.

set -euo pipefail

cd "${1:-"$(dirname "$0")/.."}"
distributions='fedora|centos|ubuntu|debian|almalinux|rockylinux|opensuse'
found="$(grep -rnoE "[A-Za-z0-9._/-]*\b($distributions)[:@][A-Za-z0-9][A-Za-z0-9._:-]*" .github/workflows scripts)" || {
  echo "::error::check-images: no image was found, so this check is not reading them as intended" >&2
  exit 1
}

status=0
while IFS= read -r line; do
  # Each line is the file, the line number and the image.
  image="${line#*:*:}"
  registry="${image%%/*}"
  if [[ "$image" != */* || "$registry" != *.* || "$registry" == *docker.io ]]; then
    echo "::error::check-images: ${line%":$image"} takes '$image' from Docker Hub; name another registry" >&2
    status=1
  fi
done <<<"$found"
exit "$status"
