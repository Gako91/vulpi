// Module vulpi.updater provides update-manifest checks for Vulpi.
// An update is offered only when its manifest is well formed, its
// download URL uses HTTPS, it carries a SHA-256 digest, and its
// version is newer than the running version, so a downgrade can
// never be installed by accident or by a hostile manifest.
module updater

import crypto.sha256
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
	// `beta`. It is descriptive only and is not validated.
	channel string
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

// compare_versions compares two semver-ish versions by their numeric
// `MAJOR.MINOR.PATCH` core and returns -1, 0, or 1. Prerelease and
// build suffixes do not change the ordering: a prerelease of a newer
// core still counts as that core version. It returns an error when
// either version is not semver-ish.
pub fn compare_versions(a string, b string) !int {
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
