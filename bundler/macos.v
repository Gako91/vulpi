// macOS packaging builders for vulpi.bundler: entitlements plist, `.dmg`
// (`hdiutil`), `.pkg` (`pkgbuild`), universal binary (`lipo`), `codesign`, and
// `xcrun notarytool` hooks.
module bundler

import os

// MacosBuildError is returned when a macOS packaging or signing command fails
// or is invoked on a non-macOS host.
pub struct MacosBuildError {
pub:
	// message is the human-readable error message.
	message string
}

// msg returns the MacosBuildError message (IError).
pub fn (e MacosBuildError) msg() string {
	return e.message
}

// code returns 1 for MacosBuildError (IError).
pub fn (e MacosBuildError) code() int {
	return 1
}

// macos_entitlements_plist renders a hardened-runtime entitlements XML plist
// suitable for WKWebView desktop apps on macOS.
pub fn (c PackageConfig) macos_entitlements_plist() !string {
	c.validate()!
	return [
		'<?xml version="1.0" encoding="UTF-8"?>',
		'<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">',
		'<plist version="1.0">',
		'<dict>',
		'\t<key>com.apple.security.network.client</key>',
		'\t<true/>',
		'\t<key>com.apple.security.files.user-selected.read-write</key>',
		'\t<true/>',
		'\t<key>com.apple.security.cs.allow-jit</key>',
		'\t<true/>',
		'</dict>',
		'</plist>',
	].join('\n') + '\n'
}

// macos_dmg_file_name returns the conventional `.dmg` filename.
pub fn (c PackageConfig) macos_dmg_file_name() !string {
	c.validate()!
	arch := if c.architecture != '' { c.architecture } else { 'universal' }
	return '${macos_display_name(c.name)}-${c.version}-${arch}.dmg'
}

// macos_pkg_file_name returns the conventional `.pkg` filename.
pub fn (c PackageConfig) macos_pkg_file_name() !string {
	c.validate()!
	arch := if c.architecture != '' { c.architecture } else { 'universal' }
	return '${c.name}-${c.version}-${arch}.pkg'
}

// build_macos_universal_binary combines two architecture Mach-O binaries into
// `out_bin` via `lipo -create` on macOS.
pub fn build_macos_universal_binary(primary_bin string, secondary_bin string, out_bin string) !string {
	$if !macos {
		return MacosBuildError{
			message: 'lipo universal binary creation requires macOS'
		}
	}
	lipo := os.find_abs_path_of_executable('lipo') or {
		return MacosBuildError{
			message: 'lipo not found on PATH; install Xcode Command Line Tools'
		}
	}
	if !os.is_file(primary_bin) || !os.is_file(secondary_bin) {
		return MacosBuildError{
			message: 'both primary and secondary binaries must exist for lipo'
		}
	}
	os.mkdir_all(os.dir(out_bin))!
	res := os.exec([lipo, '-create', primary_bin, secondary_bin, '-output', out_bin])
	if res.exit_code != 0 {
		return MacosBuildError{
			message: 'lipo failed (exit ${res.exit_code}): ${res.output.trim_space()}'
		}
	}
	return out_bin
}

// codesign_macos_bundle signs `app_path` using `codesign` when an identity
// is provided (or ad-hoc `-` when `identity` is `'-'`).
pub fn codesign_macos_bundle(app_path string, identity string, entitlements_path string) ! {
	$if !macos {
		return MacosBuildError{
			message: 'codesign requires macOS'
		}
	}
	tool := os.find_abs_path_of_executable('codesign') or {
		return MacosBuildError{
			message: 'codesign not found on PATH'
		}
	}
	if identity.trim_space() == '' {
		return MacosBuildError{
			message: 'codesign identity must not be empty'
		}
	}
	mut args := [tool, '--force', '--deep', '--options', 'runtime', '--sign', identity]
	if entitlements_path.trim_space() != '' {
		args << '--entitlements'
		args << entitlements_path
	}
	args << app_path
	res := os.exec(args)
	if res.exit_code != 0 {
		return MacosBuildError{
			message: 'codesign failed (exit ${res.exit_code}): ${res.output.trim_space()}'
		}
	}
}

