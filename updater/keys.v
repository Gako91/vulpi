// Ed25519 key generation and JSON manifest signing/verification helpers
// for release tooling (`vulpi update keygen/sign/verify`) per ADR 0008.
// Private keys remain strictly external to the repository.
module updater

import crypto.ed25519
import crypto.rand
import encoding.hex
import x.json2

// KeyPair represents a generated Ed25519 release signing keypair.
pub struct KeyPair {
pub:
	// key_id is the first 8 bytes of SHA-256(public_key) in hex.
	key_id string
	// public_key_hex is the 32-byte raw Ed25519 public key in hex.
	public_key_hex string
	// seed_hex is the 32-byte Ed25519 private seed in hex (keep external!).
	seed_hex string
	// private_key_hex is the 64-byte Ed25519 private key in hex (keep external!).
	private_key_hex string
}

// generate_keypair generates a fresh Ed25519 signing keypair using
// cryptographic randomness (`crypto.rand`).
pub fn generate_keypair() !KeyPair {
	seed := rand.bytes(ed25519.seed_size)!
	priv := ed25519.new_key_from_seed(seed)
	pub_key := priv.public_key()
	pub_hex := hex.encode(pub_key)
	kid := key_id_for_public_key(pub_hex)!
	return KeyPair{
		key_id:          kid
		public_key_hex:  pub_hex
		seed_hex:        hex.encode(seed)
		private_key_hex: hex.encode(priv)
	}
}

// sign_manifest_json parses an `UpdateManifest` JSON document, signs its
// ADR 0008 canonical payload with `private_key_hex`, and returns prettified JSON.
// Top-level `$schema` and optional release metadata fields (`pub_date`,
// `notes`, `platforms`) are preserved if present.
pub fn sign_manifest_json(manifest_json string, private_key_hex string) !string {
	m := json2.decode[UpdateManifest](manifest_json) or {
		return error('updater.keys: invalid manifest JSON: ${err.msg()}')
	}
	signed := sign_manifest(m, private_key_hex)!
	root_any := json2.decode[json2.Any](manifest_json.trim_space()) or {
		return json2.encode(signed, prettify: true, indent_string: '  ')
	}
	mut obj := root_any.as_map().clone()
	obj['version'] = json2.Any(signed.version)
	obj['url'] = json2.Any(signed.url)
	obj['sha256'] = json2.Any(signed.sha256)
	obj['channel'] = json2.Any(signed.channel)
	obj['key_id'] = json2.Any(signed.key_id)
	obj['signature'] = json2.Any(signed.signature)
	return json2.encode(obj, prettify: true, indent_string: '  ')
}

// verify_manifest_json parses a signed `UpdateManifest` JSON document and
// runs `verify_signed` against `current`, `trusted`, and `expected_channel`.
pub fn verify_manifest_json(current string, manifest_json string, trusted map[string]string, expected_channel string) !bool {
	m := json2.decode[UpdateManifest](manifest_json) or {
		return error('updater.keys: invalid manifest JSON: ${err.msg()}')
	}
	return verify_signed(current, m, trusted, expected_channel)
}

// trusted_keys_from_json decodes a `{"<key_id>": "<public_key_hex>"}` JSON map,
// ignoring an optional `"$schema"` key.
pub fn trusted_keys_from_json(raw string) !map[string]string {
	decoded := json2.decode[map[string]string](raw) or {
		return error('updater.keys: invalid trusted keys JSON: ${err.msg()}')
	}
	mut trusted := map[string]string{}
	for kid, pub_hex in decoded {
		if kid == r'$schema' {
			continue
		}
		derived := key_id_for_public_key(pub_hex)!
		if derived != kid {
			return error('updater.keys: key_id "${kid}" does not match public key "${derived}"')
		}
		trusted[kid] = pub_hex
	}
	if trusted.len == 0 {
		return error('updater.keys: trusted keys map must not be empty')
	}
	return trusted
}
