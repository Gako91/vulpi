module fs

import os
import vulpi.capabilities

// FsRoot identifies one of Vulpi's named, capability-scoped filesystem roots.
pub enum FsRoot {
	app
	app_data
	app_config
	app_cache
	app_log
	cache
	config
	data
	resource
	home
	temp
}

// parse_fs_root parses a Track E or snake_case root name into an `FsRoot`.
pub fn parse_fs_root(name string) !FsRoot {
	norm := name.trim_space().to_lower().replace('_', '').replace('-', '')
	return match norm {
		'app' { FsRoot.app }
		'appdata' { FsRoot.app_data }
		'appconfig' { FsRoot.app_config }
		'appcache' { FsRoot.app_cache }
		'applog' { FsRoot.app_log }
		'cache' { FsRoot.cache }
		'config' { FsRoot.config }
		'data' { FsRoot.data }
		'resource', 'resources' { FsRoot.resource }
		'home' { FsRoot.home }
		'temp', 'tmp' { FsRoot.temp }
		else { error('vulpi.plugins.fs: unknown filesystem root "${name}"') }
	}
}

// RootConfig holds the backing OS directory paths for each named `FsRoot`.
pub struct RootConfig {
pub mut:
	// app_id identifies the application subdirectory under OS standard paths.
	app_id string = 'vulpi'
	// app_dir backs `FsRoot.app`.
	app_dir string
	// app_data_dir backs `FsRoot.app_data`.
	app_data_dir string
	// app_config_dir backs `FsRoot.app_config`.
	app_config_dir string
	// app_cache_dir backs `FsRoot.app_cache`.
	app_cache_dir string
	// app_log_dir backs `FsRoot.app_log`.
	app_log_dir string
	// cache_dir backs `FsRoot.cache`.
	cache_dir string
	// config_dir backs `FsRoot.config`.
	config_dir string
	// data_dir backs `FsRoot.data`.
	data_dir string
	// resource_dir backs `FsRoot.resource`.
	resource_dir string
	// home_dir backs `FsRoot.home`.
	home_dir string
	// temp_dir backs `FsRoot.temp`.
	temp_dir string
}

// default_root_config computes sensible OS-standard directories for `app_id`.
pub fn default_root_config(app_id string) RootConfig {
	id := if app_id.trim_space() == '' { 'vulpi' } else { app_id.trim_space() }
	home := os.home_dir()
	sys_tmp := os.temp_dir().trim_right('/\\')
	exe_dir := os.dir(os.executable())
	$if macos {
		data_base := os.join_path(home, 'Library', 'Application Support')
		cache_base := os.join_path(home, 'Library', 'Caches')
		log_base := os.join_path(home, 'Library', 'Logs')
		return RootConfig{
			app_id:         id
			app_dir:        os.join_path(data_base, id)
			app_data_dir:   os.join_path(data_base, id)
			app_config_dir: os.join_path(data_base, id)
			app_cache_dir:  os.join_path(cache_base, id)
			app_log_dir:    os.join_path(log_base, id)
			cache_dir:      cache_base
			config_dir:     data_base
			data_dir:       data_base
			resource_dir:   exe_dir
			home_dir:       home
			temp_dir:       sys_tmp
		}
	} $else $if windows {
		app_data := os.getenv_opt('APPDATA') or { os.join_path(home, 'AppData', 'Roaming') }
		local_app_data := os.getenv_opt('LOCALAPPDATA') or {
			os.join_path(home, 'AppData', 'Local')
		}
		return RootConfig{
			app_id:         id
			app_dir:        os.join_path(app_data, id)
			app_data_dir:   os.join_path(app_data, id)
			app_config_dir: os.join_path(app_data, id)
			app_cache_dir:  os.join_path(local_app_data, id, 'Cache')
			app_log_dir:    os.join_path(local_app_data, id, 'Logs')
			cache_dir:      local_app_data
			config_dir:     app_data
			data_dir:       app_data
			resource_dir:   exe_dir
			home_dir:       home
			temp_dir:       sys_tmp
		}
	} $else {
		xdg_data := os.getenv_opt('XDG_DATA_HOME') or { os.join_path(home, '.local', 'share') }
		xdg_config := os.getenv_opt('XDG_CONFIG_HOME') or { os.join_path(home, '.config') }
		xdg_cache := os.getenv_opt('XDG_CACHE_HOME') or { os.join_path(home, '.cache') }
		return RootConfig{
			app_id:         id
			app_dir:        os.join_path(xdg_data, id)
			app_data_dir:   os.join_path(xdg_data, id)
			app_config_dir: os.join_path(xdg_config, id)
			app_cache_dir:  os.join_path(xdg_cache, id)
			app_log_dir:    os.join_path(xdg_data, id, 'logs')
			cache_dir:      xdg_cache
			config_dir:     xdg_config
			data_dir:       xdg_data
			resource_dir:   exe_dir
			home_dir:       home
			temp_dir:       sys_tmp
		}
	}
}

// MultiRootFs resolves named filesystem roots and optional dynamic path
// grants into confined `ScopedFs` instances.
pub struct MultiRootFs {
pub mut:
	// config stores the directory mapping for every named root.
	config RootConfig
mut:
	grants &capabilities.GrantRegistry = unsafe { nil }
}

