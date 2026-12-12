// Module vulpi.ipc provides typed IPC between the web interface and
// native V code for Vulpi. Messages are routed by command name and
// correlated by id; unknown commands fail closed with an error.
module ipc

// Message is a single IPC request or response.
// The `id` correlates a response with its request, `command` names the
// handler to invoke, and `payload` carries the string payload.
pub struct Message {
pub:
	// id correlates a response with its request.
	id string
	// command names the registered handler to invoke.
	command string
	// payload is the string payload carried by the message.
	payload string
}

// Handler handles one IPC message and returns its string result.
// Returning an error propagates the failure to the dispatcher.
pub type Handler = fn (msg Message) !string

// Router routes IPC messages to handlers registered by command name.
// Dispatching an unregistered command returns an error, so the router
// fails closed. The router also tracks pending requests by id so a
// response can be correlated with the request that produced it.
pub struct Router {
mut:
	handlers map[string]Handler
	pending  map[string]Message
}

// new_message returns a Message with the given id, command, and payload.
pub fn new_message(id string, command string, payload string) Message {
	return Message{
		id:      id
		command: command
		payload: payload
	}
}

// new_router returns an empty Router with no handlers registered.
// Every dispatch on an empty router fails with an unknown command error.
pub fn new_router() Router {
	return Router{}
}

// register registers `handler` for `command`, replacing any handler
// previously registered under the same name.
pub fn (mut r Router) register(command string, handler Handler) {
	r.handlers[command] = handler
}

// unregister removes the handler for `command`, if one is registered.
// Later dispatches for that command fail as unknown.
pub fn (mut r Router) unregister(command string) {
	r.handlers.delete(command)
}

// has_handler reports whether a handler is registered for `command`.
pub fn (r Router) has_handler(command string) bool {
	return command in r.handlers
}

// dispatch invokes the handler registered for `msg.command` and returns
// its result. It returns an error for an empty command or an unknown
// command, and it propagates any error returned by the handler.
pub fn (r Router) dispatch(msg Message) !string {
	if msg.command == '' {
		return error('ipc: empty command')
	}
	handler := r.handlers[msg.command] or {
		return error('ipc: unknown command "${msg.command}"')
	}
	return handler(msg)
}

// track records `msg` as a pending request under its id.
// It returns an error for an empty id or an id that is already pending,
// so two live requests can never share a correlation id.
pub fn (mut r Router) track(msg Message) ! {
	if msg.id == '' {
		return error('ipc: empty request id')
	}
	if msg.id in r.pending {
		return error('ipc: duplicate request id "${msg.id}"')
	}
	r.pending[msg.id] = msg
}

// is_pending reports whether a request with `id` is still pending.
pub fn (r Router) is_pending(id string) bool {
	return id in r.pending
}

// pending returns the pending request recorded under `id`, or an error
// when no request with that id is pending.
pub fn (r Router) pending(id string) !Message {
	return r.pending[id] or { return error('ipc: unknown request id "${id}"') }
}

// complete correlates `response` with its pending request by id.
// It removes the request from the pending set and returns it. It returns
// an error when no pending request has the response id, so a response
// can never be matched to a request that was not sent.
pub fn (mut r Router) complete(response Message) !Message {
	request := r.pending[response.id] or {
		return error('ipc: unknown request id "${response.id}"')
	}
	r.pending.delete(response.id)
	return request
}

// send tracks `msg` as pending and then dispatches it.
// The request stays pending until `complete` is called with a response
// carrying the same id. A dispatch error is returned to the caller.
pub fn (mut r Router) send(msg Message) !string {
	r.track(msg)!
	return r.dispatch(msg)
}
