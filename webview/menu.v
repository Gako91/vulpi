// Shared native application and context menu model.
module webview

import x.json2

// MenuItemKind identifies the native representation of a menu item.
pub enum MenuItemKind {
	action
	submenu
	separator
}

// MenuItem describes an action, submenu or separator.
pub struct MenuItem {
pub:
	// kind selects the native representation.
	kind MenuItemKind
	// id is the unique action identifier delivered to the page.
	id string
	// label is the literal visible UTF-8 text.
	label string
	// enabled controls whether the item can be selected.
	enabled bool = true
	// children contains the items in a submenu.
	children []MenuItem
}

// menu_action_event is the bridge event emitted for a native selection.
pub const menu_action_event = 'menu:action'

// menu_action_script encodes the id as data, not executable input.
fn menu_action_script(id string) string {
	return 'window.__vulpi__ && window.__vulpi__.emit(${json2.encode(menu_action_event)}, ${json2.encode(id)});'
}

// PreparedMenu retains generated action script strings alongside the flattened
// `C.VulpiMenuEntry` array so V's GC cannot reclaim string pointers before
// the synchronous native C call copies them.
struct PreparedMenu {
	entries []C.VulpiMenuEntry
	scripts []string
}

// prepare_menu_owned validates and flattens `items` while retaining backing
// `scripts` for the caller's FFI call lifetime.
fn prepare_menu_owned(items []MenuItem, application bool) !PreparedMenu {
	if !application && items.len == 0 {
		return InvalidConfigError{
			message: 'webview: context menu must not be empty'
		}
	}
	mut entries := []C.VulpiMenuEntry{}
	mut scripts := []string{}
	mut ids := map[string]bool{}
	flatten_menu(items, -1, 0, application, mut entries, mut scripts, mut ids)!
	return PreparedMenu{
		entries: entries
		scripts: scripts
	}
}

fn flatten_menu(items []MenuItem, parent int, depth int, application bool, mut entries []C.VulpiMenuEntry, mut scripts []string, mut ids map[string]bool) ! {
	if depth >= 16 {
		return InvalidConfigError{
			message: 'webview: menu nesting exceeds 16 levels'
		}
	}
	for item in items {
		if entries.len >= 4096 {
			return InvalidConfigError{
				message: 'webview: menu exceeds 4096 entries'
			}
		}
		if application && parent == -1 && item.kind != .submenu {
			return InvalidConfigError{
				message: 'webview: application menu roots must be submenus'
			}
		}
		if item.label.contains('\x00') || item.id.contains('\x00') || item.label.len > 1024
			|| item.id.len > 1024 {
			return InvalidConfigError{
				message: 'webview: invalid menu label or id'
			}
		}
		mut script := ''
		match item.kind {
			.action {
				if item.id.trim_space() == '' || item.label.trim_space() == ''
					|| item.children.len != 0 || item.id in ids {
					return InvalidConfigError{
						message: 'webview: action needs a unique id, a label and no children'
					}
				}
				ids[item.id] = true
				script = menu_action_script(item.id)
			}
			.submenu {
				if item.id != '' || item.label.trim_space() == '' || item.children.len == 0 {
					return InvalidConfigError{
						message: 'webview: submenu needs a label and children, but no id'
					}
				}
			}
			.separator {
				if item.id != '' || item.label != '' || item.children.len != 0 {
					return InvalidConfigError{
						message: 'webview: separator cannot have an id, label or children'
					}
				}
			}
		}
		index := entries.len
		scripts << script
		entries << C.VulpiMenuEntry{
			parent:  parent
			kind:    int(item.kind)
			enabled: if item.enabled { 1 } else { 0 }
			label:   item.label.str
			script:  script.str
		}
		if item.kind == .submenu {
			flatten_menu(item.children, index, depth + 1, application, mut entries, mut scripts,
				mut ids)!
		}
	}
}
