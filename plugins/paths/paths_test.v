module paths

import os
import vulpi.plugins.fs

// test_path_resolver_and_resource_containment verifies all standard dirs and traversal denial.
fn test_path_resolver_and_resource_containment() {
	mut res := new_path_resolver('vulpi-test-app')
	assert res.app_data_dir().contains('vulpi-test-app')
	assert res.app_config_dir().contains('vulpi-test-app')
	assert res.app_cache_dir().contains('vulpi-test-app')
	assert res.app_log_dir().contains('vulpi-test-app')
	assert res.home_dir() != ''
	assert res.temp_dir() != ''
	assert res.executable_dir() != ''
	assert res.resource_dir() != ''

	custom := PathResolver{
		root_config:    fs.RootConfig{
			app_id:       'demo'
			resource_dir: '/opt/demo/resources'
		}
		executable_dir: '/opt/demo/bin'
	}
	assert custom.resolve_resource('icons/app.png')! == os.join_path('/opt/demo/resources',
		'icons/app.png')

	for bad in ['../secret', '/etc/passwd', 'a\x00b'] {
		mut denied := false
		custom.resolve_resource(bad) or { denied = true }
		assert denied, 'expected resource traversal denial for "${bad}"'
	}
}
