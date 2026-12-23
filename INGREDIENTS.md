# Ingredients

Every input baked into the shipped artifacts, where it is pinned, its Renovate status, and
what a bump does. The push to `main` decides, through shipyard's `release-decision.sh`: a new OpenSSH
upstream publishes `-mavericks.1`, and a moved ingredient in `## Declared state` or a change to this
repo's own code (`patches/`, `scripts/`, `build/`) publishes `-mavericks.N+1`.

| Ingredient | Pinned in | Renovate | On bump |
|---|---|---|---|
| OpenSSH portable (upstream) | `components/openssh/version` (tag form `V_x_y_Pz`) | ✅ github-tags `openssh/openssh-portable` | declared state: a new upstream publishes `-mavericks.1` |
| LibreSSL portable (static crypto) | `build/versions.sh` `LIBRESSL_VERSION` | ✅ github-tags `libressl/portable` | declared state: the push publishes `-mavericks.N+1` |
| clang22 (the compiler, whose `clang.cfg` supplies the 10.9 target, SDK and floor and links `librecaulk.a` before `-lSystem`, so Recaulk's fixes to 10.9 functions, such as its race-free `pselect`, reach every binary) | `components/clang22/version`, fetched by `build/fetch-clang22.sh` | ✅ `github-releases` on `Mavergreen/clang-22`, `-mavericks.N` versioning | declared state: the push publishes `-mavericks.N+1` |
| Apple-restoration patches + keychain.{h,m} | `patches/` (derived from Apple's OpenSSH; see Provenance) | ⚠️ untrackable as files, but their SOURCE has a feed: `apple-oss-distributions/OpenSSH` publishes tags (`OpenSSH-354.120.2`, ...). Not wired to Renovate because a bump there is a prompt to re-read, never an automatic edit — see Provenance. | own code: the push publishes `-mavericks.N+1` |
| `sshd-keygen-wrapper` (launchd's sshd Program on 10.9) | `scripts/sshd-keygen-wrapper.in`, staged with `@PREFIX@` substituted | ❌ untrackable (ours, not upstream's: OpenSSH portable ships no such file, and Apple's own predates ecdsa/ed25519 host keys, so we generate them with `ssh-keygen -A` instead of restoring it verbatim) | own code: the push publishes `-mavericks.N+1` |
| Kerberos link flags (what configure's `krb5-config` reports) | `build/krb5/bin/krb5-config`, a stand-in answering as 10.9's own `/usr/bin/krb5-config` (Apple's MITKerberosShim), so the link takes the pinned SDK's `libkrb5` and never the build host's Kerberos | ❌ untrackable (10.9's answers are fixed) | own code: the push publishes `-mavericks.N+1` |
| OpenSSH release signing key | `scripts/openssh-signing-key.asc` | ❌ untrackable (stable signer identity; rotated rarely, by hand) | n/a |
| Sparkle framework, EdDSA tools | fetched by shipyard | ✅ tracked in shipyard | via `shipyard@v1` |

## Provenance / credit

`patches/keychain.{h,m}` and every `patches/*.patch` but one (below) restore Apple's Keychain and
launchd integrations. They originate in **Apple's own OpenSSH**
(`github.com/apple-oss-distributions/OpenSSH`) and reached us via
`github.com/Wowfunhappy/OpenSSH-Mavericks-Update`, which rebased them onto a 10.9-buildable
OpenSSH. Thank you to Wowfunhappy.

**`patches/sandbox-darwin-in-process.patch` is ours, not Apple's,** and nothing in Apple's tree
supplies it, so a resync from Apple's tree must keep it. It makes sshd-auth apply its sandbox as a
profile compiled in process, instead of upstream's builtin `kSBXProfilePureComputation`, whose
application on 10.9 has launchd start sandboxd at a boot's first login. Apple's own approach
(`SANDBOX_NAMED_EXTERNAL`, a profile file under `/System`) fails on every login here: sshd-auth has
already chrooted to `/var/empty` when it applies the sandbox. Both were measured on 10.9.5, for
packer-plugin-macosx's ADR 0033: there, a shutdown soon after a boot's first login waited ~19 s for
the sandboxd that login started.

**Apple's tree is the real upstream, and it IS versioned** — releases are tagged
(`OpenSSH-354.120.2`, based on OpenSSH 10.2p1, at the 2026-09-13 sync). Diffing Apple's
`ssh-agent.c` against the upstream OpenSSH it is based on yields exactly our seven
`__APPLE_LAUNCHD__` hunks, which is how the 10.5p1 port was derived rather than hand-rewritten.
Do the same next time: `apple-oss-distributions/OpenSSH` at its newest tag, diffed against the
matching openbsd tarball, is the authoritative source for these patches.

**But do not take Apple's newest blindly, and that is why this is not wired to Renovate.** Apple
targets current macOS; we target 10.9. Their `ssh-agent.c` now calls `launch_activate_socket()`,
which the 10.9 SDK's `launch.h` does not declare — so clang compiles it on an implicit declaration,
guessing the prototype for what is, at this deployment target, an undocumented SPI.

Precisely (an earlier revision of this file overstated it): the symbol is NOT absent. It is exported
by `/usr/lib/system/libxpc.dylib` on 10.9.5 and re-exported through libSystem, and a call to it
links and runs there, returning `ENOTSUP`. What we actually know is that it is undeclared, that the
compiler is therefore guessing its signature, and that this was verified only on 10.9.5 — not on
10.9.0-10.9.4, which the product also targets.

So we keep the older `launch_msg(LAUNCH_KEY_CHECKIN)` check-in: 10.9's `launch.h` declares it, the
prototype is the real one, Wowfunhappy's users exercise it, and it needs no hand-written prototype
for an SPI.

**Do NOT also take Apple's placement — the two choices are coupled, and an earlier revision of this
file got it backwards.** It said the check-in "must sit after `closefrom()`, which is new in 10.x and
would otherwise purge the listener fds." That is right for Apple, whose `launch_activate_socket()`
reaches launchd over a Mach port that closing descriptors cannot disturb. `launch_msg()` talks to
launchd over a socket whose descriptor liblaunch caches, and `closefrom()` closes it: every
subsequent check-in fails with `EPERM`, the agent exits 1, launchd respawns it forever, and any
client — `ssh-add -l` in a login shell, say — blocks on a socket no agent will ever answer. Measured
on 10.9.5, both orders, under a real launchd job; 10.5p1-mavericks.2 shipped the broken one.

So our check-in sits BEFORE `closefrom()`, and the purge then runs from above the listener
descriptors launchd handed us rather than from `STDERR_FILENO + 1`, which would close the very
sockets we just checked in for. `tests/launchd-agent-checkin.sh` is the standing check: it loads a
real launchd job on 10.9 and fails unless the agent answers a client.

A tag moving in Apple's tree is therefore a signal to go and read, not a change to apply. Last
synced from Wowfunhappy: commit `d7b66a7` (2026-09-11), which added `ssh-askpass-confirm.patch`.
Its build-script changes
(https download URLs, `curl --fail --proto '=https'`, a `PACKAGE_REVISION` axis) are deliberately
NOT taken: we already fetch over https from ftp.openbsd.org with `curl -fSL`, verify OpenSSH by
PGP signer identity and LibreSSL against its published SHA256, and `-mavericks.N` is our
packaging axis.

## Versioning

- port

## Trust

- trust: none: no X.509 path validation; host keys use known_hosts

## Conformance deviations

- build-equivalence:usr/local/mavergreen/openssh/*: LibreSSL bakes its build's own `--prefix` into OPENSSLDIR (`/Users/runner/...` on a macOS runner, `/home/runner/...` on Linux), so each binary that links libcrypto differs in that string and the offsets after it; ssh never reads it (no `USE_OPENSSL_ENGINE`, so no `OPENSSL_INIT_LOAD_CONFIG`); revisit: when the build passes LibreSSL a fixed `--with-openssldir`

## Declared state

- upstream: components/openssh/version
- libressl: build/versions.sh
- clang22: components/clang22/version
