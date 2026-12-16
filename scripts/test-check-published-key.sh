#!/usr/bin/env bash
#
# Tests check-published-key.sh against a stand-in for curl, so it needs no network, and for
# sleep, so it does not wait.

set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
key="$here/../site/l337-rpm.asc"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir "$work/bin"
failures=0

# Each call takes the next line of the answers file, and the last line for every call after:
# "key" serves the key, "other" another file, and "down" fails as curl does.
cat >"$work/bin/curl" <<'STUB'
#!/usr/bin/env bash
echo call >>"$STUB_DIR/calls"
line="$(wc -l <"$STUB_DIR/calls")"
answer="$(sed -n "$((line))p" "$STUB_DIR/answers")"
[ -n "$answer" ] || answer="$(tail -1 "$STUB_DIR/answers")"
case "$answer" in
  key) cp "$STUB_KEY" "${@: -1}" ;;
  other) echo "another file" >"${@: -1}" ;;
  down) echo "curl: (22) The requested URL returned error: 404" >&2; exit 22 ;;
esac
STUB
printf '#!/usr/bin/env bash\n' >"$work/bin/sleep"
chmod +x "$work/bin/curl" "$work/bin/sleep"

# expect <description> <exit status> <text in the output> <calls to curl> <answers...>
expect() {
  local description="$1" wanted="$2" text="$3" calls="$4" out status=0 made
  shift 4
  printf '%s\n' "$@" >"$work/answers"
  : >"$work/calls"
  out="$(PATH="$work/bin:$PATH" STUB_DIR="$work" STUB_KEY="$key" "$here/check-published-key.sh" 2>&1)" || status=$?
  made="$(wc -l <"$work/calls" | tr -d ' ')"
  if [ "$status" = "$wanted" ] && [[ "$out" == *"$text"* ]] && [ "$made" = "$calls" ]; then
    echo "ok: $description"
  else
    echo "FAILED: $description: exit $status after $made calls, said: $out" >&2
    failures=$((failures + 1))
  fi
}

expect "the key is served" 0 "serves this repository's key" 1 key
expect "the copy before it is served for a while" 0 "serves this repository's key" 3 other other key
expect "the address fails once" 0 "serves this repository's key" 2 down key
expect "another file is served throughout" 1 "::error::check-published-key: https://dnf.l337.org/l337-rpm.asc does not serve this repository's key: it serves a different file" 11 other
expect "the address fails throughout" 1 "returned error: 404" 11 down

[ "$failures" = 0 ] || { echo "$failures failed" >&2; exit 1; }
