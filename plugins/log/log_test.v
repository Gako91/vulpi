module log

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
	assert !logger.debug('hidden', [])
	assert !logger.info('hidden', [])
	assert logger.warn('shown', [])
	assert logger.error('shown', [])
	assert logger.len() == 2
	assert logger.lines[0] == 'level=warn message="shown"'
	assert logger.lines[1] == 'level=error message="shown"'
}

// test_memory_sink_and_clear covers sink accumulation and clearing.
fn test_memory_sink_and_clear() {
	mut logger := new_logger(.debug)
	assert logger.debug('one', [Field{ key: 'k', value: 'a b' }])
	assert logger.lines == ['level=debug message="one" k=a_b']
	logger.clear()
	assert logger.len() == 0
	assert logger.lines.len == 0
}
