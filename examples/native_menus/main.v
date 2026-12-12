// Native menu example. Requires a desktop session.
module main

import os
import vulpi.capabilities
import vulpi.ipc
import vulpi.webview

fn main() {
	page_path := os.abs_path('examples/native_menus/page.html')
	mut page_url := 'file://' + page_path
	$if windows {
		page_url = 'file:///' + page_path.replace('\\', '/')
	}
	mut view := webview.create(webview.Config{
		title: 'Vulpi Native Menus'
		url:   page_url
	}) or { panic(err) }
	view.set_menu([
		webview.MenuItem{
			kind:     .submenu
			label:    'File'
			children: [
				webview.MenuItem{
					id:    'open'
					label: 'Open'
				},
				webview.MenuItem{
					kind: .separator
				},
				webview.MenuItem{
					id:      'save'
					label:   'Save (disabled)'
					enabled: false
				},
				webview.MenuItem{
					kind:     .submenu
					label:    'Recent'
					children: [
						webview.MenuItem{
							id:    'recent'
							label: 'Recent document'
						},
					]
				},
			]
		},
	]) or { panic(err) }
	mut perms := capabilities.new_permission_set()
	perms.grant(capabilities.Capability{
		window:  'main'
		command: 'example.context_menu'
		scopes:  ['file://']
	})
	mut router := ipc.new_router()
	// The host defines the menu; the page can only request this specific
	// menu through the existing capability gate. It supplies no script.
	router.register('example.context_menu', fn [view] (_msg ipc.Message) !string {
		view.show_context_menu([
			webview.MenuItem{
				id:    'copy'
				label: 'Copy'
			},
		])!
		return 'ok'
	})
	$if darwin {
		if mut view is webview.DarwinWebView {
			view.attach_bridge(mut router, perms, 'main', 'file://')
			view.run()
			view.close()
		}
	} $else $if windows {
		if mut view is webview.WindowsWebView {
			view.attach_bridge(mut router, perms, 'main', 'file://')
			view.run()
			view.close()
		}
	} $else $if linux {
		if mut view is webview.LinuxWebView {
			view.attach_bridge(mut router, perms, 'main', 'file://')
			view.run()
			view.close()
		}
	}
}
