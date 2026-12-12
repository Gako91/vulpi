module capabilities

// test_check_allows_granted_capability covers the allow path.
fn test_check_allows_granted_capability() {
	mut set := new_permission_set()
	set.grant(Capability{
		window:  'main'
		command: 'fs.read'
		scopes:  ['https://localhost']
	})
	assert set.check_at('fs.read', 'main', 'https://localhost', 100)
}

// test_check_denies_by_default covers deny-by-default on an empty set.
fn test_check_denies_by_default() {
	set := new_permission_set()
	assert !set.check_at('fs.read', 'main', 'https://localhost', 100)
	assert !set.check('fs.read', 'main', 'https://localhost')
}

// test_check_denies_ungranted_command covers deny-by-default for a
// command that was never granted.
fn test_check_denies_ungranted_command() {
	mut set := new_permission_set()
	set.grant(Capability{
		window:  'main'
		command: 'fs.read'
	})
	assert !set.check_at('fs.write', 'main', '', 100)
	assert !set.check_at('fs.read', 'other', '', 100)
	assert !set.check_at('fs.read', 'main', 'https://evil.example', 100)
}

// test_check_deny_overrides_allow covers deny-overrides.
fn test_check_deny_overrides_allow() {
	mut set := new_permission_set()
	set.grant(Capability{
		window:  '*'
		command: '*'
	})
	set.revoke(Capability{
		window:  'main'
		command: 'fs.read'
	})
	assert !set.check_at('fs.read', 'main', '', 100)
	assert set.check_at('fs.read', 'other', '', 100)
}

// test_check_expired_capability_denies covers expiry.
fn test_check_expired_capability_denies() {
	mut set := new_permission_set()
	set.grant(Capability{
		window:  'main'
		command: 'fs.read'
		expires: 50
	})
	assert set.check_at('fs.read', 'main', '', 49)
	assert !set.check_at('fs.read', 'main', '', 50)
	assert !set.check_at('fs.read', 'main', '', 51)
}

// test_is_path_allowed_inside_scope covers an in-scope path.
fn test_is_path_allowed_inside_scope() {
	assert is_path_allowed(['data'], 'data/file.txt')
	assert is_path_allowed(['data', 'cache'], 'cache/a/b.txt')
	assert is_path_allowed(['data'], 'data/./file.txt')
	assert !is_path_allowed(['data'], 'other/file.txt')
	assert !is_path_allowed([], 'data/file.txt')
}

// test_is_path_allowed_denies_traversal covers traversal denial.
fn test_is_path_allowed_denies_traversal() {
	assert !is_path_allowed(['data'], '../secret.txt')
	assert !is_path_allowed(['data'], 'data/../secret.txt')
	assert !is_path_allowed(['data'], 'data/../../secret.txt')
	assert !is_path_allowed(['data'], '..\\secret.txt')
	assert !is_path_allowed(['..'], 'data/file.txt')
}

// test_check_path_scoped covers the combined command and path check.
fn test_check_path_scoped() {
	mut set := new_permission_set()
	set.grant(Capability{
		window:  'main'
		command: 'fs.read'
		scopes:  ['data']
	})
	assert set.check_path_at('fs.read', 'main', 'data', 'data/file.txt', 100)
	assert !set.check_path_at('fs.read', 'main', 'data', 'data/../secret.txt', 100)
	assert !set.check_path_at('fs.read', 'main', 'data', 'other/file.txt', 100)
	assert !set.check_path_at('fs.write', 'main', 'data', 'data/file.txt', 100)
}

// test_clean_path covers pure string path cleaning.
fn test_clean_path() {
	assert clean_path('data//a/./b.txt')! == 'data/a/b.txt'
	clean_path('../secret.txt') or {
		assert err.msg().contains('traversal')
		return
	}
	assert false, 'expected traversal error'
}
