// Module vulpi.updater provides update-manifest checks for Vulpi.
// An update is offered only when its manifest is well formed, its
// download URL uses HTTPS, it carries a SHA-256 digest, and its
// version is newer than the running version, so a downgrade can
// never be installed by accident or by a hostile manifest.
// `check` is the legacy unsigned path. `check_signed` (backed by
// `verify_signed`) is the fail-closed signed path from ADR 0008: it
// additionally requires a known `key_id`, a valid Ed25519 signature
// over `canonical_payload`, and an exact channel match, in that
// order, before the anti-rollback comparison. Private keys are
// never stored here; `sign_manifest` takes one in, for offline
// release tooling and tests only.
module updater

import crypto.ed25519
import crypto.sha256
import encoding.base64
import encoding.hex

// UpdateManifest describes one available update.
pub struct UpdateManifest {
pub:
	// version is the version the update installs, in semver-ish
	// `MAJOR.MINOR.PATCH` form.
	version string
	// url is the download URL of the update artifact. It must use
	// the `https` scheme; plain HTTP is rejected.
	url string
	// sha256 is the expected hex SHA-256 digest of the artifact.
	// It must not be empty, and `verify_hash` checks artifacts
	// against it before installation.
	sha256 string
	// channel names the release channel, for example `stable` or
	// `beta`. The unsigned `check` does not validate it; the signed
	// path requires it to equal the expected channel and binds it
	// into the signed payload.
	channel string
	// key_id names the trusted public key that signed this
	// manifest: hex of the first 8 bytes of the SHA-256 of the raw
	// public key. Empty on unsigned manifests.
	key_id string
	// signature is the base64 Ed25519 signature over
	// `canonical_payload(manifest)`. Empty on unsigned manifests.
	signature string
}

// check reports whether `manifest` offers an update over `current`.
// It returns true when the manifest version is newer than `current`,
// and false when both versions are equal. It returns an error when
// either version is not semver-ish, when the manifest version is
// older than `current` (downgrade, rejected for anti-rollback), when
// the URL does not use HTTPS, or when the SHA-256 digest is empty.
pub fn check(current string, manifest UpdateManifest) !bool {
	if !is_semver(current) {
		return error('current version "${current}" is not semver-ish (want MAJOR.MINOR.PATCH)')
	}
	manifest.validate()!
	cmp := compare_versions(manifest.version, current)!
	if cmp < 0 {
		return error('downgrade denied: update version ${manifest.version} is older than current version ${current}')
	}
	return cmp > 0
}

// canonical_payload returns the exact ADR 0008 signed byte string
// for `manifest`, as UTF-8 text with a trailing newline. The digest
// is lowercased so manifest casing cannot split the signed form.
pub fn canonical_payload(manifest UpdateManifest) string {
	return 'vulpi-update-manifest-v1\nversion=${manifest.version}\nsha256=${manifest.sha256.trim_space().to_lower()}\nchannel=${manifest.channel}\n'
}

// key_id_for_public_key derives the `key_id` for a hex-encoded raw
// Ed25519 public key: hex of the first 8 bytes of its SHA-256.
pub fn key_id_for_public_key(public_key_hex string) !string {
	raw := hex.decode(public_key_hex.trim_space()) or {
		return error('public key is not valid hex')
	}
	if raw.len != ed25519.public_key_size {
		return error('public key must be ${ed25519.public_key_size} bytes, got ${raw.len}')
	}
	digest := sha256.sum(raw)
	return hex.encode(digest[..8])
}

// sign_manifest returns a copy of `manifest` with `key_id` and
// `signature` set, signed with `private_key_hex`. The key is a hex
// 32-byte Ed25519 seed or a hex 64-byte private key, passed in by
// offline release tooling; it is never stored by this module.
pub fn sign_manifest(manifest UpdateManifest, private_key_hex string) !UpdateManifest {
	manifest.validate()!
	raw := hex.decode(private_key_hex.trim_space()) or {
		return error('private key is not valid hex')
	}
	priv := if raw.len == ed25519.seed_size {
		ed25519.new_key_from_seed(raw)
	} else if raw.len == ed25519.private_key_size {
		ed25519.PrivateKey(raw)
	} else {
		return error('private key must be a ${ed25519.seed_size}-byte seed or ${ed25519.private_key_size}-byte key, got ${raw.len} bytes')
	}
	public_key_hex := hex.encode(priv.public_key())
	sig := ed25519.sign(priv, canonical_payload(manifest).bytes())!
	return UpdateManifest{
		version:   manifest.version
		url:       manifest.url
		sha256:    manifest.sha256
		channel:   manifest.channel
		key_id:    key_id_for_public_key(public_key_hex)!
		signature: base64.encode(sig)
	}
}

