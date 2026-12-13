// Main-thread dispatch queue, thread-affinity assertions, and async
// `eval_result` callback registry for vulpi.webview.
module webview

import sync

// DispatchFn is a zero-argument callback executed on the GUI main thread.
pub type DispatchFn = fn ()

// EvalCallback receives the result (or error message) of `eval_result`.
pub type EvalCallback = fn (result string, err_msg string)

// DispatchTask wraps a queued `DispatchFn` pinned in the registry until it runs.
@[heap]
struct DispatchTask {
	cb DispatchFn = unsafe { nil }
}

// EvalTask wraps a queued `EvalCallback` pinned in the registry until it completes.
@[heap]
struct EvalTask {
	cb EvalCallback = unsafe { nil }
}

// DispatcherState tracks the main thread ID and pins pending tasks across FFI.
@[heap]
struct DispatcherState {
mut:
	mu           &sync.Mutex = sync.new_mutex()
	main_tid_set bool
	main_tid     u64
	next_task_id u64 = 1
	tasks        map[u64]&DispatchTask
	next_eval_id u64 = 1
	evals        map[u64]&EvalTask
}

// g_dispatcher is the singleton dispatcher state.
const g_dispatcher = &DispatcherState{
	mu: sync.new_mutex()
}

// current_thread_id returns an opaque numeric identifier for the calling OS thread.
fn current_thread_id() u64 {
	return sync.thread_id()
}

// record_main_thread records the calling thread as the GUI main thread if
// not already recorded (or updates it when `force` is true).
pub fn record_main_thread(force bool) {
	mut st := unsafe { g_dispatcher }
	tid := current_thread_id()
	st.mu.lock()
	defer { st.mu.unlock() }
	if !st.main_tid_set || force {
		st.main_tid = tid
		st.main_tid_set = true
	}
}

// is_main_thread reports whether the calling thread matches the recorded
// main thread (returns true before `record_main_thread` has been called).
pub fn is_main_thread() bool {
	mut st := unsafe { g_dispatcher }
	st.mu.lock()
	set := st.main_tid_set
	expected := st.main_tid
	st.mu.unlock()
	if !set {
		return true
	}
	return current_thread_id() == expected
}

// assert_main_thread returns an error if called from a background worker thread
// after the GUI main thread has been established.
pub fn assert_main_thread() ! {
	if !is_main_thread() {
		return BackendError{
			message: 'webview: native UI call must run on the main thread'
		}
	}
}

// enqueue_dispatch_task pins `cb` and returns its task ID.
fn enqueue_dispatch_task(cb DispatchFn) u64 {
	mut st := unsafe { g_dispatcher }
	st.mu.lock()
	defer { st.mu.unlock() }
	id := st.next_task_id
	st.next_task_id++
	st.tasks[id] = &DispatchTask{
		cb: cb
	}
	return id
}

// run_dispatched_task pops and invokes the queued task for `task_id`.
fn run_dispatched_task(task_id u64) {
	mut st := unsafe { g_dispatcher }
	st.mu.lock()
	task := st.tasks[task_id] or {
		st.mu.unlock()
		return
	}
	st.tasks.delete(task_id)
	st.mu.unlock()
	if task.cb != unsafe { nil } {
		task.cb()
	}
}

// enqueue_eval_task pins `cb` and returns its eval correlation ID.
fn enqueue_eval_task(cb EvalCallback) u64 {
	mut st := unsafe { g_dispatcher }
	st.mu.lock()
	defer { st.mu.unlock() }
	id := st.next_eval_id
	st.next_eval_id++
	st.evals[id] = &EvalTask{
		cb: cb
	}
	return id
}

// complete_eval_task pops and invokes the `EvalCallback` for `eval_id`.
fn complete_eval_task(eval_id u64, result string, err_msg string) {
	mut st := unsafe { g_dispatcher }
	st.mu.lock()
	task := st.evals[eval_id] or {
		st.mu.unlock()
		return
	}
	st.evals.delete(eval_id)
	st.mu.unlock()
	if task.cb != unsafe { nil } {
		task.cb(result, err_msg)
	}
}

// pending_dispatch_count returns the number of queued main-thread dispatch tasks.
pub fn pending_dispatch_count() int {
	mut st := unsafe { g_dispatcher }
	st.mu.lock()
	defer { st.mu.unlock() }
	return st.tasks.len
}

// flush_pending_dispatches executes queued `dispatch_main` tasks on the UI
// main thread and returns the number of executed tasks (primarily for tests).
pub fn flush_pending_dispatches() int {
	if !is_main_thread() {
		return 0
	}
	mut st := unsafe { g_dispatcher }
	st.mu.lock()
	mut ids := st.tasks.keys()
	st.mu.unlock()
	ids.sort()
	mut ran := 0
	for id in ids {
		run_dispatched_task(id)
		ran++
	}
	return ran
}

// dispatch_main schedules `cb` to run asynchronously on the GUI main thread
// (`g_idle_add` on Linux, `dispatch_async_f(dispatch_get_main_queue())` on
// Darwin, `PostMessageW` on Windows). Returns `InvalidConfigError` if `cb` is nil.
pub fn dispatch_main(cb DispatchFn) ! {
	if cb == unsafe { nil } {
		return InvalidConfigError{
			message: 'webview: dispatch_main requires a non-nil callback'
		}
	}
	task_id := enqueue_dispatch_task(cb)
	$if linux {
		unsafe {
			C.g_idle_add(voidptr(on_linux_idle_dispatch), voidptr(task_id))
		}
		return
	} $else $if darwin {
		unsafe {
			C.vulpi_darwin_dispatch_main(voidptr(on_darwin_main_dispatch),
				voidptr(task_id))
		}
		return
	} $else $if windows {
		unsafe {
			C.vulpi_wv2_dispatch_main(voidptr(on_windows_main_dispatch),
				voidptr(task_id))
		}
		return
	} $else {
		run_dispatched_task(task_id)
	}
}

// reset_dispatcher clears recorded main thread and queued tasks (tests only).
pub fn reset_dispatcher() {
	mut st := unsafe { g_dispatcher }
	st.mu.lock()
	defer { st.mu.unlock() }
	st.main_tid_set = false
	st.main_tid = 0
	st.tasks.clear()
	st.evals.clear()
	st.next_task_id = 1
	st.next_eval_id = 1
}
