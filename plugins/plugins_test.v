module plugins

import vulpi.capabilities
import vulpi.ipc

// MockTrace records plugin lifecycle calls in order.
struct MockTrace {
mut:
	events []string
}

// SamplePlugin is a test plugin implementing `Plugin`.
struct SamplePlugin {
	m         Manifest
	fail_init bool
	cmd_name  string
	cmd_cap   string
mut:
	trace     &MockTrace
	ctx       PluginContext
	shut_down bool
}

fn (p SamplePlugin) manifest() Manifest {
	return p.m
}

fn (mut p SamplePlugin) init(mut ctx PluginContext) ! {
	p.trace.events << 'init:${p.m.name}'
	if p.fail_init {
		return error('boom')
	}
	p.ctx = ctx
	ctx.emit('ready', '{"plugin":"${p.m.name}"}')!
}

fn (mut p SamplePlugin) register_commands(mut router ipc.Router) ! {
	p.trace.events << 'register:${p.m.name}'
	if p.cmd_name == '' {
		return
	}
	cap := p.cmd_cap
	ctx := p.ctx
	router.register(p.cmd_name, fn [ctx, cap] (msg ipc.Message) !string {
		if cap != '' {
			ctx.require(cap)!
		}
		return 'ok:${msg.payload}:${ctx.config_or('greeting', 'default')}'
	})
}

fn (mut p SamplePlugin) shutdown() ! {
	p.trace.events << 'shutdown:${p.m.name}'
	p.shut_down = true
}

// test_validate_accepts_valid_manifest covers the happy path.
fn test_validate_accepts_valid_manifest() {
	m := Manifest{
		name:         'example'
		version:      '1.2.3'
		capabilities: ['fs.read', 'net.fetch']
		trusted:      true
		dependencies: ['base']
	}
	m.validate()!
	assert m.trusted
	assert m.declares('fs.read')
}

// test_validate_denies_empty_name covers empty-name denial.
fn test_validate_denies_empty_name() {
	for name in ['', '   '] {
		m := Manifest{
			name:    name
			version: '1.0.0'
		}
		m.validate() or {
			assert err.msg().contains('name')
			continue
		}
		assert false, 'expected empty name to be denied'
	}
}

// test_validate_denies_bad_version covers semver-ish denial.
fn test_validate_denies_bad_version() {
	for version in ['', '1', '1.2', '1.2.3.4', 'a.b.c', '1..2', '1.2.x', 'v1.2.3'] {
		m := Manifest{
			name:    'example'
			version: version
		}
		m.validate() or {
			assert err.msg().contains('version')
			continue
		}
		assert false, 'expected version ${version} to be denied'
	}
	for version in ['0.0.0', '1.2.3', '10.20.30', '1.2.3-beta.1', '1.2.3+build.5'] {
		Manifest{
			name:    'example'
			version: version
		}.validate()!
	}
}

// test_validate_denies_empty_capability covers capability declaration.
fn test_validate_denies_empty_capability() {
	m := Manifest{
		name:         'example'
		version:      '1.0.0'
		capabilities: ['fs.read', '']
	}
	m.validate() or {
		assert err.msg().contains('capability')
		return
	}
	assert false, 'expected empty capability to be denied'
}

// test_validate_denies_invalid_dependencies covers empty, duplicate, and self deps.
fn test_validate_denies_invalid_dependencies() {
	for bad in [
		Manifest{ name: 'a', version: '1.0.0', dependencies: [''] },
		Manifest{ name: 'a', version: '1.0.0', dependencies: ['a'] },
		Manifest{ name: 'a', version: '1.0.0', dependencies: ['b', 'b'] },
	] {
		bad.validate() or {
			assert err.msg().contains('depend')
			continue
		}
		assert false, 'expected invalid dependencies to fail'
	}
}

