// Module vulpi.plugins.osinfo provides host operating system and
// environment information for Vulpi plugins. Naming: this directory
// is `vulpi/plugins/osinfo/`, so following the sibling rule
// (`vulpi/plugins` is `vulpi.plugins`), the manifest name and import
// path are `vulpi.plugins.osinfo`; the V module declaration is the
// last segment, `osinfo`. The operating system and architecture are
// selected at compile time with `$if`; the remaining values come from
// the `os` standard library at run time.
module osinfo

import os

// Info describes the host the current process is running on.
pub struct Info {
pub:
	// os_name is the compile-time operating system: `linux`, `macos`,
	// `windows`, or `unknown` for any other target.
	os_name string
	// arch is the compile-time CPU architecture: `amd64`, `arm64`,
	// `x86`, `arm`, or `unknown` for any other target.
	arch string
	// hostname is the host name reported by the operating system, or
	// an empty string when the operating system does not report one.
	hostname string
	// home_dir is the current user's home directory.
	home_dir string
	// temp_dir is the directory for temporary files.
	temp_dir string
}

// info returns the Info for the current host and process.
pub fn info() Info {
	return Info{
		os_name:  os_name()
		arch:     arch()
		hostname: os.hostname() or { '' }
		home_dir: os.home_dir()
		temp_dir: os.temp_dir()
	}
}

// os_name returns the operating system selected at compile time via
// `$if linux`, `$if macos`, or `$if windows`.
pub fn os_name() string {
	$if linux {
		return 'linux'
	} $else $if macos {
		return 'macos'
	} $else $if windows {
		return 'windows'
	} $else {
		return 'unknown'
	}
}

// arch returns the CPU architecture selected at compile time via
// `$if amd64`, `$if arm64`, `$if i386`, or `$if arm32`.
pub fn arch() string {
	$if amd64 {
		return 'amd64'
	} $else $if arm64 {
		return 'arm64'
	} $else $if i386 {
		return 'x86'
	} $else $if arm32 {
		return 'arm'
	} $else {
		return 'unknown'
	}
}

// is_linux reports whether the binary was compiled for Linux.
pub fn is_linux() bool {
	return os_name() == 'linux'
}

// is_macos reports whether the binary was compiled for macOS.
pub fn is_macos() bool {
	return os_name() == 'macos'
}

// is_windows reports whether the binary was compiled for Windows.
pub fn is_windows() bool {
	return os_name() == 'windows'
}

// env returns the value of the environment variable `name`, or an
// empty string when the variable is not set.
pub fn env(name string) string {
	return os.getenv(name)
}
