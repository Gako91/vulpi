// Native credential storage for explicit, application-owned secrets.
module webview

// CredentialStore identifies the host application's credential namespace.
pub struct CredentialStore {
pub:
	// app_id is a stable application identifier, such as com.example.app.
	app_id string
}

// CredentialValue distinguishes a missing credential from an empty secret.
pub struct CredentialValue {
pub:
	// found indicates whether a credential exists.
	found bool
	// value contains the secret as UTF-8 text.
	value string
}

fn validate_credential_identifier(value string) ! {
	if value == '' || value.len > 128 {
		return error('secure storage: invalid credential identifier length')
	}
	for ch in value {
		if !((ch >= `a` && ch <= `z`) || (ch >= `A` && ch <= `Z`) || (ch >= `0` && ch <= `9`) || ch == `_` || ch == `-` || ch == `.`) {
			return error('secure storage: invalid credential identifier')
		}
	}
}

fn (store CredentialStore) validate(key string) ! {
	validate_credential_identifier(store.app_id)!
	validate_credential_identifier(key)!
}

// set stores a text credential in the OS vault, replacing an existing
// entry. No plaintext file or fallback is used. The host owns the key.
pub fn (store CredentialStore) set(key string, value string) ! {
	store.validate(key)!
	if value.contains('\0') || value.len > 2048 {
		return error('secure storage: secret exceeds limit or contains NUL')
	}
	$if linux || darwin || windows || android {
		native_credential_set(store.app_id, key, value)!
	} $else {
		return unsupported_error('secure storage')
	}
}

// get explicitly retrieves one app-owned credential from the OS vault.
pub fn (store CredentialStore) get(key string) !CredentialValue {
	store.validate(key)!
	$if linux || darwin || windows || android {
		return native_credential_get(store.app_id, key)
	} $else {
		return unsupported_error('secure storage')
	}
}

// delete removes one app-owned credential; a missing entry is harmless.
pub fn (store CredentialStore) delete(key string) ! {
	store.validate(key)!
	$if linux || darwin || windows || android {
		native_credential_delete(store.app_id, key)!
	} $else {
		return unsupported_error('secure storage')
	}
}
