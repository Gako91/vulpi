module plugins

// test_validate_accepts_valid_manifest covers the happy path.
fn test_validate_accepts_valid_manifest() {
	m := Manifest{
		name:         'example'
		version:      '1.2.3'
		capabilities: ['fs.read', 'net.fetch']
		trusted:      true
	}
	m.validate()!
	assert m.trusted
	assert m.declares('fs.read')
}

// test_validate_denies_empty_name covers empty-name denial.
fn test_validate_denies_empty_name() {
	for name in ['', '   '] {
		m := Manifest{
			name:    name
			version: '1.0.0'
		}
		m.validate() or {
			assert err.msg().contains('name')
			continue
		}
		assert false, 'expected empty name to be denied'
	}
}

// test_validate_denies_bad_version covers semver-ish denial.
fn test_validate_denies_bad_version() {
	for version in ['', '1', '1.2', '1.2.3.4', 'a.b.c', '1..2', '1.2.x', 'v1.2.3'] {
		m := Manifest{
			name:    'example'
			version: version
		}
		m.validate() or {
			assert err.msg().contains('version')
			continue
		}
		assert false, 'expected version ${version} to be denied'
	}
	for version in ['0.0.0', '1.2.3', '10.20.30', '1.2.3-beta.1', '1.2.3+build.5'] {
		Manifest{
			name:    'example'
			version: version
		}.validate()!
	}
}

// test_validate_denies_empty_capability covers capability declaration.
fn test_validate_denies_empty_capability() {
	m := Manifest{
		name:         'example'
		version:      '1.0.0'
		capabilities: ['fs.read', '']
	}
	m.validate() or {
		assert err.msg().contains('capability')
		return
	}
	assert false, 'expected empty capability to be denied'
}

// test_require_capability_denies_undeclared covers undeclared denial.
fn test_require_capability_denies_undeclared() {
	m := Manifest{
		name:         'example'
		version:      '1.0.0'
		capabilities: ['fs.read']
	}
	m.require_capability('fs.read')!
	assert !m.declares('fs.write')
	m.require_capability('fs.write') or {
		assert err.msg().contains('does not declare')
		return
	}
	assert false, 'expected undeclared capability to be denied'
}

// test_registry_register_and_get covers registration and lookup.
fn test_registry_register_and_get() {
	mut r := new_registry()
	assert r.len() == 0
	assert !r.has('example')
	r.register(Manifest{
		name:         'example'
		version:      '1.0.0'
		capabilities: ['fs.read']
	})!
	assert r.len() == 1
	assert r.has('example')
	got := r.get('example')!
	assert got.version == '1.0.0'
	assert got.declares('fs.read')
	assert !got.trusted
}

// test_registry_denies_duplicate covers duplicate denial.
fn test_registry_denies_duplicate() {
	mut r := new_registry()
	r.register(Manifest{
		name:    'example'
		version: '1.0.0'
	})!
	r.register(Manifest{
		name:    'example'
		version: '2.0.0'
	}) or {
		assert err.msg().contains('already registered')
		assert r.len() == 1
		return
	}
	assert false, 'expected duplicate registration to be denied'
}

// test_registry_denies_invalid_and_missing covers invalid manifests
// and lookups of plugins that were never registered.
fn test_registry_denies_invalid_and_missing() {
	mut r := new_registry()
	r.register(Manifest{
		name:    ''
		version: '1.0.0'
	}) or {
		assert r.len() == 0
		r.get('missing') or {
			assert err.msg().contains('not registered')
			return
		}
		assert false, 'expected missing plugin lookup to fail'
	}
	assert false, 'expected invalid manifest to be denied'
}
