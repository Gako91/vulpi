module power

// test_info_returns_clean_fallback_on_host verifies safe query on desktop or headless VM.
fn test_info_returns_clean_fallback_on_host() {
	got := info()
	assert got.platform_supported
	assert got.battery_percent >= -1 && got.battery_percent <= 100
}

// test_linux_power_supply_and_thermal_parsers covers AC, battery, and thermal mapping.
fn test_linux_power_supply_and_thermal_parsers() {
	assert thermal_state_from_millicelsius(0) == .unknown
	assert thermal_state_from_millicelsius(42_000) == .nominal
	assert thermal_state_from_millicelsius(70_000) == .fair
	assert thermal_state_from_millicelsius(85_000) == .serious
	assert thermal_state_from_millicelsius(98_000) == .critical

	on_ac := parse_linux_power_supply('1', '88', 'Charging', .nominal)
	assert on_ac.source == .ac
	assert !on_ac.on_battery
	assert on_ac.has_battery
	assert on_ac.battery_percent == 88

	on_bat := parse_linux_power_supply('0', '15', 'Discharging', .fair)
	assert on_bat.source == .battery
	assert on_bat.on_battery
	assert on_bat.battery_percent == 15
	assert on_bat.thermal == .fair

	headless := parse_linux_power_supply('', '', '', .unknown)
	assert headless.source == .unknown
	assert !headless.has_battery
	assert headless.battery_percent == -1
}

// test_pmset_parser_and_monitor_transitions verifies macOS parsing and sleep/wake/battery events.
fn test_pmset_parser_and_monitor_transitions() {
	mac := parse_pmset_batt("Now drawing from 'Battery Power'\n -InternalBattery-0 (id=1)	42%; discharging; 1:30 remaining")
	assert mac.source == .battery
	assert mac.on_battery
	assert mac.battery_percent == 42

	mut mon := new_monitor(20)
	initial := mon.update(PowerInfo{ source: .ac, has_battery: true, battery_percent: 50, thermal: .nominal })
	assert initial.len == 0
	events := mon.update(PowerInfo{ source: .battery, on_battery: true, has_battery: true, battery_percent: 18, thermal: .fair })
	assert events.len == 3
	assert events[0].kind == .ac_disconnected
	assert events[1].kind == .battery_low
	assert events[2].kind == .thermal_changed
	sleep_ev := mon.record_sleep_wake(false, 'lid_close')
	assert sleep_ev.kind == .sleep
	wake_ev := mon.record_sleep_wake(true, 'lid_open')
	assert wake_ev.kind == .wake
	assert mon.events.len == 5
}