// verify_signed is the fail-closed signed check from ADR 0008, in
// ADR order: validate, non-empty key_id/signature, channel equality,
// known key, Ed25519 verification, then anti-rollback. It returns
// true for a newer version and false for an equal version, like
// `check`. `trusted` maps key_id to hex-encoded raw public keys and
// must come from the shipped app, never from the update server.
pub fn verify_signed(current string, manifest UpdateManifest, trusted map[string]string, expected_channel string) !bool {
	if !is_semver(current) {
		return error('current version "${current}" is not semver-ish (want MAJOR.MINOR.PATCH)')
	}
	manifest.validate()!
	if manifest.key_id.trim_space() == '' {
		return error('update key_id must not be empty')
	}
	if manifest.signature.trim_space() == '' {
		return error('update signature must not be empty')
	}
	if manifest.channel != expected_channel {
		return error('update channel "${manifest.channel}" does not match expected channel "${expected_channel}"')
	}
	public_key_hex := trusted[manifest.key_id] or {
		return error('unknown key_id "${manifest.key_id}"')
	}
	derived := key_id_for_public_key(public_key_hex) or {
		return error('trusted public key for key_id "${manifest.key_id}" is invalid: ${err.msg()}')
	}
	if derived != manifest.key_id {
		return error('unknown key_id "${manifest.key_id}": trusted key derives "${derived}"')
	}
	public_raw := hex.decode(public_key_hex.trim_space()) or {
		return error('trusted public key for key_id "${manifest.key_id}" is not valid hex')
	}
	sig := base64.decode_strict(manifest.signature.trim_space()) or {
		return error('update signature is not valid base64')
	}
	ok := ed25519.verify(ed25519.PublicKey(public_raw), canonical_payload(manifest).bytes(),
		sig) or { return error('signature verification failed: ${err.msg()}') }
	if !ok {
		return error('signature verification failed for key_id "${manifest.key_id}"')
	}
	cmp := compare_versions(manifest.version, current)!
	if cmp < 0 {
		return error('downgrade denied: update version ${manifest.version} is older than current version ${current}')
	}
	return cmp > 0
}

// check_signed is the fail-closed signed entry point: an alias of
// `verify_signed`, kept so call sites read as signed-vs-unsigned
// against the legacy unsigned `check`. Prefer this for releases.
pub fn check_signed(current string, manifest UpdateManifest, trusted map[string]string, expected_channel string) !bool {
	return verify_signed(current, manifest, trusted, expected_channel)
}

// validate reports whether the manifest itself is well formed.
// It denies a version that is not semver-ish, a URL that does not
// use HTTPS, and an empty SHA-256 digest.
pub fn (m UpdateManifest) validate() ! {
	if !is_semver(m.version) {
		return error('update version "${m.version}" is not semver-ish (want MAJOR.MINOR.PATCH)')
	}
	if !m.url.starts_with('https://') || m.url.len == 'https://'.len {
		return error('update url "${m.url}" must use https')
	}
	if m.sha256.trim_space() == '' {
		return error('update sha256 must not be empty')
	}
}

// verify_hash reports whether the SHA-256 digest of `data` equals
// `expected` as a hex string. The comparison ignores case and
// surrounding whitespace in `expected`; an empty or non-hex expected
// value never matches.
pub fn verify_hash(data []u8, expected string) bool {
	want := expected.trim_space().to_lower()
	if want == '' {
		return false
	}
	digest := sha256.sum(data)
	return hex.encode(digest) == want
}

// compare_versions compares two semver-ish versions according to SemVer 2.0.0
// precedence and returns -1, 0, or 1. Numeric `MAJOR.MINOR.PATCH` cores
// are compared first, prerelease versions sort before their corresponding
// normal version (`1.0.0-alpha.1 < 1.0.0-beta.1 < 1.0.0-rc.1 < 1.0.0`),
// and `+build` metadata is ignored for ordering. It returns an error when
// either version is not semver-ish.
pub fn compare_versions(a string, b string) !int {
	if !is_semver(a) {
		return error('version "${a}" is not semver-ish')
	}
	if !is_semver(b) {
		return error('version "${b}" is not semver-ish')
	}
	pa := parse_core(a) or { return error('version "${a}" is not semver-ish') }
	pb := parse_core(b) or { return error('version "${b}" is not semver-ish') }
	for i in 0 .. 3 {
		if pa[i] < pb[i] {
			return -1
		}
		if pa[i] > pb[i] {
			return 1
		}
	}
	pre_a := extract_prerelease(a)
	pre_b := extract_prerelease(b)
	if pre_a == '' && pre_b == '' {
		return 0
	}
	if pre_a == '' {
		return 1
	}
	if pre_b == '' {
		return -1
	}
	return compare_prerelease(pre_a, pre_b)
}

