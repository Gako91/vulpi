// Native process-lifetime single-instance guards.
module webview

// InstanceGuard owns the native single-instance lock. Do not copy it.
pub struct InstanceGuard {
mut:
	handle voidptr
}

// InstanceClaim distinguishes acquiring the lock from an already-running app.
pub struct InstanceClaim {
pub:
	// acquired is true only when this process obtained the guard.
	acquired bool
pub mut:
	// guard owns the acquired lock and must remain alive until shutdown.
	guard InstanceGuard
}

fn validate_instance_id(app_id string) ! {
	if app_id.len < 3 || app_id.len > 128 || !app_id.contains('.') {
		return error('single instance: expected a reverse-domain application identifier')
	}
	for part in app_id.split('.') {
		if part == '' {
			return error('single instance: empty application identifier segment')
		}
		for ch in part {
			if !((ch >= `a` && ch <= `z`) || (ch >= `0` && ch <= `9`) || ch == `_` || ch == `-`) {
				return error('single instance: invalid application identifier')
			}
		}
	}
}

// claim_instance attempts a nonblocking app-specific lock. If another
// instance owns the lock, acquired is false. Other failures are errors.
// Call before creating a window; retain the guard until shutdown.
pub fn claim_instance(app_id string) !InstanceClaim {
	validate_instance_id(app_id)!
	$if linux || darwin || windows {
		return native_instance_claim(app_id)
	} $else {
		return unsupported_error('single instance')
	}
}

// close releases the acquired lock. Idempotent.
pub fn (mut guard InstanceGuard) close() {
	if guard.handle == unsafe { nil } {
		return
	}
	$if linux || darwin || windows {
		native_instance_close(guard.handle)
	}
	guard.handle = unsafe { nil }
}
