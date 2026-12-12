module webview

import x.json2

fn test_menu_tree_flattens_in_parent_order() {
	items := [MenuItem{
		kind:     .submenu
		label:    'File'
		children: [
			MenuItem{
				id:    'open'
				label: 'Open'
			},
			MenuItem{
				kind: .separator
			},
			MenuItem{
				kind:     .submenu
				label:    'Recent'
				children: [
					MenuItem{
						id:      'recent'
						label:   'Récents'
						enabled: false
					},
				]
			},
		]
	}]
	entries := prepare_menu(items, true)!
	assert entries.len == 5
	assert entries[0].parent == -1
	assert entries[1].parent == 0
	assert entries[2].kind == int(MenuItemKind.separator)
	assert entries[4].parent == 3
	assert entries[4].enabled == 0
}

fn test_menu_rejects_duplicate_ids() {
	action := MenuItem{
		id:    'open'
		label: 'Open'
	}
	prepare_menu([action, action], false) or {
		assert err is InvalidConfigError
		return
	}
	assert false
}

fn test_menu_rejects_root_actions_in_application_menu() {
	prepare_menu([MenuItem{ id: 'open', label: 'Open' }], true) or {
		assert err is InvalidConfigError
		return
	}
	assert false
}

fn test_menu_rejects_empty_popup() {
	prepare_menu([]MenuItem{}, false) or {
		assert err is InvalidConfigError
		return
	}
	assert false
}

fn test_menu_rejects_invalid_item_shapes() {
	for item in [
		MenuItem{
			label: 'Missing id'
		},
		MenuItem{
			kind:  .submenu
			label: 'Empty'
		},
		MenuItem{
			kind:  .separator
			label: 'Not a separator'
		},
	] {
		prepare_menu([item], false) or {
			assert err is InvalidConfigError
			continue
		}
		assert false
	}
}

fn test_menu_clear_and_action_encoding() {
	entries := prepare_menu([]MenuItem{}, true)!
	assert entries.len == 0
	id := 'open"\\\n); alert(1); //'
	assert menu_action_script(id) == 'window.__vulpi__ && window.__vulpi__.emit(${json2.encode(menu_action_event)}, ${json2.encode(id)});'
}
