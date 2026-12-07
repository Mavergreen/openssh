#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/publish-ref-test.sh
#          Runs release.yml's version-check publish decision (its case on "$GITHUB_EVENT_NAME:$GITHUB_REF")
#          and holds that only a push or a dispatch on refs/heads/main can publish: a branch push, a pull
#          request or a branch dispatch never does.
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WF="$ROOT/.github/workflows/release.yml"
T="$(mktemp -d "${TMPDIR:-/tmp}/publish-ref.XXXXXX")"
trap 'rm -rf "$T"' EXIT
awk '/case "\$GITHUB_EVENT_NAME:\$GITHUB_REF" in/ { on = 1 } on { print } on && /^ *esac$/ { exit }' "$WF" > "$T/decide.sh"
grep -q 'esac' "$T/decide.sh" || { echo "FAIL: no publish decision (case on \$GITHUB_EVENT_NAME:\$GITHUB_REF) in $WF" >&2; exit 1; }
fails=0
decide() {
  ( GITHUB_EVENT_NAME="$1" GITHUB_REF="$2" mode="$3" minted="$4" rel=no
    . "$T/decide.sh" >/dev/null
    echo "$rel" ) || echo error
}
want() {
  got="$(decide "$2" "$3" "$4" "$5")"
  [ "$got" = "$1" ] || { echo "FAIL: $6: expected publish=$1, got $got" >&2; fails=$((fails+1)); }
}
for minted in no yes; do
  for mode in auto local; do
    want no push refs/heads/linux-build "$mode" "$minted" "a branch push ($mode, minted=$minted)"
    want no pull_request refs/pull/1/merge "$mode" "$minted" "a pull request ($mode, minted=$minted)"
    want no workflow_dispatch refs/heads/linux-build "$mode" "$minted" "a dispatch on a branch ($mode, minted=$minted)"
    want no schedule refs/heads/main "$mode" "$minted" "a scheduled run ($mode, minted=$minted)"
  done
done
want yes push refs/heads/main auto no "a push to main of a new upstream"
want no push refs/heads/main auto yes "a push to main of a released upstream"
want yes workflow_dispatch refs/heads/main local yes "a local_release dispatch on main"
[ "$fails" -eq 0 ] || exit 1
echo "ok: only a push or a dispatch on main publishes"
