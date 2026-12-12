// Linux Wayland/X11 display session and compositor detection helpers.
module webview

import os

// LinuxDisplayBackend identifies the active Linux display server backend.
pub enum LinuxDisplayBackend {
	unknown
	wayland
	x11
	xwayland
}

// LinuxSessionInfo summarizes display environment variables observed for
// Linux session diagnostics (`WAYLAND_DISPLAY`, `DISPLAY`,
// `XDG_SESSION_TYPE`, `GDK_BACKEND`).
pub struct LinuxSessionInfo {
pub:
	// session_type is the value of `XDG_SESSION_TYPE` (lowercase).
	session_type string
	// gdk_backend is the value of `GDK_BACKEND` (lowercase).
	gdk_backend string
	// wayland_display is the value of `WAYLAND_DISPLAY`.
	wayland_display string
	// display is the value of `DISPLAY`.
	display string
	// backend is the resolved `LinuxDisplayBackend`.
	backend LinuxDisplayBackend
}

// detect_linux_session inspects `WAYLAND_DISPLAY`, `DISPLAY`,
// `XDG_SESSION_TYPE`, and `GDK_BACKEND` without touching GTK.
pub fn detect_linux_session() LinuxSessionInfo {
	session_type := os.getenv('XDG_SESSION_TYPE').trim_space().to_lower()
	gdk_backend := os.getenv('GDK_BACKEND').trim_space().to_lower()
	wayland_display := os.getenv('WAYLAND_DISPLAY').trim_space()
	display := os.getenv('DISPLAY').trim_space()
	backend := resolve_linux_display_backend(session_type, gdk_backend, wayland_display,
		display)
	return LinuxSessionInfo{
		session_type:    session_type
		gdk_backend:     gdk_backend
		wayland_display: wayland_display
		display:         display
		backend:         backend
	}
}

// resolve_linux_display_backend resolves the effective Linux display backend
// from explicit session/display environment values.
pub fn resolve_linux_display_backend(session_type string, gdk_backend string, wayland_display string, display string) LinuxDisplayBackend {
	st := session_type.trim_space().to_lower()
	gdk := gdk_backend.trim_space().to_lower()
	has_wayland := wayland_display.trim_space() != ''
	has_x11 := display.trim_space() != ''
	if gdk == 'x11' && has_x11 {
		if has_wayland || st == 'wayland' {
			return .xwayland
		}
		return .x11
	}
	if gdk == 'wayland' && has_wayland {
		return .wayland
	}
	if has_wayland {
		return .wayland
	}
	if has_x11 {
		if st == 'wayland' {
			return .xwayland
		}
		return .x11
	}
	return .unknown
}

// is_wayland_session reports whether the active Linux session is running on Wayland.
pub fn is_wayland_session() bool {
	info := detect_linux_session()
	return info.backend == .wayland || info.session_type == 'wayland'
}