// notarize_macos_artifact submits `artifact_path` to Apple notarization via
// `xcrun notarytool submit --wait` using a configured keychain profile.
pub fn notarize_macos_artifact(artifact_path string, keychain_profile string) ! {
	$if !macos {
		return MacosBuildError{
			message: 'notarytool requires macOS'
		}
	}
	if keychain_profile.trim_space() == '' {
		return MacosBuildError{
			message: 'notarytool keychain profile must not be empty'
		}
	}
	xcrun := os.find_abs_path_of_executable('xcrun') or {
		return MacosBuildError{
			message: 'xcrun not found on PATH'
		}
	}
	res := os.exec([xcrun, 'notarytool', 'submit', artifact_path, '--keychain-profile',
		keychain_profile, '--wait'])
	if res.exit_code != 0 {
		return MacosBuildError{
			message: 'notarytool submit failed (exit ${res.exit_code}): ${res.output.trim_space()}'
		}
	}
}

// build_macos_dmg materializes the `.app` bundle and creates a `.dmg` via
// `hdiutil create` on macOS.
pub fn (c PackageConfig) build_macos_dmg(source_dir string, out_dir string) !string {
	c.validate()!
	$if !macos {
		return MacosBuildError{
			message: 'building a .dmg requires macOS with hdiutil; this platform is not macOS'
		}
	}
	hdiutil := os.find_abs_path_of_executable('hdiutil') or {
		return MacosBuildError{
			message: 'hdiutil not found on PATH; cannot build .dmg'
		}
	}
	stage_dir := os.join_path(out_dir, 'dmg-stage')
	if os.exists(stage_dir) {
		os.rmdir_all(stage_dir)!
	}
	c.materialize_macos_bundle(source_dir, stage_dir)!
	app_path := os.join_path(stage_dir, '${macos_display_name(c.name)}.app')
	if c.codesign_identity.trim_space() != '' {
		mut ent_path := ''
		if c.entitlements != '' {
			ent_path = resolve_bundle_source(source_dir, 'entitlements', c.entitlements)!
		}
		codesign_macos_bundle(app_path, c.codesign_identity, ent_path)!
	}
	dmg_path := os.join_path(out_dir, c.macos_dmg_file_name()!)
	if os.exists(dmg_path) {
		os.rm(dmg_path)!
	}
	res := os.exec([hdiutil, 'create', '-volname', macos_display_name(c.name), '-srcfolder', stage_dir,
		'-ov', '-format', 'UDZO', dmg_path])
	if res.exit_code != 0 {
		if os.exists(dmg_path) {
			os.rm(dmg_path) or {}
		}
		return MacosBuildError{
			message: 'hdiutil create failed (exit ${res.exit_code}): ${res.output.trim_space()}'
		}
	}
	if c.notarize_profile.trim_space() != '' {
		notarize_macos_artifact(dmg_path, c.notarize_profile)!
	}
	return dmg_path
}

// build_macos_pkg materializes the `.app` bundle and creates a `.pkg` installer
// via `pkgbuild` on macOS.
pub fn (c PackageConfig) build_macos_pkg(source_dir string, out_dir string) !string {
	c.validate()!
	$if !macos {
		return MacosBuildError{
			message: 'building a .pkg requires macOS with pkgbuild; this platform is not macOS'
		}
	}
	pkgbuild := os.find_abs_path_of_executable('pkgbuild') or {
		return MacosBuildError{
			message: 'pkgbuild not found on PATH; cannot build .pkg'
		}
	}
	stage_dir := os.join_path(out_dir, 'pkg-stage')
	if os.exists(stage_dir) {
		os.rmdir_all(stage_dir)!
	}
	c.materialize_macos_bundle(source_dir, stage_dir)!
	app_path := os.join_path(stage_dir, '${macos_display_name(c.name)}.app')
	pkg_path := os.join_path(out_dir, c.macos_pkg_file_name()!)
	if os.exists(pkg_path) {
		os.rm(pkg_path)!
	}
	res := os.exec([pkgbuild, '--component', app_path, '--install-location', '/Applications',
		'--identifier', c.effective_bundle_id(), '--version', c.version, pkg_path])
	if res.exit_code != 0 {
		if os.exists(pkg_path) {
			os.rm(pkg_path) or {}
		}
		return MacosBuildError{
			message: 'pkgbuild failed (exit ${res.exit_code}): ${res.output.trim_space()}'
		}
	}
	return pkg_path
}
