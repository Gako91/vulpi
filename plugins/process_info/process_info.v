// Module vulpi.plugins.process_info provides read-only introspection of
// the current application process (PID, parent PID, executable path,
// working directory, uptime, and RSS memory usage).
//
// Ownership boundary: this module strictly inspects the current process
// only and NEVER spawns or manages child processes (which belong to the
// reserved `sidecar` capability).
module process_info

import os
import time

$if linux {
	fn C.sysconf(name i32) i64
}

$if macos {
	#include <sys/resource.h>

	struct C.rusage {
		ru_maxrss int
	}

	fn C.getrusage(who i32, usage &C.rusage) i32
}

$if windows {
	#define PSAPI_VERSION 2
	#include <windows.h>
	#include <psapi.h>

	@[typedef]
	struct C.PROCESS_MEMORY_COUNTERS {
		cb                         u32
		PageFaultCount             u32
		PeakWorkingSetSize         usize
		WorkingSetSize             usize
		QuotaPeakPagedPoolUsage    usize
		QuotaPagedPoolUsage        usize
		QuotaPeakNonPagedPoolUsage usize
		QuotaNonPagedPoolUsage     usize
		PagefileUsage              usize
		PeakPagefileUsage          usize
	}

	fn C.K32GetProcessMemoryInfo(voidptr, &C.PROCESS_MEMORY_COUNTERS, u32) bool
}

// ProcessInfo describes the current running Vulpi application process.
pub struct ProcessInfo {
pub:
	// pid is the OS process identifier of the current process.
	pid int
	// ppid is the parent process identifier of the current process.
	ppid int
	// executable is the resolved path to the current executable binary.
	executable string
	// cwd is the current working directory.
	cwd string
	// uptime_ms is elapsed monotonic milliseconds since tracker initialization
	// or OS process start when available.
	uptime_ms i64
	// rss_bytes is current resident set size (physical RAM) in bytes.
	rss_bytes u64
}

// Tracker records a monotonic start instant to compute current process uptime.
pub struct Tracker {
pub:
	// start_ns is the monotonic nanosecond timestamp at initialization.
	start_ns i64
}

// new_tracker creates a `Tracker` anchored at the current monotonic instant.
pub fn new_tracker() Tracker {
	return Tracker{
		start_ns: i64(time.sys_mono_now())
	}
}

// uptime_ms returns non-negative elapsed milliseconds tracked by `t`.
pub fn (t Tracker) uptime_ms() i64 {
	now_ns := i64(time.sys_mono_now())
	delta := now_ns - t.start_ns
	return if delta > 0 { delta / 1_000_000 } else { 0 }
}

// current_rss_bytes returns the resident set size of the current process in bytes.
pub fn current_rss_bytes() u64 {
	$if linux {
		if content := os.read_file('/proc/self/statm') {
			fields := content.trim_space().split(' ')
			if fields.len >= 2 {
				pages := fields[1].u64()
				page_size := C.sysconf(C._SC_PAGESIZE)
				if page_size > 0 {
					return pages * u64(page_size)
				}
			}
		}
		return 0
	} $else $if macos {
		mut usage := C.rusage{}
		if C.getrusage(0, &usage) == 0 && usage.ru_maxrss > 0 {
			return u64(usage.ru_maxrss)
		}
		return 0
	} $else $if windows {
		mut pmc := C.PROCESS_MEMORY_COUNTERS{}
		pmc.cb = u32(sizeof(pmc))
		if C.K32GetProcessMemoryInfo(C.GetCurrentProcess(), &pmc, pmc.cb) {
			return u64(pmc.WorkingSetSize)
		}
		return 0
	} $else {
		return 0
	}
}

// snapshot returns `ProcessInfo` using `t` for uptime calculation.
pub fn (t Tracker) snapshot() ProcessInfo {
	return ProcessInfo{
		pid:        os.getpid()
		ppid:       os.getppid()
		executable: os.executable()
		cwd:        os.getwd()
		uptime_ms:  t.uptime_ms()
		rss_bytes:  current_rss_bytes()
	}
}

// current returns `ProcessInfo` for the current running process.
pub fn current() ProcessInfo {
	mut uptime := i64(0)
	$if linux {
		if st := os.stat('/proc/self') {
			delta_s := time.now().unix() - st.mtime
			if delta_s > 0 {
				uptime = delta_s * 1000
			}
		}
	}
	return ProcessInfo{
		pid:        os.getpid()
		ppid:       os.getppid()
		executable: os.executable()
		cwd:        os.getwd()
		uptime_ms:  uptime
		rss_bytes:  current_rss_bytes()
	}
}
