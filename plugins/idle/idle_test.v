module idle

// test_idle_detector_and_wire_formatting verifies idle reporting and null fallback.
fn test_idle_detector_and_wire_formatting() {
	det_some := IdleDetector{
		query: fn () ?u64 {
			return u64(4250)
		}
	}
	assert det_some.user_idle_ms()? == 4250
	assert det_some.user_idle_json() == '4250'

	det_none := IdleDetector{
		query: fn () ?u64 {
			return none
		}
	}
	assert det_none.user_idle_ms() == none
	assert det_none.user_idle_json() == 'null'

	// Host probe must never crash even in headless CI containers.
	_ = user_idle_ms()
}
