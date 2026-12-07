#!/bin/sh
# platform: host-agnostic
# Configure + build OpenSSH against the static LibreSSL and the pinned 10.9 SDK, re-adding the
# Apple integrations, and stage into a DESTDIR laid out for /usr/local/mavergreen/openssh.
# Cross-built on modern macOS in CI with the clang22 release components/clang22/version pins, whose
# clang.cfg supplies the target and floor, and links librecaulk.a before -lSystem, so Recaulk's fixes
# to 10.9 functions (pselect) reach every binary. The SDK is shipyard's pinned one, by -isysroot.
# POSIX /bin/sh.
set -eu
SELF="$(cd "$(dirname "$0")" && pwd)"
. "$SELF/versions.sh"

SDK="$(sh "$SHIPYARD/fetch_sdk.sh")"
CLANG22="$(sh "$SELF/fetch-clang22.sh")"
CC="$CLANG22/bin/clang"
AR="$CLANG22/bin/llvm-ar"
RANLIB="$CLANG22/bin/llvm-ranlib"

SRC="$(sh "$SELF/fetch-openssh.sh")"
sh "$SELF/apply-patches.sh" "$SRC"
LIBRESSL="$(sh "$SELF/build-libressl.sh")"

STAGE="${STAGE:-$WORK/staging}"
rm -rf "$STAGE"; mkdir -p "$STAGE"

# __APPLE_SANDBOX_IN_PROCESS__: sandbox-darwin-in-process.patch. sshd-auth's sandbox is compiled in
# process, so a login never makes launchd start sandboxd. (Apple's own -D__APPLE_SANDBOX_NAMED_EXTERNAL__
# is not here: upstream has no such #ifdef, so it did nothing, and Apple's profile file it named cannot
# be read after sshd-auth's chroot anyway.)
APPLE_DEFS="-D__APPLE_KEYCHAIN__ -D__APPLE_MEMBERSHIP__ -D__APPLE_LAUNCHD__ -D__APPLE_SANDBOX_IN_PROCESS__"
# clang22's clang.cfg targets x86_64 Mac OS X 10.9. Its default sysroot is an SDK wired in by its
# setup-sdk, a python3 script 10.9 cannot run, so -isysroot names shipyard's pinned SDK on every host.
# configure runs in cross mode (--host), so it never RUNs an x86_64 test binary (no Rosetta).
# --with-kerberos5 names build/krb5, whose bin/krb5-config answers as 10.9's own does, so the link
# takes the SDK's libkrb5 and GSSAPI on every host instead of asking the build host's krb5-config.
# --without-xauth: no build host's xauth is compiled in as ssh's default (10.9 ships none).
# Configure cannot run an x86_64 test program on most build hosts, so where it would ask the running
# system it guesses, and where it looks at a file it reads the BUILD host's. Both are answered here as
# 10.9 answers them (a native configure on 10.9.5): malloc(0) and realloc(0) return non-NULL (calloc
# follows malloc), and no wtmp, no libfido2. pin_config_h fixes the rest in config.h after configure.
pin_config_h() {
  # $1 = config.h; then MACRO=VALUE or MACRO=undef pairs. Fails unless configure wrote each MACRO.
  _h="$1"; shift
  for _p in "$@"; do
    _m="${_p%%=*}"; _v="${_p#*=}"
    grep -Eq "^(#define $_m( |\$)|/\* #undef $_m \*/\$)" "$_h" \
      || { echo "FATAL: config.h has no $_m to pin" >&2; return 1; }
    if [ "$_v" = undef ]; then _r="/* #undef $_m */"; else _r="#define $_m $_v"; fi
    sed -e "s|^#define $_m .*\$|$_r|" -e "s|^#define $_m\$|$_r|" -e "s|^/\* #undef $_m \*/\$|$_r|" "$_h" > "$_h.new"
    mv "$_h.new" "$_h"
  done
}
( cd "$SRC"
  ac_cv_func_malloc_0_nonnull=yes ac_cv_func_realloc_0_nonnull=yes \
  CC="$CC" AR="$AR" RANLIB="$RANLIB" \
  CFLAGS="-isysroot $SDK -I$LIBRESSL/include $APPLE_DEFS" \
  LDFLAGS="-isysroot $SDK -L$LIBRESSL/lib -framework CoreFoundation -framework Security -framework DirectoryService -lbsm" \
  ./configure \
    --host=x86_64-apple-darwin \
    --prefix="$PREFIX" --sysconfdir="$SYSCONFDIR" \
    --with-ssl-dir="$LIBRESSL" \
    --with-pam --with-audit=bsm --with-kerberos5="$SELF/krb5" --without-xauth \
    --disable-wtmp --without-security-key-builtin \
    --with-sandbox=darwin \
    --with-privsep-path=/var/empty --with-privsep-user=_sshd \
    --disable-strip
  # /dev/ptmx exists and d_name needs no extra byte on 10.9; /proc does not.
  pin_config_h config.h HAVE_DEV_PTMX=1 BROKEN_ONE_BYTE_DIRENT_D_NAME=undef HAVE_PROC_PID=undef
  # keychain.m has no rule of its own: it takes make's built-in one. Apple's make compiles a .m as a
  # .c ($(COMPILE.c): $CC and $CFLAGS); GNU make's runs $(OBJC), cc by default. Naming Apple's rule
  # builds it the same on every host.
  make -j"$(getconf _NPROCESSORS_ONLN)" 'COMPILE.m=$(COMPILE.c)'
  make install-nokeys DESTDIR="$STAGE" 'COMPILE.m=$(COMPILE.c)' )

# 10.9's ssh.plist runs sshd through /usr/libexec/sshd-keygen-wrapper, which the replacement pkg
# symlinks into our prefix -- upstream OpenSSH has no such file, so we ship one or launchd's ssh
# job points at nothing (tests/replace-links-resolve.sh is the standing check).
mkdir -p "$STAGE$PREFIX/libexec"
sed -e "s|@PREFIX@|$PREFIX|g" -e "s|@SYSCONFDIR@|$SYSCONFDIR|g" "$SELF/../scripts/sshd-keygen-wrapper.in" \
  > "$STAGE$PREFIX/libexec/sshd-keygen-wrapper"
chmod +x "$STAGE$PREFIX/libexec/sshd-keygen-wrapper"

# Config munge: match Wowfunhappy -- UsePAM + interop shims (idempotent appends).
CONF="$STAGE$PREFIX/share/openssh"
mkdir -p "$CONF"
for f in ssh_config sshd_config moduli; do mv "$STAGE$SYSCONFDIR/$f" "$CONF/$f"; done
rm -rf "$STAGE/usr/local/mavergreen/var"
grep -q '^UsePAM yes' "$CONF/sshd_config" || echo 'UsePAM yes' >> "$CONF/sshd_config"
for f in sshd_config ssh_config; do
  grep -q '^HostKeyAlgorithms +ssh-rsa'        "$CONF/$f" || echo 'HostKeyAlgorithms +ssh-rsa'        >> "$CONF/$f"
  grep -q '^PubkeyAcceptedAlgorithms +ssh-rsa' "$CONF/$f" || echo 'PubkeyAcceptedAlgorithms +ssh-rsa' >> "$CONF/$f"
done

echo "$STAGE"
