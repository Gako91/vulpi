module webview

import os
import vulpi.plugins.storage

fn test_window_bounds_validation() {
	WindowBounds{
		x:            -500
		y:            80
		width:        800
		height:       600
		has_position: true
	}.validate()!
}

fn test_window_bounds_invalid_size() {
	WindowBounds{ width: 0, height: 600 }.validate() or {
		assert err is InvalidConfigError
		return
	}
	assert false
}

fn test_window_bounds_persistence() {
	root := os.join_path(os.temp_dir(), 'vulpi-bounds-${os.getpid()}')
	defer { os.rmdir_all(root) or {} }
	store := storage.new_store(root)!
	bounds := WindowBounds{
		x:            120
		y:            -30
		width:        800
		height:       600
		has_position: true
	}
	save_window_bounds(store, 'main', bounds)!
	got := load_window_bounds(store, 'main')!
	assert got == bounds
}

fn test_window_bounds_invalid_saved_json() {
	root := os.join_path(os.temp_dir(), 'vulpi-bounds-bad-${os.getpid()}')
	defer { os.rmdir_all(root) or {} }
	store := storage.new_store(root)!
	store.set('main', '{"width":0,"height":600}')!
	load_window_bounds(store, 'main') or {
		assert err is InvalidConfigError
		return
	}
	assert false
}
