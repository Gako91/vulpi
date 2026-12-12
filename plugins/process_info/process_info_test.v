module process_info

import os
import time

// test_current_process_info_reports_live_metadata verifies PID, exe, and RSS.
fn test_current_process_info_reports_live_metadata() {
	info := current()
	assert info.pid == os.getpid()
	assert info.pid > 0
	assert info.executable != ''
	assert info.cwd != ''
	assert info.uptime_ms >= 0
	$if linux {
		assert info.rss_bytes > 0
	}
}

// test_tracker_uptime_advances_monotonically verifies Tracker uptime measurement.
fn test_tracker_uptime_advances_monotonically() {
	tracker := new_tracker()
	time.sleep(15 * time.millisecond)
	snap := tracker.snapshot()
	assert snap.pid == os.getpid()
	assert snap.uptime_ms >= 10
}