// extract_prerelease returns the `-prerelease` portion of `version` without
// `+build` metadata, or empty if none is present.
fn extract_prerelease(version string) string {
	mut core := version
	if plus := core.index('+') {
		core = core[..plus]
	}
	if dash := core.index('-') {
		return core[dash + 1..]
	}
	return ''
}

// compare_prerelease compares two dot-separated SemVer 2.0.0 prerelease
// strings and returns -1, 0, or 1.
fn compare_prerelease(a string, b string) int {
	parts_a := a.split('.')
	parts_b := b.split('.')
	limit := if parts_a.len < parts_b.len { parts_a.len } else { parts_b.len }
	for i in 0 .. limit {
		pa := parts_a[i]
		pb := parts_b[i]
		if pa == pb {
			continue
		}
		num_a := is_all_digits(pa)
		num_b := is_all_digits(pb)
		if num_a && num_b {
			cmp := compare_numeric_strings(pa, pb)
			if cmp != 0 {
				return cmp
			}
			continue
		}
		if num_a != num_b {
			return if num_a { -1 } else { 1 }
		}
		return if pa < pb { -1 } else { 1 }
	}
	if parts_a.len < parts_b.len {
		return -1
	}
	if parts_a.len > parts_b.len {
		return 1
	}
	return 0
}

// is_all_digits reports whether `s` is non-empty and contains only ASCII digits.
fn is_all_digits(s string) bool {
	if s.len == 0 {
		return false
	}
	for ch in s {
		if ch < `0` || ch > `9` {
			return false
		}
	}
	return true
}

// compare_numeric_strings compares two non-negative ASCII integer strings.
fn compare_numeric_strings(a string, b string) int {
	ta := a.trim_left('0')
	tb := b.trim_left('0')
	if ta.len < tb.len {
		return -1
	}
	if ta.len > tb.len {
		return 1
	}
	if ta < tb {
		return -1
	}
	if ta > tb {
		return 1
	}
	return 0
}

// is_semver reports whether `version` is semver-ish: three numeric
// dot-separated components, with an optional `-prerelease` suffix of
// dot-separated alphanumeric or hyphen parts and an optional `+build`
// suffix of the same form.
pub fn is_semver(version string) bool {
	parse_core(version) or { return false }
	// Validate any prerelease or build suffix as well.
	mut core := version
	if plus := core.index('+') {
		if !is_dot_parts(core[plus + 1..]) {
			return false
		}
		core = core[..plus]
	}
	if dash := core.index('-') {
		if !is_dot_parts(core[dash + 1..]) {
			return false
		}
	}
	return true
}

// parse_core returns the numeric MAJOR, MINOR, and PATCH components
// of a semver-ish version, ignoring any suffix.
fn parse_core(version string) ?[]int {
	mut core := version
	if plus := core.index('+') {
		core = core[..plus]
	}
	if dash := core.index('-') {
		core = core[..dash]
	}
	parts := core.split('.')
	if parts.len != 3 {
		return none
	}
	mut numbers := []int{cap: 3}
	for part in parts {
		if part == '' {
			return none
		}
		for ch in part {
			if ch < `0` || ch > `9` {
				return none
			}
		}
		numbers << part.int()
	}
	return numbers
}

// is_dot_parts reports whether `value` is a non-empty dot-separated
// list of non-empty alphanumeric or hyphen parts.
fn is_dot_parts(value string) bool {
	if value == '' {
		return false
	}
	for part in value.split('.') {
		if part == '' {
			return false
		}
		for ch in part {
			is_digit := ch >= `0` && ch <= `9`
			is_lower := ch >= `a` && ch <= `z`
			is_upper := ch >= `A` && ch <= `Z`
			if !is_digit && !is_lower && !is_upper && ch != `-` {
				return false
			}
		}
	}
	return true
}
