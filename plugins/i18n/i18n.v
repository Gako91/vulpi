// Module vulpi.plugins.i18n provides locale and timezone detection
// for Vulpi plugins. Naming: this directory is `vulpi/plugins/i18n/`,
// so following the sibling rule (`vulpi/plugins` is `vulpi.plugins`),
// the manifest name and import path are `vulpi.plugins.i18n`; the V
// module declaration is the last segment, `i18n`.
//
// `detect_locale()` and `timezone_name()` inspect process environment
// variables (`LC_ALL`, `LANG`, `TZ`) deterministically, while
// `detect_native_locale()`, `detect_native_timezone()`, and
// `native_info()` fall back to native OS locale/timezone sources across
// Linux (`/etc/locale.conf`, `/etc/timezone`, `/etc/localtime`), macOS,
// and Windows.
module i18n

import os

$if windows {
	@[typedef]
	struct C.TIME_ZONE_INFORMATION {
		Bias         i32
		StandardName [32]u16
		StandardBias i32
		DaylightName [32]u16
		DaylightBias i32
	}

	fn C.GetUserDefaultLocaleName(lpLocaleName &u16, cchLocaleName i32) i32
	fn C.GetTimeZoneInformation(lpTimeZoneInformation &C.TIME_ZONE_INFORMATION) u32
}

// Locale is a parsed locale name such as `en-US` or `es_ES.UTF-8`.
pub struct Locale {
pub:
	// raw is the locale text as supplied, before parsing.
	raw string
	// language is the lowercase language subtag, such as `en`, or an
	// empty string when the raw value names no language (`C`, `POSIX`).
	language string
	// region is the uppercase region subtag, such as `US`, or an empty
	// string when the raw value names no region.
	region string
	// encoding is the encoding suffix, such as `UTF-8`, or empty.
	encoding string
}

// Info combines the detected locale with the detected timezone.
pub struct Info {
pub:
	// locale is the locale detected from the environment or OS.
	locale Locale
	// timezone is the timezone name from `TZ` or native OS settings.
	timezone string
}

// parse_locale parses `raw` into language, region, and encoding.
// It accepts `-` or `_` separators (`en-US`, `en_US`), an optional
// `.encoding` suffix (`en_US.UTF-8`), and an optional `@modifier`
// suffix (dropped). Language is lowercased and region uppercased.
// `C` and `POSIX` (in any case) and empty input name no language.
pub fn parse_locale(raw string) Locale {
	trimmed := raw.trim_space()
	if trimmed == '' {
		return Locale{
			raw: raw
		}
	}
	mut core := trimmed
	if at := core.index('@') {
		core = core[..at]
	}
	mut encoding := ''
	if dot := core.index('.') {
		encoding = core[dot + 1..]
		core = core[..dot]
	}
	normalised := core.replace('_', '-')
	parts := normalised.split('-')
	first := if parts.len > 0 { parts[0] } else { '' }
	if first.to_lower() == 'c' || first.to_lower() == 'posix' {
		return Locale{
			raw:      raw
			encoding: encoding
		}
	}
	region := if parts.len > 1 { parts[1].to_upper() } else { '' }
	return Locale{
		raw:      raw
		language: first.to_lower()
		region:   region
		encoding: encoding
	}
}

// locale_name returns the canonical `language` or `language-region`
// name of `locale`, or an empty string when it names no language.
pub fn (l Locale) locale_name() string {
	if l.language == '' {
		return ''
	}
	if l.region == '' {
		return l.language
	}
	return '${l.language}-${l.region}'
}

// detect_locale returns the locale named by the environment: `LC_ALL`
// when set and non-empty, otherwise `LANG`, otherwise empty.
pub fn detect_locale() Locale {
	lc_all := os.getenv('LC_ALL').trim_space()
	if lc_all != '' {
		return parse_locale(lc_all)
	}
	return parse_locale(os.getenv('LANG'))
}

// timezone_name returns the timezone name from the `TZ` environment
// variable, with one leading `:` removed, or empty when unset.
pub fn timezone_name() string {
	tz := os.getenv('TZ').trim_space()
	if tz.starts_with(':') {
		return tz[1..].trim_space()
	}
	return tz
}

