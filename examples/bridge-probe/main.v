// Example bridge-probe verifies native bridge dispatch on a live display.
//
// It opens a system webview window, loads page.html, grants only `os.info`
// and `probe.done`, and lets the page invoke both. The `probe.done`
// handler writes the page's report to /tmp/vulpi-bridge-probe.json so an
// outer harness can verify granted dispatch and deny-by-default without
// GUI automation. Requires a display; exits with NoDisplayError otherwise.
module main

import os
import vulpi.capabilities
import vulpi.ipc
import vulpi.plugins.adapters
import vulpi.plugins.fs
import vulpi.plugins.log
import vulpi.webview

// probe_done writes the page report to the result file.
fn probe_done(msg ipc.Message) !string {
	result_path := os.join_path(os.temp_dir(), 'vulpi-bridge-probe.json')
	os.write_file(result_path, msg.payload) or {
		return error('probe: cannot write result: ${err.msg()}')
	}
	return 'ok'
}

// main is the program entry point.
fn main() {
	mut perms := capabilities.new_permission_set()
	for cmd in ['os.info', 'probe.done'] {
		perms.grant(capabilities.Capability{
			window:  'main'
			command: cmd
			scopes:  ['file://']
		})
	}
	scoped := fs.new_scoped_fs(os.temp_dir()) or { panic(err) }
	mut logger := log.new_logger(.info)
	ads := adapters.new_adapters(scoped, mut logger, perms, 'main', 'file://')
	mut router := ipc.new_router()
	ads.register(mut router)
	router.register('probe.done', probe_done)
	page_path := os.abs_path('examples/bridge-probe/page.html')
	mut page_url := 'file://' + page_path
	$if windows {
		page_url = 'file:///' + page_path.replace('\\', '/')
	}
	mut view := webview.create(webview.Config{
		title: 'Vulpi Bridge Probe'
		url:   page_url
	}) or { panic(err) }
	$if darwin {
		if mut view is webview.DarwinWebView {
			view.attach_bridge(mut router, perms, 'main', 'file://')
			view.run()
		} else {
			panic('bridge-probe: Darwin backend required')
		}
	} $else $if windows {
		if mut view is webview.WindowsWebView {
			view.attach_bridge(mut router, perms, 'main', 'file://')
			view.run()
		} else {
			panic('bridge-probe: Windows backend required')
		}
	} $else $if linux {
		if mut view is webview.LinuxWebView {
			view.attach_bridge(mut router, perms, 'main', 'file://')
			view.run()
		} else {
			panic('bridge-probe: Linux backend required')
		}
	} $else {
		panic('bridge-probe: no webview backend on this platform')
	}
}
