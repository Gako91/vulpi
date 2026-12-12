module bundler

// valid_config returns a well-formed package configuration.
fn valid_config() PackageConfig {
	return PackageConfig{
		name:        'my-app'
		version:     '1.2.3'
		binary:      'build/my-app'
		icon:        'assets/my-app.png'
		description: 'My test application'
	}
}

// test_validate_accepts_valid_config covers the happy path.
fn test_validate_accepts_valid_config() {
	valid_config().validate()!
	PackageConfig{
		name:    'my_app2'
		version: '0.1.0-beta.1+build.5'
		binary:  'my_app2'
	}.validate()!
}

// test_desktop_entry_content covers entry generation.
fn test_desktop_entry_content() {
	entry := valid_config().desktop_entry()!
	assert entry.starts_with('[Desktop Entry]\n')
	assert entry.contains('Type=Application\n')
	assert entry.contains('Name=my-app\n')
	assert entry.contains('Comment=My test application\n')
	assert entry.contains('Exec=my-app\n')
	assert entry.contains('Icon=my-app\n')
	assert entry.contains('Terminal=false\n')
	assert entry.contains('Categories=Utility;\n')
	assert entry.ends_with('\n')
	assert !entry.contains('build/')
}

// test_desktop_entry_without_optional_fields covers icon and
// description omission.
fn test_desktop_entry_without_optional_fields() {
	cfg := PackageConfig{
		name:    'tool'
		version: '2.0.0'
		binary:  'tool'
	}
	entry := cfg.desktop_entry()!
	assert !entry.contains('Icon=')
	assert !entry.contains('Comment=')
	assert entry.contains('Exec=tool\n')
}

// test_desktop_entry_rejects_invalid_config covers validation
// being applied before generation.
fn test_desktop_entry_rejects_invalid_config() {
	cfg := PackageConfig{
		name:    'Bad Name'
		version: '1.0.0'
		binary:  'app'
	}
	cfg.desktop_entry() or {
		assert err.msg().contains('name')
		return
	}
	assert false, 'expected invalid name to be denied'
}

// test_validate_rejects_bad_names covers bad-name denial.
fn test_validate_rejects_bad_names() {
	for name in ['', 'MyApp', '1app', '-app', 'my app', 'my/app', 'my.app', 'my..app', '../app'] {
		cfg := PackageConfig{
			name:    name
			version: '1.0.0'
			binary:  'app'
		}
		cfg.validate() or { continue }
		assert false, 'expected name "${name}" to be denied'
	}
}

// test_validate_rejects_bad_versions covers bad-version denial.
fn test_validate_rejects_bad_versions() {
	for version in ['', '1', '1.2', '1.2.3.4', 'v1.2.3', 'one.two.three', '1..3', '1.2.x'] {
		cfg := PackageConfig{
			name:    'app'
			version: version
			binary:  'app'
		}
		cfg.validate() or { continue }
		assert false, 'expected version "${version}" to be denied'
	}
}

// test_validate_rejects_absolute_and_traversal_paths covers path
// denial for both binary and icon.
fn test_validate_rejects_absolute_and_traversal_paths() {
	for binary in ['', '/usr/bin/app', '/app', '../app', 'build/../app', 'build/../../app', '~/app',
		'C:\\app', 'build\\app'] {
		cfg := PackageConfig{
			name:    'app'
			version: '1.0.0'
			binary:  binary
		}
		cfg.validate() or { continue }
		assert false, 'expected binary "${binary}" to be denied'
	}
	for icon in ['/tmp/icon.png', '../icon.png', 'assets/../icon.png', '~/.local/icon.png'] {
		cfg := PackageConfig{
			name:    'app'
			version: '1.0.0'
			binary:  'app'
			icon:    icon
		}
		cfg.validate() or { continue }
		assert false, 'expected icon "${icon}" to be denied'
	}
}

// test_validate_rejects_bad_icon_and_description covers the
// remaining field denials.
fn test_validate_rejects_bad_icon_and_description() {
	PackageConfig{
		name:    'app'
		version: '1.0.0'
		binary:  'app'
		icon:    'assets/icon.gif'
	}.validate() or {
		assert err.msg().contains('icon')
		PackageConfig{
			name:        'app'
			version:     '1.0.0'
			binary:      'app'
			description: 'line one\nline two'
		}.validate() or {
			assert err.msg().contains('description')
			return
		}
		assert false, 'expected multiline description to be denied'
	}
	assert false, 'expected gif icon to be denied'
}

// test_bundle_plan covers the planned file list.
fn test_bundle_plan() {
	plan := valid_config().bundle_plan()!
	assert plan == ['bin/my-app', 'share/applications/my-app.desktop',
		'share/icons/hicolor/256x256/apps/my-app.png']
	for file in plan {
		assert !file.starts_with('/')
		assert !file.contains('..')
	}
}

// test_bundle_plan_without_icon covers the icon-free plan.
fn test_bundle_plan_without_icon() {
	cfg := PackageConfig{
		name:    'tool'
		version: '2.0.0'
		binary:  'dist/tool'
	}
	plan := cfg.bundle_plan()!
	assert plan == ['bin/tool', 'share/applications/tool.desktop']
}

// test_bundle_plan_rejects_invalid_config covers validation
// being applied before planning.
fn test_bundle_plan_rejects_invalid_config() {
	cfg := PackageConfig{
		name:    'app'
		version: '1.0.0'
		binary:  '/usr/bin/app'
	}
	cfg.bundle_plan() or {
		assert err.msg().contains('binary')
		return
	}
	assert false, 'expected absolute binary to be denied'
}