// parse_locale_conf extracts the locale value from `/etc/locale.conf`
// or `/etc/default/locale` content (`LC_ALL` preferred over `LANG`).
pub fn parse_locale_conf(content string) string {
	mut lang := ''
	for raw_line in content.split_into_lines() {
		line := raw_line.trim_space()
		if line == '' || line.starts_with('#') {
			continue
		}
		if line.starts_with('LC_ALL=') {
			val := line['LC_ALL='.len..].trim_space().trim('"\'')
			if val != '' {
				return val
			}
		} else if line.starts_with('LANG=') {
			lang = line['LANG='.len..].trim_space().trim('"\'')
		}
	}
	return lang
}

// parse_localtime_target extracts the IANA zone identifier from a
// `/etc/localtime` symlink target path (for example `/usr/share/zoneinfo/Europe/Madrid`).
pub fn parse_localtime_target(target string) string {
	norm := target.trim_space().replace('\\', '/')
	if idx := norm.index('/zoneinfo/') {
		zone := norm[idx + '/zoneinfo/'.len..].trim('/')
		if zone != '' && !zone.starts_with('posix/') && !zone.starts_with('right/') {
			return zone
		}
		if zone.starts_with('posix/') {
			return zone['posix/'.len..]
		}
		if zone.starts_with('right/') {
			return zone['right/'.len..]
		}
	}
	return ''
}

// detect_native_locale detects the OS locale using environment variables
// (`LC_ALL`, `LC_MESSAGES`, `LANG`) followed by platform OS fallbacks.
pub fn detect_native_locale() Locale {
	env_loc := detect_locale()
	if env_loc.language != '' {
		return env_loc
	}
	lc_msg := os.getenv('LC_MESSAGES').trim_space()
	if lc_msg != '' {
		parsed := parse_locale(lc_msg)
		if parsed.language != '' {
			return parsed
		}
	}
	$if linux {
		for path in ['/etc/locale.conf', '/etc/default/locale'] {
			if content := os.read_file(path) {
				val := parse_locale_conf(content)
				if val != '' {
					parsed := parse_locale(val)
					if parsed.language != '' {
						return parsed
					}
				}
			}
		}
	} $else $if macos {
		res := os.exec(['defaults', 'read', '-g', 'AppleLocale'])
		if res.exit_code == 0 {
			parsed := parse_locale(res.output.trim_space())
			if parsed.language != '' {
				return parsed
			}
		}
	} $else $if windows {
		buf := [85]u16{}
		n := C.GetUserDefaultLocaleName(&buf[0], 85)
		if n > 0 {
			raw := unsafe { string_from_wide(&buf[0]) }
			parsed := parse_locale(raw)
			if parsed.language != '' {
				return parsed
			}
		}
	}
	return env_loc
}

// detect_native_timezone detects the OS timezone using `TZ` followed by
// `/etc/timezone`, `/etc/localtime`, or Windows timezone settings.
pub fn detect_native_timezone() string {
	env_tz := timezone_name()
	if env_tz != '' {
		return env_tz
	}
	$if linux || macos {
		if tz_file := os.read_file('/etc/timezone') {
			trimmed := tz_file.trim_space()
			if trimmed != '' {
				return trimmed
			}
		}
		if os.exists('/etc/localtime') {
			resolved := os.real_path('/etc/localtime')
			zone := parse_localtime_target(resolved)
			if zone != '' {
				return zone
			}
		}
	} $else $if windows {
		mut tzi := C.TIME_ZONE_INFORMATION{}
		rc := C.GetTimeZoneInformation(&tzi)
		if rc != u32(0xffffffff) {
			name := unsafe { string_from_wide(&tzi.StandardName[0]) }.trim_space()
			if name != '' {
				return name
			}
		}
	}
	return ''
}

// info returns the detected locale and timezone together from process env.
pub fn info() Info {
	return Info{
		locale:   detect_locale()
		timezone: timezone_name()
	}
}

// native_info returns the detected locale and timezone together using both
// environment variables and native OS fallbacks.
pub fn native_info() Info {
	return Info{
		locale:   detect_native_locale()
		timezone: detect_native_timezone()
	}
}

// env returns the value of the environment variable `name`, or an
// empty string when the variable is not set.
pub fn env(name string) string {
	return os.getenv(name)
}