// test_require_capability_denies_undeclared covers undeclared denial.
fn test_require_capability_denies_undeclared() {
	m := Manifest{
		name:         'example'
		version:      '1.0.0'
		capabilities: ['fs.read']
	}
	m.require_capability('fs.read')!
	assert !m.declares('fs.write')
	m.require_capability('fs.write') or {
		assert err.msg().contains('does not declare')
		return
	}
	assert false, 'expected undeclared capability to be denied'
}

// test_registry_register_and_get covers registration and lookup.
fn test_registry_register_and_get() {
	mut r := new_registry()
	assert r.len() == 0
	assert !r.has('example')
	r.register(Manifest{
		name:         'example'
		version:      '1.0.0'
		capabilities: ['fs.read']
	})!
	assert r.len() == 1
	assert r.has('example')
	got := r.get('example')!
	assert got.version == '1.0.0'
	assert got.declares('fs.read')
	assert !got.trusted
}

// test_registry_denies_duplicate covers duplicate denial.
fn test_registry_denies_duplicate() {
	mut r := new_registry()
	r.register(Manifest{
		name:    'example'
		version: '1.0.0'
	})!
	r.register(Manifest{
		name:    'example'
		version: '2.0.0'
	}) or {
		assert err.msg().contains('already registered')
		assert r.len() == 1
		return
	}
	assert false, 'expected duplicate registration to be denied'
}

// test_registry_denies_invalid_and_missing covers invalid manifests
// and lookups of plugins that were never registered.
fn test_registry_denies_invalid_and_missing() {
	mut r := new_registry()
	r.register(Manifest{
		name:    ''
		version: '1.0.0'
	}) or {
		assert r.len() == 0
		r.get('missing') or {
			assert err.msg().contains('not registered')
			return
		}
		assert false, 'expected missing plugin lookup to fail'
	}
	assert false, 'expected invalid manifest to be denied'
}

// test_trust_model_enforcement ensures untrusted plugins fail closed unless sandboxed and permitted.
fn test_trust_model_enforcement() {
	mut strict_host := new_plugin_host(.strict_trusted)
	mut trace := MockTrace{}
	strict_host.register(SamplePlugin{
		m:     Manifest{ name: 'untrusted', version: '1.0.0', trusted: false }
		trace: &trace
	}) or {
		assert err.msg().contains('untrusted')
		strict_host.register(SamplePlugin{
			m:     Manifest{ name: 'sandbox-blocked', version: '1.0.0', trusted: false, sandboxed: true }
			trace: &trace
		}) or {
			assert err.msg().contains('sandboxed')
			mut sandbox_host := new_plugin_host(.allow_sandboxed)
			sandbox_host.register(SamplePlugin{
				m:     Manifest{ name: 'sandbox-ok', version: '1.0.0', trusted: false, sandboxed: true }
				trace: &trace
			})!
			assert sandbox_host.registry.has('sandbox-ok')
			return
		}
		assert false, 'expected sandboxed plugin to be rejected under strict_trusted'
	}
	assert false, 'expected untrusted plugin to be rejected'
}

// test_plugin_host_dependency_order_and_reverse_shutdown verifies topological init and reverse shutdown.
fn test_plugin_host_dependency_order_and_reverse_shutdown() {
	mut host := new_plugin_host(.strict_trusted)
	mut trace := MockTrace{}
	// Register dependent before its dependencies.
	host.register(SamplePlugin{
		m:     Manifest{
			name:         'app'
			version:      '1.0.0'
			trusted:      true
			dependencies: [
				'auth',
				'log',
			]
		}
		trace: &trace
	})!
	host.register(SamplePlugin{
		m:     Manifest{ name: 'auth', version: '1.0.0', trusted: true, dependencies: ['log'] }
		trace: &trace
	})!
	host.register(SamplePlugin{
		m:     Manifest{ name: 'log', version: '1.0.0', trusted: true }
		trace: &trace
	})!
	mut router := ipc.new_router()
	host.init(PluginHostConfig{})!
	host.register_commands(mut router)!
	assert host.init_order == ['log', 'auth', 'app']
	assert host.state('app')! == .commands_registered
	assert host.emitted_events.len == 3
	host.shutdown()!
	assert host.state('log')! == .shut_down
	assert trace.events == [
		'init:log',
		'init:auth',
		'init:app',
		'register:log',
		'register:auth',
		'register:app',
		'shutdown:app',
		'shutdown:auth',
		'shutdown:log',
	]
}

