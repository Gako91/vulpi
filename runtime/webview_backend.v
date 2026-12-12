// `WebviewBackend` unifies `vulpi.runtime`, `vulpi.window`, `vulpi.webview`,
// `vulpi.ipc`, and `vulpi.capabilities` behind `runtime.Backend` so
// desktop applications do not need `$if darwin / windows / linux` casts.
module runtime

import os
import sync
import vulpi.capabilities
import vulpi.ipc
import vulpi.webview
import vulpi.window

// WebviewBackendConfig configures a `WebviewBackend` runtime host.
pub struct WebviewBackendConfig {
pub:
	// window_name is the capability window identifier (default `'main'`).
	window_name string = 'main'
	// url is the initial URL loaded by created windows (e.g. `vulpi://app/`).
	url string
	// debug enables webview developer tools when true.
	debug bool
	// visible controls whether created windows are initially visible.
	visible bool = true
	// exit_on_last_window_closed exits the native event loop when the last
	// window closes (default true).
	exit_on_last_window_closed bool = true
	// resizable controls whether created windows may be resized.
	resizable bool = true
	// origin overrides the expected IPC origin (defaults to `extract_origin(url)`).
	origin string
	// perms sets the explicit deny-by-default capability set when no manifest is given.
	perms capabilities.PermissionSet
	// manifest_path optionally loads `vulpi.config.json` / `vulpi.capabilities.json`.
	manifest_path string
	// manifest_json optionally parses raw JSON manifest content directly.
	manifest_json string
	// async_workers starts a bounded `ipc.DispatchQueue` worker pool when `> 0`.
	async_workers int
	// max_payload_bytes caps incoming bridge JSON payloads (default 1 MiB).
	max_payload_bytes int = ipc.default_max_message_bytes
	// allow_subframe_origins opts specific iframe origins into the JS bridge.
	allow_subframe_origins []string
	// navigation_allowlist lists explicitly permitted external navigation URLs.
	navigation_allowlist []string
	// allow_remote_navigation permits top-level remote http(s) navigation.
	allow_remote_navigation bool
	// allow_insecure_http permits plain http:// for allowlisted remote hosts.
	allow_insecure_http bool
	// csp specifies an optional Content-Security-Policy header.
	csp string
	// user_data_folder overrides the Windows WebView2 user data directory.
	user_data_folder string
	// app_id identifies the application (default `'vulpi'`).
	app_id string = 'vulpi'
	// assets registers static/embedded `vulpi://app/` web assets.
	assets map[string][]u8
}

// WebviewBackend implements `runtime.Backend` on top of real native
// `webview.WebView` instances, `window.Window` state tracking,
// `ipc.Router`, `ipc.DispatchQueue`, `ipc.BinaryStore`, and
// `capabilities.PermissionSet` / `capabilities.ManifestConfig`.
@[heap]
pub struct WebviewBackend {
mut:
	mu           &sync.Mutex = sync.new_mutex()
	cfg          WebviewBackendConfig
	manifest_cfg capabilities.ManifestConfig
	has_manifest bool
	perms        capabilities.PermissionSet
	router       ipc.Router
	queue        &ipc.DispatchQueue = unsafe { nil }
	binary_store ipc.BinaryStore
	next_id      int = 1
	views        map[int]webview.WebView
	windows      map[int]window.Window
}

// new_webview_backend creates a configured `WebviewBackend`, loading any
// `vulpi.config.json` / `vulpi.capabilities.json` manifest, registering
// `vulpi://app/` assets + `vulpi://ipc-bin/` binary store, and starting
// an optional async IPC worker pool.
pub fn new_webview_backend(cfg WebviewBackendConfig) !&WebviewBackend {
	mut has_manifest := false
	mut manifest := capabilities.ManifestConfig{}
	if cfg.manifest_json.trim_space() != '' {
		manifest = capabilities.load_manifest_json(cfg.manifest_json)!
		has_manifest = true
	} else if cfg.manifest_path.trim_space() != '' {
		raw := os.read_file(cfg.manifest_path) or {
			return error('vulpi.runtime: failed to read manifest "${cfg.manifest_path}": ${err.msg()}')
		}
		manifest = capabilities.load_manifest_json(raw)!
		has_manifest = true
	}
	mut perms := cfg.perms
	if has_manifest {
		manifest_perms := manifest.to_permission_set()
		for cap in manifest_perms.allow {
			perms.grant(cap)
		}
		for cap in manifest_perms.deny {
			perms.revoke(cap)
		}
	}
	router := ipc.new_router()
	mut b := &WebviewBackend{
		cfg:          cfg
		manifest_cfg: manifest
		has_manifest: has_manifest
		perms:        perms
		router:       router
		binary_store: ipc.new_binary_store(ipc.default_max_binary_bytes)
	}
	mut reg := webview.default_protocol_registry()
	if cfg.csp.trim_space() != '' {
		reg.set_csp(cfg.csp)
	} else if has_manifest && manifest.remote.csp.trim_space() != '' {
		reg.set_csp(manifest.remote.csp)
	}
	if cfg.assets.len > 0 {
		reg.register_assets_map(cfg.assets)!
	}
	reg.attach_binary_store(&b.binary_store)
	if cfg.async_workers > 0 {
		b.queue = ipc.new_dispatch_queue(b.router, cfg.async_workers, 64)!
	}
	return b
}

