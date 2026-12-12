// Module vulpi.plugins provides plugin manifest validation and a
// deny-by-default registry for Vulpi. A plugin is only known to the
// application when it is registered with a valid manifest, and a
// capability is only available when the manifest declares it.
module plugins

// Manifest describes a single plugin.
// The manifest is valid only when `name` is non-empty, `version` is
// semver-ish, and every entry in `capabilities` is a non-empty,
// declared capability name.
pub struct Manifest {
pub:
	// name is the unique plugin name. It must not be empty.
	name string
	// version is the plugin version in semver-ish `MAJOR.MINOR.PATCH`
	// form, with an optional `-prerelease` or `+build` suffix.
	version string
	// capabilities holds the capability names the plugin declares.
	// A capability that is not listed here is denied for the plugin.
	capabilities []string
	// trusted reports whether the plugin is trusted. Untrusted is
	// the zero value, so trust must be granted explicitly.
	trusted bool
}

// validate reports whether the manifest is well formed.
// It denies an empty name, a version that is not semver-ish, an empty
// capability entry, and a duplicated capability entry.
pub fn (m Manifest) validate() ! {
	if m.name.trim_space() == '' {
		return error('plugin name must not be empty')
	}
	if !is_semver(m.version) {
		return error('plugin version "${m.version}" is not semver-ish (want MAJOR.MINOR.PATCH)')
	}
	mut seen := []string{}
	for cap in m.capabilities {
		if cap.trim_space() == '' {
			return error('plugin "${m.name}" declares an empty capability')
		}
		if cap in seen {
			return error('plugin "${m.name}" declares capability "${cap}" more than once')
		}
		seen << cap
	}
}

// declares reports whether the manifest declares `capability`.
// Capabilities that are not declared are denied.
pub fn (m Manifest) declares(capability string) bool {
	return capability in m.capabilities
}

// require_capability returns an error unless the manifest declares
// `capability`. The manifest is validated first, so an invalid
// manifest never grants a capability.
pub fn (m Manifest) require_capability(capability string) ! {
	m.validate()!
	if !m.declares(capability) {
		return error('plugin "${m.name}" does not declare capability "${capability}"')
	}
}

// Registry is a collection of validated plugin manifests keyed by
// plugin name. Registration denies duplicates, so a name can never
// silently shadow an already registered plugin.
pub struct Registry {
pub mut:
	// plugins holds the registered manifests in registration order.
	plugins []Manifest
}

// new_registry returns an empty Registry.
pub fn new_registry() Registry {
	return Registry{}
}

// register validates `manifest` and adds it to the registry.
// It returns an error when the manifest is invalid or when a plugin
// with the same name is already registered.
pub fn (mut r Registry) register(manifest Manifest) ! {
	manifest.validate()!
	if r.has(manifest.name) {
		return error('plugin "${manifest.name}" is already registered')
	}
	r.plugins << manifest
}

// get returns the manifest registered under `name`.
// It returns an error when no plugin with that name is registered.
pub fn (r Registry) get(name string) !Manifest {
	for manifest in r.plugins {
		if manifest.name == name {
			return manifest
		}
	}
	return error('plugin "${name}" is not registered')
}

// has reports whether a plugin named `name` is registered.
pub fn (r Registry) has(name string) bool {
	for manifest in r.plugins {
		if manifest.name == name {
			return true
		}
	}
	return false
}

// len returns the number of registered plugins.
pub fn (r Registry) len() int {
	return r.plugins.len
}

// is_semver reports whether `version` is semver-ish: three numeric
// dot-separated components, with an optional `-prerelease` suffix of
// dot-separated alphanumeric or hyphen parts and an optional `+build`
// suffix of the same form.
pub fn is_semver(version string) bool {
	mut core := version
	if plus := core.index('+') {
		build := core[plus + 1..]
		if !is_dot_parts(build) {
			return false
		}
		core = core[..plus]
	}
	if dash := core.index('-') {
		prerelease := core[dash + 1..]
		if !is_dot_parts(prerelease) {
			return false
		}
		core = core[..dash]
	}
	parts := core.split('.')
	if parts.len != 3 {
		return false
	}
	for part in parts {
		if part == '' {
			return false
		}
		for ch in part {
			if ch < `0` || ch > `9` {
				return false
			}
		}
	}
	return true
}

// is_dot_parts reports whether `value` is a non-empty dot-separated
// list of non-empty alphanumeric or hyphen parts.
fn is_dot_parts(value string) bool {
	if value == '' {
		return false
	}
	for part in value.split('.') {
		if part == '' {
			return false
		}
		for ch in part {
			is_digit := ch >= `0` && ch <= `9`
			is_lower := ch >= `a` && ch <= `z`
			is_upper := ch >= `A` && ch <= `Z`
			if !is_digit && !is_lower && !is_upper && ch != `-` {
				return false
			}
		}
	}
	return true
}
