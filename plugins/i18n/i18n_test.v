module i18n

import os

// restore_env restores `name` to `value`, or unsets it when empty.
fn restore_env(name string, value string) {
	if value == '' {
		os.unsetenv(name)
	} else {
		os.setenv(name, value, true)
	}
}

// test_parse_locale covers language and region parsing.
fn test_parse_locale() {
	got := parse_locale('en-US')
	assert got.language == 'en'
	assert got.region == 'US'
	assert got.encoding == ''
	assert got.locale_name() == 'en-US'
	underscored := parse_locale('es_es.UTF-8')
	assert underscored.language == 'es'
	assert underscored.region == 'ES'
	assert underscored.encoding == 'UTF-8'
	assert underscored.locale_name() == 'es-ES'
	assert parse_locale('en_US@euro').locale_name() == 'en-US'
	assert parse_locale('fr').locale_name() == 'fr'
	assert parse_locale('EN-us').locale_name() == 'en-US'
}

// test_parse_locale_special_values covers C, POSIX, and empty input.
fn test_parse_locale_special_values() {
	for raw in ['', 'C', 'POSIX', 'C.UTF-8'] {
		got := parse_locale(raw)
		assert got.language == '', 'expected no language for "${raw}"'
		assert got.locale_name() == ''
	}
	assert parse_locale('C.UTF-8').encoding == 'UTF-8'
}

// test_detect_locale_env_precedence covers LC_ALL over LANG.
fn test_detect_locale_env_precedence() {
	old_lang := os.getenv('LANG')
	old_lc_all := os.getenv('LC_ALL')
	defer {
		restore_env('LANG', old_lang)
		restore_env('LC_ALL', old_lc_all)
	}
	os.setenv('LANG', 'fr-FR', true)
	os.setenv('LC_ALL', '', true)
	assert detect_locale().locale_name() == 'fr-FR'
	os.setenv('LC_ALL', 'de_DE.UTF-8', true)
	got := detect_locale()
	assert got.locale_name() == 'de-DE'
	assert got.encoding == 'UTF-8'
	os.unsetenv('LC_ALL')
	os.unsetenv('LANG')
	assert detect_locale().language == ''
}

// test_timezone_name covers TZ detection.
fn test_timezone_name() {
	old_tz := os.getenv('TZ')
	defer { restore_env('TZ', old_tz) }
	os.setenv('TZ', 'Europe/Madrid', true)
	assert timezone_name() == 'Europe/Madrid'
	os.setenv('TZ', ':America/New_York', true)
	assert timezone_name() == 'America/New_York'
	os.unsetenv('TZ')
	assert timezone_name() == ''
	info_got := info()
	assert info_got.timezone == timezone_name()
	assert info_got.locale.language == detect_locale().language
}

// test_native_locale_and_timezone_parsers covers `/etc/locale.conf`, `/etc/localtime`, and native fallbacks.
fn test_native_locale_and_timezone_parsers() {
	assert parse_locale_conf('# comment\nLANG="en_US.UTF-8"\n') == 'en_US.UTF-8'
	assert parse_locale_conf('LANG=fr_FR\nLC_ALL="es_AR.UTF-8"\n') == 'es_AR.UTF-8'
	assert parse_localtime_target('/usr/share/zoneinfo/America/Argentina/Buenos_Aires') == 'America/Argentina/Buenos_Aires'
	assert parse_localtime_target('/var/db/timezone/zoneinfo/UTC') == 'UTC'
	assert parse_localtime_target('/usr/share/zoneinfo/posix/Europe/Paris') == 'Europe/Paris'
	assert parse_localtime_target('/tmp/unrelated') == ''

	old_lc_msg := os.getenv('LC_MESSAGES')
	old_lang := os.getenv('LANG')
	old_lc_all := os.getenv('LC_ALL')
	old_tz := os.getenv('TZ')
	defer {
		restore_env('LC_MESSAGES', old_lc_msg)
		restore_env('LANG', old_lang)
		restore_env('LC_ALL', old_lc_all)
		restore_env('TZ', old_tz)
	}
	os.unsetenv('LC_ALL')
	os.unsetenv('LANG')
	os.setenv('LC_MESSAGES', 'pt_BR.UTF-8', true)
	assert detect_native_locale().locale_name() == 'pt-BR'

	os.setenv('TZ', 'Asia/Tokyo', true)
	nat := native_info()
	assert nat.timezone == 'Asia/Tokyo'
	assert nat.locale.locale_name() == 'pt-BR'
}