// load_manifest_from_dir loads `vulpi.config.json` (or fallback
// `vulpi.capabilities.json`) from `dir` when present.
pub fn load_manifest_from_dir(dir string) !capabilities.ManifestConfig {
	for name in ['vulpi.config.json', 'vulpi.capabilities.json'] {
		p := os.join_path(dir, name)
		if os.is_file(p) {
			raw := os.read_file(p)!
			return capabilities.load_manifest_json(raw)!
		}
	}
	return error('vulpi.runtime: no vulpi.config.json or vulpi.capabilities.json in "${dir}"')
}

// register_command registers a command handler on the backend's IPC router.
pub fn (mut b WebviewBackend) register_command(command string, handler ipc.Handler) {
	b.router.register(command, handler)
}

// grant_capability grants a capability on the backend's permission set.
pub fn (mut b WebviewBackend) grant_capability(cap capabilities.Capability) {
	b.mu.lock()
	defer { b.mu.unlock() }
	b.perms.grant(cap)
}

// effective_origin returns the expected bridge origin for `url`.
pub fn (b &WebviewBackend) effective_origin(url string) string {
	if b.cfg.origin.trim_space() != '' {
		return b.cfg.origin.trim_space()
	}
	if url.trim_space() != '' {
		return webview.extract_origin(url)
	}
	return ''
}

// build_webview_config constructs a validated `webview.Config` by merging
// `WebviewBackendConfig` with any loaded `ManifestConfig` window/remote policy.
pub fn (b &WebviewBackend) build_webview_config(title string, width int, height int) webview.Config {
	mut nav_list := b.cfg.navigation_allowlist.clone()
	mut allow_remote := b.cfg.allow_remote_navigation
	mut allow_http := b.cfg.allow_insecure_http
	mut csp := b.cfg.csp
	mut app_id := b.cfg.app_id
	mut target_url := b.cfg.url
	if b.has_manifest {
		for entry in b.manifest_cfg.remote.navigation_allowlist {
			if entry !in nav_list {
				nav_list << entry
			}
		}
		allow_remote = allow_remote || b.manifest_cfg.remote.allow_remote
		allow_http = allow_http || b.manifest_cfg.remote.allow_insecure_http
		if csp == '' {
			csp = b.manifest_cfg.remote.csp
		}
		if b.manifest_cfg.app_id != '' {
			app_id = b.manifest_cfg.app_id
		}
		for wm in b.manifest_cfg.windows {
			if wm.id == b.cfg.window_name && target_url == '' && wm.url != '' {
				target_url = wm.url
			}
		}
	}
	return webview.Config{
		title:                      title
		width:                      width
		height:                     height
		url:                        target_url
		debug:                      b.cfg.debug
		visible:                    b.cfg.visible
		exit_on_last_window_closed: b.cfg.exit_on_last_window_closed
		max_payload_bytes:          b.cfg.max_payload_bytes
		allow_subframe_origins:     b.cfg.allow_subframe_origins
		navigation_allowlist:       nav_list
		allow_remote_navigation:    allow_remote
		allow_insecure_http:        allow_http
		csp:                        csp
		user_data_folder:           b.cfg.user_data_folder
		app_id:                     app_id
	}
}

// create_window creates a `window.Window` state machine and a native
// `webview.WebView`, attaches the IPC bridge + permissions, and returns
// the assigned window ID.
pub fn (mut b WebviewBackend) create_window(title string, width int, height int) !int {
	mut win := window.new_window(window.WindowConfig{
		title:     title
		width:     width
		height:    height
		resizable: b.cfg.resizable
	})!
	if b.cfg.visible {
		win.show()!
	}
	wv_cfg := b.build_webview_config(title, width, height)
	mut view := webview.create(wv_cfg)!
	origin := b.effective_origin(wv_cfg.url)
	b.mu.lock()
	perms := b.perms
	id := b.next_id
	b.next_id++
	b.mu.unlock()
	webview.attach_view_bridge(mut view, mut b.router, perms, b.cfg.window_name,
		origin)!
	$if linux {
		if b.queue != unsafe { nil } {
			if mut view is webview.LinuxWebView {
				view.attach_async_queue(mut b.queue)
			}
		}
	} $else $if darwin {
		if b.queue != unsafe { nil } {
			if mut view is webview.DarwinWebView {
				view.attach_async_queue(mut b.queue)
			}
		}
	} $else $if windows {
		if b.queue != unsafe { nil } {
			if mut view is webview.WindowsWebView {
				view.attach_async_queue(mut b.queue)
			}
		}
	}
	b.mu.lock()
	b.views[id] = view
	b.windows[id] = win
	b.mu.unlock()
	return id
}

