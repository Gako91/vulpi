module updater

// valid_manifest returns a well-formed manifest for `version`.
fn valid_manifest(version string) UpdateManifest {
	return UpdateManifest{
		version: version
		url:     'https://example.com/vulpi-${version}.zip'
		sha256:  'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad'
		channel: 'stable'
	}
}

// test_check_offers_newer_version covers the upgrade path.
fn test_check_offers_newer_version() {
	assert check('1.2.3', valid_manifest('1.2.4'))!
	assert check('1.2.3', valid_manifest('2.0.0'))!
	assert check('0.9.9', valid_manifest('1.0.0'))!
}

// test_check_equal_version_offers_nothing covers the no-op path.
fn test_check_equal_version_offers_nothing() {
	assert !check('1.2.3', valid_manifest('1.2.3'))!
}

// test_check_rejects_downgrade covers anti-rollback denial.
fn test_check_rejects_downgrade() {
	for version in ['1.2.2', '1.1.9', '0.9.0'] {
		check('1.2.3', valid_manifest(version)) or {
			assert err.msg().contains('downgrade')
			continue
		}
		assert false, 'expected downgrade to ${version} to be denied'
	}
}

// test_check_rejects_http_url covers non-HTTPS denial.
fn test_check_rejects_http_url() {
	m := UpdateManifest{
		version: '2.0.0'
		url:     'http://example.com/vulpi-2.0.0.zip'
		sha256:  'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad'
		channel: 'stable'
	}
	check('1.0.0', m) or {
		assert err.msg().contains('https')
		return
	}
	assert false, 'expected http url to be denied'
}

// test_check_rejects_empty_sha256 covers empty-digest denial.
fn test_check_rejects_empty_sha256() {
	m := UpdateManifest{
		version: '2.0.0'
		url:     'https://example.com/vulpi-2.0.0.zip'
		channel: 'stable'
	}
	check('1.0.0', m) or {
		assert err.msg().contains('sha256')
		return
	}
	assert false, 'expected empty sha256 to be denied'
}

// test_check_rejects_bad_versions covers semver-ish denial on both
// the current version and the manifest version.
fn test_check_rejects_bad_versions() {
	check('1.2', valid_manifest('2.0.0')) or {
		assert err.msg().contains('current version')
		check('1.0.0', valid_manifest('two')) or {
			assert err.msg().contains('version')
			return
		}
		assert false, 'expected bad manifest version to be denied'
	}
	assert false, 'expected bad current version to be denied'
}

// test_compare_versions covers numeric semver ordering.
fn test_compare_versions() {
	assert compare_versions('1.2.3', '1.2.3')! == 0
	assert compare_versions('1.2.4', '1.2.3')! == 1
	assert compare_versions('1.2.3', '1.2.4')! == -1
	assert compare_versions('2.0.0', '1.9.9')! == 1
	assert compare_versions('1.0.0', '2.0.0')! == -1
	assert compare_versions('1.2.3-beta.1', '1.2.3')! == 0
}

// test_verify_hash_matches covers SHA-256 hex verification with the
// published digest of "abc" and of the empty input.
fn test_verify_hash_matches() {
	assert verify_hash('abc'.bytes(), 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad')
	assert verify_hash('abc'.bytes(), 'BA7816BF8F01CFEA414140DE5DAE2223B00361A396177A9CB410FF61F20015AD')
	assert verify_hash([]u8{}, 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855')
}

// test_verify_hash_rejects_mismatch covers wrong, empty, and
// non-hex expected digests.
fn test_verify_hash_rejects_mismatch() {
	assert !verify_hash('abc'.bytes(), 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855')
	assert !verify_hash('abd'.bytes(), 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad')
	assert !verify_hash('abc'.bytes(), '')
	assert !verify_hash('abc'.bytes(), 'not-hex')
}
