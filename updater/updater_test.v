module updater

import crypto.ed25519
import encoding.hex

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

// RFC 8032 section 7.1 TEST 2 key material, reused across signed tests.
const test_seed_hex = '4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb'
const test_public_hex = '3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c'
const test_key_id = '39f713d0a644253f'

fn trusted_map() map[string]string {
	return {
		test_key_id: test_public_hex
	}
}

fn signed_manifest(version string) UpdateManifest {
	return sign_manifest(valid_manifest(version), test_seed_hex) or { panic(err) }
}

// test_ed25519_rfc8032_known_answer checks the V stdlib against a
// published RFC 8032 vector (TEST 2: one-byte message 0x72).
fn test_ed25519_rfc8032_known_answer() {
	seed := hex.decode(test_seed_hex) or { panic(err) }
	priv := ed25519.new_key_from_seed(seed)
	assert hex.encode(priv.public_key()) == test_public_hex
	msg := hex.decode('72') or { panic(err) }
	sig := hex.decode('92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00') or {
		panic(err)
	}
	assert ed25519.sign(priv, msg) or { panic(err) } == sig
	assert ed25519.verify(priv.public_key(), msg, sig) or { panic(err) }
	assert key_id_for_public_key(test_public_hex) or { panic(err) } == test_key_id
}

// test_canonical_payload_exact pins the ADR byte string.
fn test_canonical_payload_exact() {
	m := UpdateManifest{
		version: '1.2.4'
		url:     'https://example.com/x.zip'
		sha256:  'BA7816BF8F01CFEA414140DE5DAE2223B00361A396177A9CB410FF61F20015AD'
		channel: 'stable'
	}
	assert canonical_payload(m) == 'vulpi-update-manifest-v1\nversion=1.2.4\nsha256=ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad\nchannel=stable\n'
}

// test_sign_then_verify_round_trip covers the happy signed path.
fn test_sign_then_verify_round_trip() {
	signed := signed_manifest('1.2.4')
	assert signed.key_id == test_key_id
	assert signed.signature != ''
	assert verify_signed('1.2.3', signed, trusted_map(), 'stable')!
	assert check_signed('1.2.3', signed, trusted_map(), 'stable')!
	assert !verify_signed('1.2.4', signed, trusted_map(), 'stable')!
}

// test_verify_signed_rejects_tampered_payload mutates signed fields.
fn test_verify_signed_rejects_tampered_payload() {
	base := signed_manifest('1.2.4')
	tampered := UpdateManifest{
		version:   base.version
		url:       base.url
		sha256:    'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855'
		channel:   base.channel
		key_id:    base.key_id
		signature: base.signature
	}
	verify_signed('1.2.3', tampered, trusted_map(), 'stable') or {
		assert err.msg().contains('signature')
		retitled := UpdateManifest{
			version:   '1.2.5'
			url:       base.url
			sha256:    base.sha256
			channel:   base.channel
			key_id:    base.key_id
			signature: base.signature
		}
		verify_signed('1.2.3', retitled, trusted_map(), 'stable') or {
			assert err.msg().contains('signature')
			return
		}
		assert false, 'expected retitled version to be denied'
	}
	assert false, 'expected tampered sha256 to be denied'
}

// test_verify_signed_rejects_unknown_key covers an untrusted key_id.
fn test_verify_signed_rejects_unknown_key() {
	base := signed_manifest('1.2.4')
	signed := UpdateManifest{
		version:   base.version
		url:       base.url
		sha256:    base.sha256
		channel:   base.channel
		key_id:    '0000000000000000'
		signature: base.signature
	}
	verify_signed('1.2.3', signed, trusted_map(), 'stable') or {
		assert err.msg().contains('unknown key_id')
		return
	}
	assert false, 'expected unknown key to be denied'
}

// test_verify_signed_rejects_wrong_channel covers channel binding.
fn test_verify_signed_rejects_wrong_channel() {
	signed := signed_manifest('1.2.4')
	verify_signed('1.2.3', signed, trusted_map(), 'beta') or {
		assert err.msg().contains('channel')
		return
	}
	assert false, 'expected wrong channel to be denied'
}

// test_verify_signed_rejects_downgrade covers signed anti-rollback.
fn test_verify_signed_rejects_downgrade() {
	signed := signed_manifest('1.2.2')
	verify_signed('1.2.3', signed, trusted_map(), 'stable') or {
		assert err.msg().contains('downgrade')
		return
	}
	assert false, 'expected signed downgrade to be denied'
}

// test_verify_signed_rejects_unsigned covers empty key/signature.
fn test_verify_signed_rejects_unsigned() {
	verify_signed('1.2.3', valid_manifest('1.2.4'), trusted_map(), 'stable') or {
		assert err.msg().contains('key_id')
		return
	}
	assert false, 'expected unsigned manifest to be denied'
}

// test_verify_hash_rejects_mismatch covers wrong, empty, and
// non-hex expected digests.
fn test_verify_hash_rejects_mismatch() {
	assert !verify_hash('abc'.bytes(), 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855')
	assert !verify_hash('abd'.bytes(), 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad')
	assert !verify_hash('abc'.bytes(), '')
	assert !verify_hash('abc'.bytes(), 'not-hex')
}