// destroy_window closes both the `window.Window` state and native `WebView`.
pub fn (mut b WebviewBackend) destroy_window(id int) ! {
	b.mu.lock()
	mut view := b.views[id] or {
		b.mu.unlock()
		return error('vulpi.runtime: unknown window id ${id}')
	}
	mut win := b.windows[id] or { window.Window{} }
	b.views.delete(id)
	b.windows.delete(id)
	no_more := b.views.len == 0
	b.mu.unlock()
	if !win.is_closed() {
		win.close() or {}
	}
	webview.close_view(mut view)!
	if no_more && b.queue != unsafe { nil } {
		b.queue.close()
		b.queue = unsafe { nil }
	}
}

// emit_event pushes a native-to-JS event to `window_id` via `window.__vulpi__.emit`,
// marshaling through `webview.dispatch_main` if called from a worker thread.
pub fn (mut b WebviewBackend) emit_event(window_id int, event string, payload_json string) ! {
	b.mu.lock()
	view := b.views[window_id] or {
		b.mu.unlock()
		return error('vulpi.runtime: unknown window id ${window_id}')
	}
	b.mu.unlock()
	if webview.is_main_thread() {
		webview.emit_event(view, event, payload_json)!
		return
	}
	webview.dispatch_main(fn [view, event, payload_json] () {
		webview.emit_event(view, event, payload_json) or {}
	})!
}

// emit_all pushes a native-to-JS event to every currently open window.
pub fn (mut b WebviewBackend) emit_all(event string, payload_json string) ! {
	b.mu.lock()
	ids := b.views.keys()
	b.mu.unlock()
	for id in ids {
		b.emit_event(id, event, payload_json)!
	}
}

// set_title updates both `window.Window` state and the native window title.
pub fn (mut b WebviewBackend) set_title(window_id int, title string) ! {
	b.mu.lock()
	view := b.views[window_id] or {
		b.mu.unlock()
		return error('vulpi.runtime: unknown window id ${window_id}')
	}
	mut win := b.windows[window_id] or {
		b.mu.unlock()
		return error('vulpi.runtime: unknown window id ${window_id}')
	}
	win.set_title(title) or {
		b.mu.unlock()
		return err
	}
	b.windows[window_id] = win
	b.mu.unlock()
	view.set_title(title)!
}

// navigate validates against manifest/remote policy and navigates `window_id`.
pub fn (mut b WebviewBackend) navigate(window_id int, url string) ! {
	wv_cfg := b.build_webview_config(b.cfg.window_name, 800, 600)
	if !webview.check_navigation(url, wv_cfg) {
		return error('vulpi.runtime: navigation denied by policy for "${url}"')
	}
	b.mu.lock()
	view := b.views[window_id] or {
		b.mu.unlock()
		return error('vulpi.runtime: unknown window id ${window_id}')
	}
	b.mu.unlock()
	view.navigate(url)!
}

// load_html loads raw HTML into `window_id`.
pub fn (mut b WebviewBackend) load_html(window_id int, html string) ! {
	b.mu.lock()
	view := b.views[window_id] or {
		b.mu.unlock()
		return error('vulpi.runtime: unknown window id ${window_id}')
	}
	b.mu.unlock()
	webview.load_html(view, html)!
}

// window_state returns a snapshot of the `window.Window` state for `window_id`.
pub fn (mut b WebviewBackend) window_state(window_id int) !window.Window {
	b.mu.lock()
	defer { b.mu.unlock() }
	return b.windows[window_id] or {
		return error('vulpi.runtime: unknown window id ${window_id}')
	}
}

// open_count returns the number of currently open windows managed by this backend.
pub fn (mut b WebviewBackend) open_count() int {
	b.mu.lock()
	defer { b.mu.unlock() }
	return b.views.len
}

// register_asset registers a `vulpi://app/<path>` static or embedded asset.
pub fn (mut b WebviewBackend) register_asset(path string, data []u8, mime_type string) ! {
	webview.register_protocol_asset(path, data, mime_type)!
}

// put_binary stores a binary payload in the `vulpi://ipc-bin/` store.
pub fn (mut b WebviewBackend) put_binary(payload ipc.BinaryPayload) !string {
	return b.binary_store.put(payload)
}

// run enters the native GUI event loop on the first open window and blocks
// until the last window closes (`exit_on_last_window_closed`).
pub fn (mut b WebviewBackend) run() ! {
	b.mu.lock()
	ids := b.views.keys()
	if ids.len == 0 {
		b.mu.unlock()
		return error('vulpi.runtime: no open window to run')
	}
	view := b.views[ids[0]] or {
		b.mu.unlock()
		return error('vulpi.runtime: missing primary view')
	}
	b.mu.unlock()
	webview.run_view(view)!
}
