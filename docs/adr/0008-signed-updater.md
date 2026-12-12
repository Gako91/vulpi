# ADR 0008: Signed updater with Ed25519 manifest signing

Status: Designed (level 2), not implemented

## Context

The current updater in `updater/updater.v` is unsigned. It is honestly
labelled as such in its module comment and provides three checks only:

- `check(current, manifest)` requires a semver-ish manifest version
  newer than the running version. An older version is rejected with
  `downgrade denied`, which is the anti-rollback check.
- `UpdateManifest.validate()` requires an `https://` download URL and
  a non-empty SHA-256 digest.
- `verify_hash(data, expected)` compares the SHA-256 of a downloaded
  artifact against the digest carried in the manifest.

These checks prove integrity against accidental corruption, not
authenticity. The digest and the download URL arrive in the same
manifest, so an attacker who can replace the manifest on the update
server or a mirror can replace the artifact and its digest together
and every current check passes. HTTPS protects the connection to the
host, but it does not prove that the host still serves what the
publisher intended. The `channel` field is descriptive only and is
not validated, so a manifest produced for one channel is currently
accepted by a build configured for another.

No code signs a manifest today, no verification key exists, and no
release step produces a signature. The bundler work on this branch
(Windows and macOS bundle plans and materializers, Debian staging) is
level 4 (unit tested) only and also ships no signing step.

## Decision (designed, not implemented)

Add Ed25519 signatures over the update manifest, verified before any
artifact is downloaded or installed.

### Key generation and storage

- Generate one Ed25519 release keypair per release lineage on an
  offline or tightly controlled release machine. Never generate or
  store the private key in this repository, in CI checkouts, or
  beside the artifacts it signs.
- Keep the private key in a hardware token or an OS/secret-manager
  keystore with named human custodians. A release is signed by an
  explicit, audited signing step after the artifact digest is known.
- Ship only public keys in the application. Each trusted public key
  is identified by a short `key_id` (for example the first bytes of
  the SHA-256 of the raw public key, encoded in hex). The shipped key
  set is compiled into the updater or read from a trusted file that
  ships with the installed application, never fetched from the update
  server at check time.

### Signed manifest format

The manifest gains two fields beside the existing `version`, `url`,
`sha256`, and `channel`:

- `key_id` names the trusted public key that produced the signature.
- `signature` is the base64 Ed25519 signature over the canonical
  signed payload below.

The signed payload is a canonical UTF-8 byte string, not a JSON
serialization, so no JSON canonicalization rules are needed. It binds
the version, the artifact digest, and the channel:

```text
vulpi-update-manifest-v1
version=<manifest.version>
sha256=<lowercase hex manifest.sha256>
channel=<manifest.channel>
```

The domain-separation first line prevents a signature made for this
format from being replayed as a signature for another Vulpi format.
The URL is deliberately not signed: it is a location, not content.
Any URL that serves bytes matching the signed SHA-256 serves the
signed artifact, and a substituted URL cannot change what installs
because `verify_hash` still runs against the signed digest.

### Verification before install

The update flow fails closed, in this order:

1. Fetch the manifest over HTTPS, as today.
2. Run the existing `validate()` checks (semver version, HTTPS URL,
   non-empty digest) and reject an empty or malformed `key_id` or
   `signature`.
3. Require `manifest.channel` to equal the channel the running build
   is configured for. This turns `channel` from a descriptive field
   into a signed, enforced binding.
4. Look up `key_id` in the shipped trusted key set. An unknown key
   is an error, not a warning.
5. Verify the Ed25519 signature over the canonical payload with that
   public key. Any mismatch is an error and no download starts.
6. Run the existing anti-rollback comparison against the running
   version, then download over HTTPS and run `verify_hash` against
   the signed digest. Only bytes that pass both checks may install.

There is no unsigned fallback in this design. A manifest without a
valid signature is treated exactly like a manifest with a bad digest
today: rejected with an error.

### Anti-rollback interaction

Signing does not replace anti-rollback; the two checks answer
different questions. A signature proves the publisher offered this
version, and `check()` still proves this version is newer than the
running one. A genuine but old signed manifest therefore still fails
with `downgrade denied` once a newer version runs, and a forged
manifest fails signature verification even if its version is newer.
Binding `channel` into the signature also blocks cross-channel
replay: a signed beta manifest cannot be re-labelled as stable,
because changing `channel` invalidates the signature, and step 3
rejects a channel the build does not expect.

### Key rotation and revocation

- Rotate by shipping a new application version whose trusted key set
  contains both the old and the new public key, then switching the
  signing step to the new private key, then shipping a later version
  that drops the old public key. Both-key overlap is what makes the
  switch invisible to users.
- Revoke a compromised key by shipping an application version,
  delivered outside the compromised update path where possible (OS
  package, store, or manual download verified by another key), whose
  trusted key set no longer contains that `key_id`. The updater
  cannot revoke its only key by trusting an update signed with that
  same compromised key, so at least two independent trusted keys, or
  an out-of-band delivery channel, are required before signing ships
  to production. This residual bootstrap risk is accepted and stated,
  not hidden.

## Consequences

- A compromised update server or mirror can no longer invent an
  update. The worst it can do is withhold updates or replay an older
  signed manifest, and anti-rollback plus the channel binding limit
  the replay value.
- Releases gain an operational step and a custody burden: a lost
  private key means rotating keys through a shipped application
  update before further signed updates are possible, and a leaked
  private key is a security incident, not a routine rotation.
- The updater gains a signature-verification dependency. Which
  Ed25519 implementation V can use (standard library, vetted binding,
  or a small audited implementation) is an implementation spike that
  must resolve before any code claims this design. This ADR does not
  pick one, and no code here may claim Ed25519 support until unit
  tests with known test vectors pass.
- Manifest producers (release scripts and any future bundler output)
  must emit `key_id` and `signature` consistently. Until they do, a
  signed-only updater would reject every real manifest, so the
  implementation must land signer and verifier together.

## What remains unimplemented

Everything in the Decision section. As of this ADR:

- `UpdateManifest` has no `key_id` or `signature` field and
  `channel` is still unvalidated.
- There is no canonical payload builder, no Ed25519 verification, no
  trusted key set, and no key generation or signing tooling.
- There are no signature test vectors, no rotation or revocation
  mechanism, and no release step signs a manifest.
- The current guarantees remain exactly HTTPS transport, SHA-256
  integrity against the manifest digest, and anti-rollback. Docs and
  release notes must keep calling the updater unsigned until code,
  tests, and a signing step land and raise this area on the maturity
  scale in `STATUS.md`.
