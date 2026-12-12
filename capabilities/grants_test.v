module capabilities

import os

// test_grant_registry_modes_expiry_and_webview_scoping verifies GrantRegistry lifecycle.
fn test_grant_registry_modes_expiry_and_webview_scoping() {
	mut reg := new_grant_registry()
	g_read := reg.grant_at(GrantRequest{
		path:       '/tmp/app/song.mp3'
		mode:       .read
		webview_id: 'player'
		expires_at: 2000
	}, 1000)!
	assert g_read.id != ''
	assert reg.check_at('/tmp/app/song.mp3', .read, 'player', 1500)
	assert !reg.check_at('/tmp/app/song.mp3', .write, 'player', 1500)
	assert !reg.check_at('/tmp/app/song.mp3', .read, 'other', 1500)
	assert !reg.check_at('/tmp/app/song.mp3', .read, '', 1500)
	// Expired grant fails closed.
	assert !reg.check_at('/tmp/app/song.mp3', .read, 'player', 2000)

	// Directory grant covers descendants and blocks traversal.
	_ := reg.grant_at(GrantRequest{
		path: '/tmp/media'
		mode: .dir
	}, 1000)!
	assert reg.check_at('/tmp/media/sub/clip.mp4', .read, 'any', 1500)
	assert reg.check_at('/tmp/media/sub/clip.mp4', .write, 'any', 1500)
	assert !reg.check_at('/tmp/media/../secret.txt', .read, 'any', 1500)

	// Revocation by id and by webview.
	assert reg.revoke(g_read.id)
	assert !reg.check_at('/tmp/app/song.mp3', .read, 'player', 1500)
	_ := reg.grant_at(GrantRequest{ path: '/tmp/w1.txt', mode: .read, webview_id: 'wv1' },
		1000)!
	assert reg.revoke_webview('wv1') == 1
	assert !reg.check_at('/tmp/w1.txt', .read, 'wv1', 1500)
}

// test_grant_registry_persistence_and_windows_paths verifies save/load and Windows paths.
fn test_grant_registry_persistence_and_windows_paths() {
	assert clean_grant_path('C:\\Users\\Alice\\movie.mkv')! == 'C:/Users/Alice/movie.mkv'
	tmp_dir := os.join_path(os.temp_dir(), 'vulpi_grants_test_${os.getpid()}')
	os.rmdir_all(tmp_dir) or {}
	os.mkdir_all(tmp_dir)!
	defer { os.rmdir_all(tmp_dir) or {} }

	store_path := os.join_path(tmp_dir, 'grants.json')
	mut reg := new_grant_registry()
	_ := reg.grant(GrantRequest{
		path:       '/tmp/persist.txt'
		mode:       .read_write
		persistent: true
	})!
	_ := reg.grant(GrantRequest{
		path:       '/tmp/temp.txt'
		mode:       .read
		persistent: false
	})!
	reg.save_persistent(store_path)!

	mut reg2 := new_grant_registry()
	loaded := reg2.load_persistent(store_path)!
	assert loaded == 1
	assert reg2.check('/tmp/persist.txt', .write, '')
	assert !reg2.check('/tmp/temp.txt', .read, '')
}
