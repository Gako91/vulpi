// Module vulpi.plugins.i18n provides locale and timezone detection
// for Vulpi plugins. Naming: this directory is `vulpi/plugins/i18n/`,
// so following the sibling rule (`vulpi/plugins` is `vulpi.plugins`),
// the manifest name and import path are `vulpi.plugins.i18n`; the V
// module declaration is the last segment, `i18n`. Detection reads only
// the process environment: `LC_ALL` wins over `LANG` for the locale
// (the usual POSIX precedence), and `TZ` names the timezone. Nothing
// is read from the operating system locale database, so an unset or
// unrecognised environment yields empty fields, never a guessed locale.
module i18n

import os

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
	// locale is the locale detected from the environment.
	locale Locale
	// timezone is the timezone name from `TZ`, or empty when unset.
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

// info returns the detected locale and timezone together.
pub fn info() Info {
	return Info{
		locale:   detect_locale()
		timezone: timezone_name()
	}
}

// env returns the value of the environment variable `name`, or an
// empty string when the variable is not set.
pub fn env(name string) string {
	return os.getenv(name)
}
