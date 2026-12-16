#!/usr/bin/env bash
#
# Tests compare-live.sh against a stand-in for curl that serves a directory, and for sleep.

set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"
mkdir -p "$work/bin" "$work/site/packages/repodata"
echo page >"$work/site/index.html"
echo index >"$work/site/packages/repodata/repomd.xml"
echo data >"$work/site/packages/repodata/abc-primary.xml.zst"
echo rpm >"$work/site/packages/a.rpm"
failures=0

# Serves $LIVE.  A file named STATUS there is given as the HTTP status of everything, and one
# named LATE holds how many requests fail with 404 first.
cat >"$work/bin/curl" <<'STUB'
#!/usr/bin/env bash
while [ $# -gt 1 ]; do [ "$1" = -o ] && out="$2"; shift; done
path="${1#https://dnf.l337.org/}"
echo "$path" >>"$CALLS"
if [ -f "$LIVE/DOWN" ]; then echo "curl: (6) Could not resolve host" >&2; exit 6; fi
if [ -f "$LIVE/STATUS" ]; then cat "$LIVE/STATUS"; exit; fi
if [ -f "$LIVE/LATE" ] && [ "$(wc -l <"$CALLS")" -le "$(cat "$LIVE/LATE")" ]; then printf 404; exit; fi
if [ -f "$LIVE/$path" ]; then cp "$LIVE/$path" "$out"; printf 200; else printf 404; fi
STUB
printf '#!/usr/bin/env bash\n' >"$work/bin/sleep"
chmod +x "$work/bin/curl" "$work/bin/sleep"

# live <case>: a copy of the site to serve, for the test to spoil.
live() { cp -R "$work/site" "$work/$1"; }

# expect <description> <exit status> <text in the output> <case> [--wait]
expect() {
  local out status=0
  out="$(PATH="$work/bin:$PATH" LIVE="$work/$4" CALLS="$work/$4.calls" "$here/compare-live.sh" ${5:+"$5"} "$work/site" 2>&1)" || status=$?
  if [ "$status" = "$2" ] && [[ "$out" == *"$3"* ]]; then
    echo "ok: $1"
  else
    echo "FAILED: $1: exit $status, said: $out" >&2
    failures=$((failures + 1))
  fi
}

live same
expect "the same site" 0 "serves this site" same
if grep -qE 'rpm|primary' "$work/same.calls"; then
  echo "FAILED: it fetched packages or index files that repomd.xml already covers" >&2
  failures=$((failures + 1))
fi
live page && echo other >"$work/page/index.html"
expect "another page" 3 "index.html is different" page
live index && echo other >"$work/index/packages/repodata/repomd.xml"
expect "another index" 3 "packages/repodata/repomd.xml is different" index
mkdir "$work/none"
expect "a site not yet published" 3 "index.html is not there" none
live error && printf 503 >"$work/error/STATUS"
expect "an error from the server" 1 "answered with HTTP 503" error
live down && touch "$work/down/DOWN"
expect "a server that cannot be reached" 1 "could not be fetched" down
live late && echo 3 >"$work/late/LATE"
expect "a site served after a while" 0 "serves this site" late --wait
expect "a site never served" 3 "attempt 21 of 21" none --wait

[ "$failures" = 0 ] || { echo "$failures failed" >&2; exit 1; }
