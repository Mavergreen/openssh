#!/bin/sh
# platform: host-agnostic
# Fetch the OpenSSH portable release tarball named by the derived version, verify its detached
# PGP signature against the pinned OpenSSH release-signing key (scripts/openssh-signing-key.asc),
# record its sha256 in SHA256SUMS, and unpack it. Signer-identity model: the pinned key vouches
# for versions that don't exist yet, so a Renovate ref bump needs no new hand-pasted hash.
# OpenSSH release key: Damien Miller <djm@mindrot.org>,
#   fpr 7168 B983 815A 5EEF 59A4 ADFD 2A3F 414E 7360 60BA  (verify on rotation).
# The gpg verification runs in CI on modern macOS (the workflow installs gnupg); gpg is not
# present on 10.9, but this fetch is a build-time step, not a 10.9 runtime step. POSIX /bin/sh.
set -eu

openssh_tarball_name() { printf 'openssh-%s.tar.gz\n' "$1"; }

verify_openssh_signature() {
  # $1 = tarball, $2 = detached .asc. Fails fast (no gpg call) when the signature is missing.
  [ -f "$2" ] || { echo "FATAL: missing signature $2" >&2; return 1; }
  ring="$(mktemp -d "${TMPDIR:-/tmp}/fetch-openssh.XXXXXX")"   # template: 10.9 BSD mktemp requires one
  gpg --homedir "$ring" --import "$FETCH_KEY" >/dev/null 2>&1 || { echo "FATAL: cannot import signing key" >&2; return 1; }
  gpg --homedir "$ring" --trust-model always --verify "$2" "$1" >/dev/null 2>&1 \
    || { echo "FATAL: OpenSSH signature verification failed" >&2; return 1; }
  echo "verified OpenSSH signature for $1" >&2   # progress -> stderr; fetch_openssh's stdout must be ONLY the src path (it is captured)
}

fetch_openssh() {
  : "${WORK:?}"; : "${OPENSSH_VERSION:?}"
  mirror="https://ftp.openbsd.org/pub/OpenBSD/OpenSSH/portable"
  tb="$(openssh_tarball_name "$OPENSSH_VERSION")"
  mkdir -p "$WORK"
  [ -f "$WORK/$tb" ]     || shipyard_curl "$mirror/$tb" "$WORK/$tb"
  [ -f "$WORK/$tb.asc" ] || shipyard_curl "$mirror/$tb.asc" "$WORK/$tb.asc"
  verify_openssh_signature "$WORK/$tb" "$WORK/$tb.asc"
  shasum -a 256 "$WORK/$tb" >> "${SHA256SUMS:-$WORK/SHA256SUMS}"
  # platform: the signed 10.7p2 release has an openssh-10.7p1 top directory.
  src="$WORK/openssh-${OPENSSH_VERSION}"
  rm -rf "$src"
  mkdir "$src"
  tar -C "$src" --strip-components=1 -xzf "$WORK/$tb"
  [ -f "$src/version.h" ] || { echo "FATAL: no version.h in $tb" >&2; return 1; }
  echo "$src"
}

: "${FETCH_KEY:=$(cd "$(dirname "$0")/.." && pwd)/scripts/openssh-signing-key.asc}"
case "${1:-}" in
  --source-only) return 0 2>/dev/null || exit 0 ;;
esac
. "$(cd "$(dirname "$0")" && pwd)/versions.sh"
. "$SHIPYARD_SCRIPTS/mavericks_fetch.sh"
fetch_openssh
