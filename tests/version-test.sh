#!/bin/sh
# platform: host-agnostic
# Verifies release-version.sh gives <upstream>-mavericks.N with the upstream derived from the pinned tag.
set -eu
REPO="$(cd "$(dirname "$0")/.." && pwd)"
. "$REPO/build/msc.sh"
UP="$(sh "$REPO/build/derive-upstream-version.sh" --print "$(tr -d '[:space:]' < "$REPO/components/openssh/version")")"
OUT="$(sh "$SHIPYARD_SCRIPTS/release-version.sh" --root "$REPO" --product openssh --mode auto 2>/dev/null)"
case "$OUT" in
  "${UP}-mavericks."[0-9]*) : ;;
  *) echo "FAIL: release-version.sh auto did not give ${UP}-mavericks.N: $OUT" >&2; exit 1 ;;
esac
echo "ok: $OUT"
