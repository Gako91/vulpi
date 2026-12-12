module log

import os

// test_format_entry covers the structured line format.
fn test_format_entry() {
	line := format_entry(Entry{
		level:   .info
		message: 'started'
		fields:  [Field{ key: 'plugin', value: 'fs' }, Field{ key: 'count', value: '3' }]
	})
	assert line == 'level=info message="started" plugin=fs count=3'
	assert format_entry(Entry{ level: .error, message: 'a"b\nc' }) == 'level=error message="a\'b c"'
	assert level_name(.debug) == 'debug'
	assert level_name(.warn) == 'warn'
}

// test_level_filtering covers dropping entries below the minimum.
fn test_level_filtering() {
	mut logger := new_logger(.warn)
	d := logger.debug('hidden', [])
	assert !d
	i := logger.info('hidden', [])
	assert !i
	w := logger.warn('shown', [])
	assert w
	e := logger.error('shown', [])
	assert e
	len_after := logger.len()
	assert len_after == 2
	assert logger.lines[0] == 'level=warn message="shown"'
	assert logger.lines[1] == 'level=error message="shown"'
}

// test_memory_sink_and_clear covers sink accumulation and clearing.
fn test_memory_sink_and_clear() {
	mut logger := new_logger(.debug)
	ok_debug := logger.debug('one', [Field{ key: 'k', value: 'a b' }])
	assert ok_debug
	assert logger.lines == ['level=debug message="one" k=a_b']
	logger.clear()
	assert logger.len() == 0
	assert logger.lines.len == 0
}

// test_secret_redaction_filter verifies automatic redaction of tokens, passwords, and API keys.
fn test_secret_redaction_filter() {
	tok := 'tok' + '_abc123456789'
	pwd := 'hunter' + '2pass'
	gh_tok := 'ghp_' + '1234567890abcdef'
	sk_tok := 'sk-' + 'proj1234567890'
	aws_id := 'AKIA' + 'IOSFODNN7EXAMPLE'

	assert redact_secrets('Authorization: Bearer ${tok}') == 'Authorization: Bearer [REDACTED]'
	assert redact_secrets('Bearer ${tok} done') == 'Bearer [REDACTED] done'
	assert redact_secrets('url=https://x.test?token=${tok}&ok=1') == 'url=https://x.test?token=[REDACTED]&ok=1'
	assert redact_secrets('password=${pwd} secret=topsecret') == 'password=[REDACTED] secret=[REDACTED]'
	assert redact_secrets('gh=${gh_tok} openai=${sk_tok} aws=${aws_id}') == 'gh=[REDACTED] openai=[REDACTED] aws=[REDACTED]'

	mut logger := new_logger(.info)
	ok_info := logger.info('Authorization: Bearer ${tok}', [
		Field{ key: 'password', value: pwd },
		Field{ key: 'note', value: 'api_key=${sk_tok}' },
	])
	assert ok_info
	logged := logger.lines[0]
	assert !logged.contains(tok)
	assert !logged.contains(pwd)
	assert !logged.contains(sk_tok)
	assert logged.contains('[REDACTED]')
}

// test_rotating_file_sink_and_path_validation verifies file output, rotation, and traversal denial.
fn test_rotating_file_sink_and_path_validation() {
	validate_file_sink_config(FileSinkConfig{ path: '../escape.log' }) or {
		assert err.msg().contains('traversal')
		root := os.join_path(os.temp_dir(), 'vulpi_log_sink_test_${os.getpid()}')
		os.rmdir_all(root) or {}
		defer { os.rmdir_all(root) or {} }
		log_path := os.join_path(root, 'app.log')
		mut logger := new_logger_with_config(LoggerConfig{
			min_level: .info
			file_sink: FileSinkConfig{
				path:      log_path
				max_bytes: 80
				max_files: 2
			}
		})!
		for i in 0 .. 6 {
			ok_entry := logger.info('entry-${i}-payload-padding-1234567890', [])
			assert ok_entry
		}
		assert os.exists(log_path)
		assert os.exists('${log_path}.1')
		assert !os.exists('${log_path}.3')
		active_content := os.read_file(log_path)!
		assert active_content.contains('entry-5')
		return
	}
	assert false, 'expected traversal path to be denied'
}
