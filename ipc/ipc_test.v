module ipc

// echo_handler returns the payload prefixed with `echo:`.
fn echo_handler(msg Message) !string {
	return 'echo:${msg.payload}'
}

// fail_handler always returns an error.
fn fail_handler(_msg Message) !string {
	return error('handler failed')
}

// test_dispatch_registered_command covers routing to a known handler.
fn test_dispatch_registered_command() {
	mut router := new_router()
	router.register('echo', echo_handler)
	assert router.has_handler('echo')
	result := router.dispatch(new_message('1', 'echo', 'hello'))!
	assert result == 'echo:hello'
}

// test_dispatch_unknown_command_fails_closed covers the unknown
// command error on an empty and on a populated router.
fn test_dispatch_unknown_command_fails_closed() {
	mut router := new_router()
	router.dispatch(new_message('1', 'nope', '')) or {
		assert err.msg().contains('unknown command')
	}
	router.register('echo', echo_handler)
	router.dispatch(new_message('2', 'nope', '')) or {
		assert err.msg().contains('unknown command')
		return
	}
	assert false, 'expected unknown command error'
}

// test_dispatch_empty_command_fails covers the empty command error.
fn test_dispatch_empty_command_fails() {
	router := new_router()
	router.dispatch(new_message('1', '', '')) or {
		assert err.msg().contains('empty command')
		return
	}
	assert false, 'expected empty command error'
}

// test_dispatch_propagates_handler_error covers handler error propagation.
fn test_dispatch_propagates_handler_error() {
	mut router := new_router()
	router.register('fail', fail_handler)
	router.dispatch(new_message('1', 'fail', '')) or {
		assert err.msg().contains('handler failed')
		return
	}
	assert false, 'expected handler error'
}

// test_unregister_removes_handler covers removal then fail-closed dispatch.
fn test_unregister_removes_handler() {
	mut router := new_router()
	router.register('echo', echo_handler)
	router.unregister('echo')
	assert !router.has_handler('echo')
	router.dispatch(new_message('1', 'echo', 'x')) or {
		assert err.msg().contains('unknown command')
		return
	}
	assert false, 'expected unknown command error'
}

// test_correlation_by_id covers tracking and completing a request by id.
fn test_correlation_by_id() {
	mut router := new_router()
	router.register('echo', echo_handler)
	result := router.send(new_message('req-1', 'echo', 'ping'))!
	assert result == 'echo:ping'
	assert router.is_pending('req-1')
	pending := router.pending('req-1')!
	assert pending.command == 'echo'
	request := router.complete(new_message('req-1', 'echo', 'pong'))!
	assert request.id == 'req-1'
	assert request.payload == 'ping'
	assert !router.is_pending('req-1')
}

// test_complete_unknown_id_fails covers correlation failure for an
// id that was never tracked.
fn test_complete_unknown_id_fails() {
	mut router := new_router()
	router.complete(new_message('missing', 'echo', '')) or {
		assert err.msg().contains('unknown request id')
		return
	}
	assert false, 'expected unknown request id error'
}

// test_track_rejects_duplicate_and_empty_id covers correlation id rules.
fn test_track_rejects_duplicate_and_empty_id() {
	mut router := new_router()
	router.track(new_message('req-1', 'echo', ''))!
	router.track(new_message('req-1', 'echo', '')) or {
		assert err.msg().contains('duplicate request id')
	}
	router.track(new_message('', 'echo', '')) or {
		assert err.msg().contains('empty request id')
		return
	}
	assert false, 'expected empty request id error'
}
