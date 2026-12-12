module webview

import os

fn test_single_instance_rejects_invalid_ids() {
	for id in ['', 'com..app', 'com/example', '../com.app'] {
		claim_instance(id) or {
			assert err.msg().contains('single instance:')
			continue
		}
		assert false
	}
}

fn test_single_instance_exclusion_and_release() {
	$if linux || darwin || windows {
		id := 'com.vulpi.test_${os.getpid()}'
		mut first := claim_instance(id)!
		assert first.acquired
		defer { first.guard.close() }
		mut second := claim_instance(id)!
		assert !second.acquired
		second.guard.close()
		first.guard.close()
		first.guard.close()
		mut third := claim_instance(id)!
		assert third.acquired
		third.guard.close()
	}
}
