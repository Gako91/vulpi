module idle

import dl
import os

struct XScreenSaverInfo {
mut:
	window       u64
	state        int
	kind         int
	til_or_since u64
	idle         u64
	event_mask   u64
}

type FnXOpenDisplay = fn (&char) voidptr
type FnXDefaultRootWindow = fn (voidptr) u64
type FnXCloseDisplay = fn (voidptr) int
type FnXssAllocInfo = fn () &XScreenSaverInfo
type FnXssQueryInfo = fn (voidptr, u64, &XScreenSaverInfo) int
type FnXFree = fn (voidptr) int

// query_gnome_idle_ms queries org.gnome.Mutter.IdleMonitor over session DBus.
fn query_gnome_idle_ms() ?u64 {
	if os.getenv('DBUS_SESSION_BUS_ADDRESS') == '' {
		return none
	}
	exe := os.find_abs_path_of_executable('gdbus') or { return none }
	mut proc := os.new_process(exe)
	proc.set_args([
		'call',
		'--session',
		'--dest',
		'org.gnome.Mutter.IdleMonitor',
		'--object-path',
		'/org/gnome/Mutter/IdleMonitor/Core',
		'--method',
		'org.gnome.Mutter.IdleMonitor.GetIdletime',
	])
	proc.set_redirect_stdio()
	proc.run()
	out := proc.stdout_slurp()
	proc.wait()
	if proc.code != 0 {
		return none
	}
	// gdbus formats `(uint64 1234,)`
	if idx := out.index('uint64 ') {
		rest := out[idx + 7..].trim_space().trim_right(',)')
		if rest != '' {
			return rest.u64()
		}
	}
	return none
}

// query_x11_idle_ms probes X11 MIT-SCREEN-SAVER dynamically via dlopen.
fn query_x11_idle_ms() ?u64 {
	if os.getenv('DISPLAY') == '' {
		return none
	}
	x11 := dl.open('libX11.so.6', dl.rtld_lazy)
	if isnil(x11) {
		return none
	}
	defer { dl.close(x11) }
	xss := dl.open('libXss.so.1', dl.rtld_lazy)
	if isnil(xss) {
		return none
	}
	defer { dl.close(xss) }

	open_sym := dl.sym(x11, 'XOpenDisplay')
	root_sym := dl.sym(x11, 'XDefaultRootWindow')
	close_sym := dl.sym(x11, 'XCloseDisplay')
	xfree_sym := dl.sym(x11, 'XFree')
	alloc_sym := dl.sym(xss, 'XScreenSaverAllocInfo')
	query_sym := dl.sym(xss, 'XScreenSaverQueryInfo')
	if isnil(open_sym) || isnil(root_sym) || isnil(close_sym) || isnil(xfree_sym)
		|| isnil(alloc_sym) || isnil(query_sym) {
		return none
	}
	open_fn := FnXOpenDisplay(open_sym)
	root_fn := FnXDefaultRootWindow(root_sym)
	close_fn := FnXCloseDisplay(close_sym)
	xfree_fn := FnXFree(xfree_sym)
	alloc_fn := FnXssAllocInfo(alloc_sym)
	query_fn := FnXssQueryInfo(query_sym)

	dpy := open_fn(unsafe { &char(nil) })
	if isnil(dpy) {
		return none
	}
	defer { _ = close_fn(dpy) }
	info := alloc_fn()
	if isnil(info) {
		return none
	}
	defer { _ = xfree_fn(voidptr(info)) }
	root_win := root_fn(dpy)
	if query_fn(dpy, root_win, info) == 0 {
		return none
	}
	return info.idle
}

// platform_user_idle_ms returns Linux desktop user idle milliseconds or `none` on headless hosts.
fn platform_user_idle_ms() ?u64 {
	if ms := query_gnome_idle_ms() {
		return ms
	}
	if ms := query_x11_idle_ms() {
		return ms
	}
	return none
}
