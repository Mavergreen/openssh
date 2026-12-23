#!/bin/sh
# platform: host-agnostic
#   usage: sh tests/publish-ref-test.sh
#          Holds that release.yml takes its publish decision from shipyard's release-decision.sh, and that
#          only main publishes: a branch push, a pull request, a branch dispatch or a scheduled run never does.
# spec: mavergreen-conventions SKILL.md "A release is a declared state, not an event" -- release-decision.sh is the
#       family's one publish decision; what main publishes is its own tests', and this repo's is that it asks
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WF="$ROOT/.github/workflows/release.yml"
. "$ROOT/build/msc.sh"
fails=0
grep -qF 'release-decision.sh" --product openssh --repo "$GITHUB_REPOSITORY" > "$RUNNER_TEMP/decision"' "$WF" \
  || { echo "FAIL: release.yml does not take its publish decision from release-decision.sh" >&2; fails=$((fails+1)); }
grep -q 'case "\$GITHUB_EVENT_NAME:\$GITHUB_REF" in' "$WF" \
  && { echo "FAIL: release.yml still decides inline (case on \$GITHUB_EVENT_NAME:\$GITHUB_REF)" >&2; fails=$((fails+1)); }
want_no() {
  got="$(cd "$ROOT" && GITHUB_EVENT_NAME="$1" GITHUB_REF="$2" LOCAL_RELEASE="$3" \
    sh "$SHIPYARD_SCRIPTS/release-decision.sh" --product openssh 2>/dev/null | sed -n 's/^publish=//p')" || got=error
  [ "$got" = no ] || { echo "FAIL: $4: expected publish=no, got ${got:-nothing}" >&2; fails=$((fails+1)); }
}
for lr in "" true; do
  want_no push refs/heads/linux-build "$lr" "a branch push (local_release=${lr:-unset})"
  want_no pull_request refs/pull/1/merge "$lr" "a pull request (local_release=${lr:-unset})"
  want_no workflow_dispatch refs/heads/linux-build "$lr" "a dispatch on a branch (local_release=${lr:-unset})"
  want_no schedule refs/heads/main "$lr" "a scheduled run (local_release=${lr:-unset})"
done
[ "$fails" -eq 0 ] || exit 1
echo "ok: release-decision.sh decides, and only main publishes"
