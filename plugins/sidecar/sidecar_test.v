module sidecar

import os

fn test_unregistered_command_denied() {
	r := Registry{}
	r.run('missing') or {
		assert err.msg().contains('not registered')
		return
	}
	assert false
}

fn test_relative_executable_rejected() {
	mut r := Registry{}
	r.register(Command{
		name:       'test'
		executable: 'relative'
	}) or {
		assert err.msg().contains('absolute')
		return
	}
	assert false
}

fn test_registered_command_cannot_be_replaced() {
	mut r := Registry{}
	cmd := Command{
		name:       'test'
		executable: os.executable()
	}
	r.register(cmd)!
	r.register(cmd) or {
		assert err.msg().contains('duplicate')
		return
	}
	assert false
}

fn test_nul_argument_rejected() {
	mut r := Registry{}
	r.register(Command{
		name:       'test'
		executable: os.executable()
		args:       ['a\0b']
	}) or {
		assert err.msg().contains('argument')
		return
	}
	assert false
}
