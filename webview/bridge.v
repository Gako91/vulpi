// Pure bridge dispatch for vulpi.webview.
//
// This file holds every bridge decision that does not need a display
// or a native WebKitGTK handle: parsing the JSON wire message posted
// by `bridge_script_source`, gating it through
// `vulpi.capabilities.PermissionSet.check`, dispatching it through
// `vulpi.ipc.Router`, and building the JavaScript response that the
// Linux backend evaluates back into the page. The Linux signal
// callback in webview_linux.v is a thin adapter over these functions.
module webview

import x.json2
import vulpi.capabilities
import vulpi.ipc

// BridgeContext is the heap state shared with the native script
// message callback of a platform backend.
//
// It lives on the heap because the native registration keeps the
// pointer after `attach_bridge` returns; the backend value owns it for
// the life of the view. `enabled` is false until `attach_bridge`
// supplies a router, so messages posted before that are dropped
// without dispatch. `origin` is caller-supplied at attach time and is
// passed to the capability check as-is.
//
// TODO(bridge-origin): derive the origin from the sending frame
// instead of trusting the attach-time value. Neither backend exposes a
// verified per-message frame origin on its message signal, so no
// stronger origin is claimed here.
struct BridgeContext {
mut:
	// view is the native view (or backend handle) that responses are evaluated on.
	view voidptr
	// router dispatches gated messages; nil until attached.
	router &ipc.Router
	// perms gates every command before dispatch.
	perms capabilities.PermissionSet
	// window is the window name passed to the capability check.
	window string
	// origin is the origin passed to the capability check.
	origin string
	// enabled records whether a router has been attached.
	enabled bool
	// native_closed records destruction of the borrowed GTK window.
	native_closed bool
}

// parse_bridge_message parses one raw bridge message.
//
// The wire format is the JSON object posted by the injected bridge
// script: `{"id": "...", "command": "...", "payload": "..."}`. It
// returns an error for empty input, malformed JSON, an empty `id`, or
// an empty `command`, so a bad message can never reach dispatch.
pub fn parse_bridge_message(raw string) !ipc.Message {
	if raw.trim_space() == '' {
		return error('webview: bridge message is empty')
	}
	msg := json2.decode[ipc.Message](raw) or {
		return error('webview: bridge message is not valid JSON: ${err.msg()}')
	}
	if msg.id == '' {
		return error('webview: bridge message has an empty id')
	}
	if msg.command == '' {
		return error('webview: bridge message has an empty command')
	}
	return msg
}

// BridgeOutcome is the result of handling one bridge message.
//
// When `ok` is true, `result` holds the handler result. Otherwise
// `error_msg` says why the message was rejected: malformed JSON, a
// failed capability check, an unknown command, or a handler error.
// `id` is empty only when the message could not be parsed at all, in
// which case no JavaScript response can be correlated with it.
pub struct BridgeOutcome {
pub:
	// id correlates the outcome with its request.
	id string
	// ok reports whether dispatch succeeded.
	ok bool
	// result is the handler result when `ok` is true.
	result string
	// error_msg describes the rejection when `ok` is false.
	error_msg string
}

// handle_bridge_message parses, gates, and dispatches one raw bridge
// message from `window` at `origin`.
//
// The capability check runs before dispatch: when
// `perms.check(msg.command, window, origin)` is false the message is
// rejected and `router` is never called, so the bridge grants no
// capability by itself. Parse failures, capability denials, unknown
// commands, and handler errors all fail closed as a non-ok outcome.
pub fn handle_bridge_message(raw string, router ipc.Router, perms capabilities.PermissionSet, window string, origin string) BridgeOutcome {
	msg := parse_bridge_message(raw) or {
		return BridgeOutcome{
			error_msg: err.msg()
		}
	}
	if !perms.check(msg.command, window, origin) {
		return BridgeOutcome{
			id:        msg.id
			error_msg: 'webview: capability denied for command "${msg.command}"'
		}
	}
	result := router.dispatch(msg) or {
		return BridgeOutcome{
			id:        msg.id
			error_msg: err.msg()
		}
	}
	return BridgeOutcome{
		id:     msg.id
		ok:     true
		result: result
	}
}

// bridge_resolve_script builds the JavaScript that resolves the
// pending `invoke` promise for `id` with `result`.
//
// Both values are JSON-encoded, so quotes, backslashes, and control
// characters in them can never break out of the string literal.
pub fn bridge_resolve_script(id string, result string) string {
	return 'window.__vulpi__ && window.__vulpi__._resolve(${json2.encode(id)}, ${json2.encode(result)});'
}

// bridge_reject_script builds the JavaScript that rejects the pending
// `invoke` promise for `id` with `error_msg`.
//
// Both values are JSON-encoded for the same reason as in
// `bridge_resolve_script`.
pub fn bridge_reject_script(id string, error_msg string) string {
	return 'window.__vulpi__ && window.__vulpi__._reject(${json2.encode(id)}, ${json2.encode(error_msg)});'
}

// bridge_response_script builds the JavaScript response for `outcome`.
//
// It returns an empty string when `outcome.id` is empty, because an
// unparseable message has no pending promise to settle.
pub fn bridge_response_script(outcome BridgeOutcome) string {
	if outcome.id == '' {
		return ''
	}
	if outcome.ok {
		return bridge_resolve_script(outcome.id, outcome.result)
	}
	return bridge_reject_script(outcome.id, outcome.error_msg)
}
