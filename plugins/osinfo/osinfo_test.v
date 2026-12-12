module osinfo

import os

// test_info_matches_host covers info() against the standard library.
fn test_info_matches_host() {
	got := info()
	$if linux {
		assert got.os_name == 'linux'
		assert is_linux()
		assert !is_macos()
		assert !is_windows()
	}
	assert got.os_name == os_name()
	assert got.arch == arch()
	assert got.arch != ''
	assert got.home_dir == os.home_dir()
	assert got.temp_dir == os.temp_dir()
}

// test_env covers environment lookup for set and unset variables.
fn test_env() {
	os.setenv('VULPI_OSINFO_TEST', 'present', true)
	assert env('VULPI_OSINFO_TEST') == 'present'
	assert env('VULPI_OSINFO_TEST_UNSET_9F3A') == ''
}