// test_plugin_host_rejects_cycles_and_missing_deps verifies dependency failure modes.
fn test_plugin_host_rejects_cycles_and_missing_deps() {
	mut trace := MockTrace{}
	mut missing_host := new_plugin_host(.strict_trusted)
	missing_host.register(SamplePlugin{
		m:     Manifest{ name: 'a', version: '1.0.0', trusted: true, dependencies: ['missing'] }
		trace: &trace
	})!
	missing_host.init(PluginHostConfig{}) or {
		assert err.msg().contains('unknown plugin')
		mut cyc_host := new_plugin_host(.strict_trusted)
		cyc_host.register(SamplePlugin{
			m:     Manifest{ name: 'a', version: '1.0.0', trusted: true, dependencies: ['b'] }
			trace: &trace
		})!
		cyc_host.register(SamplePlugin{
			m:     Manifest{ name: 'b', version: '1.0.0', trusted: true, dependencies: ['a'] }
			trace: &trace
		})!
		cyc_host.init(PluginHostConfig{}) or {
			assert err.msg().contains('cycle')
			return
		}
		assert false, 'expected cycle error'
	}
	assert false, 'expected missing dependency error'
}

// test_plugin_host_rolls_back_on_init_failure verifies reverse shutdown when init fails midway.
fn test_plugin_host_rolls_back_on_init_failure() {
	mut trace := MockTrace{}
	mut host := new_plugin_host(.strict_trusted)
	host.register(SamplePlugin{
		m:     Manifest{ name: 'first', version: '1.0.0', trusted: true }
		trace: &trace
	})!
	host.register(SamplePlugin{
		m:         Manifest{ name: 'second', version: '1.0.0', trusted: true, dependencies: ['first'] }
		fail_init: true
		trace:     &trace
	})!
	host.init(PluginHostConfig{}) or {
		assert err.msg().contains('boom')
		assert trace.events == ['init:first', 'init:second', 'shutdown:first']
		assert host.state('first')! == .shut_down
		return
	}
	assert false, 'expected init failure'
}

// test_plugin_test_harness_scopes_capabilities verifies PluginTestHarness + capability scoping.
fn test_plugin_test_harness_scopes_capabilities() {
	mut trace := MockTrace{}
	mut th := new_plugin_test_harness('main', 'vulpi://app')
	th.configs['echo'] = {
		'greeting': 'hola'
	}
	th.perms.grant(capabilities.Capability{
		window:  'main'
		command: 'secret.admin'
		scopes:  ['vulpi://app']
	})
	th.grant('echo.say')
	th.register(SamplePlugin{
		m:        Manifest{ name: 'echo', version: '1.0.0', trusted: true, capabilities: ['echo.say'] }
		cmd_name: 'echo.say'
		cmd_cap:  'echo.say'
		trace:    &trace
	})!
	th.start()!
	assert th.invoke('echo.say', 'world')! == 'ok:world:hola'

	// Revoking capability or checking undeclared capability denies cleanly.
	mut th_denied := new_plugin_test_harness('main', 'vulpi://app')
	th_denied.register(SamplePlugin{
		m:        Manifest{ name: 'echo', version: '1.0.0', trusted: true, capabilities: ['echo.say'] }
		cmd_name: 'echo.say'
		cmd_cap:  'echo.say'
		trace:    &trace
	})!
	th_denied.start()!
	th_denied.invoke('echo.say', 'world') or {
		assert err.msg().contains('denied')
		th.stop()!
		th_denied.stop()!
		return
	}
	assert false, 'expected ungranted plugin command to be denied'
}