// new_multi_root_fs constructs a `MultiRootFs` from `cfg`.
pub fn new_multi_root_fs(cfg RootConfig) MultiRootFs {
	return MultiRootFs{
		config: cfg
	}
}

// attach_grants links a `GrantRegistry` for dynamic absolute-path access.
pub fn (mut m MultiRootFs) attach_grants(grants &capabilities.GrantRegistry) {
	m.grants = grants
}

// root_dir returns the configured directory for `r`.
pub fn (m MultiRootFs) root_dir(r FsRoot) !string {
	dir := match r {
		.app { m.config.app_dir }
		.app_data { m.config.app_data_dir }
		.app_config { m.config.app_config_dir }
		.app_cache { m.config.app_cache_dir }
		.app_log { m.config.app_log_dir }
		.cache { m.config.cache_dir }
		.config { m.config.config_dir }
		.data { m.config.data_dir }
		.resource { m.config.resource_dir }
		.home { m.config.home_dir }
		.temp { m.config.temp_dir }
	}
	if dir.trim_space() == '' {
		return error('vulpi.plugins.fs: directory for root "${r}" is not configured')
	}
	return dir
}

// fs_for returns a `ScopedFs` bound to the named root `root_name`.
pub fn (m MultiRootFs) fs_for(root_name string) !ScopedFs {
	r := if root_name.trim_space() == '' {
		FsRoot.app
	} else {
		parse_fs_root(root_name)!
	}
	dir := m.root_dir(r)!
	return new_scoped_fs(dir)
}

// resolve_access resolves `(root_name, path)` into a confined `ScopedFs` and a
// root-relative path, enforcing `GrantRegistry` checks for absolute paths when
// `root_name` is empty.
pub fn (m MultiRootFs) resolve_access(root_name string, path string, mode capabilities.GrantMode, webview_id string) !(ScopedFs, string) {
	trimmed_root := root_name.trim_space()
	if trimmed_root != '' {
		scoped := m.fs_for(trimmed_root)!
		return scoped, path
	}
	if os.is_abs_path(path) {
		if isnil(m.grants) {
			return error('vulpi.plugins.fs: absolute path "${path}" requires an explicit root or dynamic grant')
		}
		if !m.grants.check(path, mode, webview_id) {
			return error('vulpi.plugins.fs: dynamic grant denied (${mode}) for "${path}"')
		}
		norm_target := capabilities.clean_grant_path(path)!
		if os.is_dir(norm_target) {
			return new_scoped_fs(norm_target)!, ''
		}
		parent := os.dir(norm_target)
		leaf := os.file_name(norm_target)
		return new_scoped_fs(parent)!, leaf
	}
	scoped := m.fs_for('app')!
	return scoped, path
}

// temp_folders returns the distinct temporary/cache folders available to the app.
pub fn (m MultiRootFs) temp_folders() []string {
	mut out := []string{}
	candidates := [
		m.config.temp_dir,
		m.config.app_cache_dir,
		os.temp_dir().trim_right('/\\'),
	]
	for raw in candidates {
		c := raw.trim_space().trim_right('/\\')
		if c != '' && c !in out {
			out << c
		}
	}
	return out
}

// copy_between copies `src` under `src_root` to `dst` under `dst_root`.
pub fn (m MultiRootFs) copy_between(src_root string, src string, dst_root string, dst string, webview_id string) ! {
	src_fs, src_rel := m.resolve_access(src_root, src, .read, webview_id)!
	dst_fs, dst_rel := m.resolve_access(dst_root, dst, .write, webview_id)!
	if src_fs.root == dst_fs.root {
		src_fs.copy(src_rel, dst_rel)!
		return
	}
	data := src_fs.read_bytes(src_rel)!
	dst_fs.write_bytes_atomic(dst_rel, data, 0o600)!
}

// move_between moves `src` under `src_root` to `dst` under `dst_root`.
pub fn (m MultiRootFs) move_between(src_root string, src string, dst_root string, dst string, webview_id string) ! {
	src_fs, src_rel := m.resolve_access(src_root, src, .read_write, webview_id)!
	dst_fs, dst_rel := m.resolve_access(dst_root, dst, .write, webview_id)!
	if src_fs.root == dst_fs.root {
		src_fs.move(src_rel, dst_rel)!
		return
	}
	data := src_fs.read_bytes(src_rel)!
	dst_fs.write_bytes_atomic(dst_rel, data, 0o600)!
	src_fs.remove(src_rel)!
}

// export_file exports `src` under `root_name` to an external `dst_abs` path
// after validating read access and dynamic write permission when grants are attached.
pub fn (m MultiRootFs) export_file(root_name string, src string, dst_abs string, opts ExportOptions, webview_id string) !string {
	if !isnil(m.grants) {
		if !m.grants.check(dst_abs, .write, webview_id) {
			return error('vulpi.plugins.fs: export destination denied by grant registry: "${dst_abs}"')
		}
	}
	src_fs, src_rel := m.resolve_access(root_name, src, .read, webview_id)!
	return src_fs.export_file(src_rel, dst_abs, opts)
}
