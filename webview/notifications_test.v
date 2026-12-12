module webview

fn test_notification_accepts_plain_unicode() {
	NotificationOptions{
		title: 'Vulpi 🦊'
		body:  'Saved <document>'
	}.validate()!
}

fn test_notification_rejects_empty_title() {
	NotificationOptions{ body: 'message' }.validate() or {
		assert err is InvalidConfigError
		return
	}
	assert false
}

fn test_notification_rejects_empty_body() {
	NotificationOptions{ title: 'title' }.validate() or {
		assert err is InvalidConfigError
		return
	}
	assert false
}

fn test_notification_rejects_nul() {
	NotificationOptions{
		title: 'Vulpi'
		body:  'bad\x00text'
	}.validate() or {
		assert err is InvalidConfigError
		return
	}
	assert false
}

fn test_notification_rejects_oversized_body() {
	NotificationOptions{
		title: 'Vulpi'
		body:  'a'.repeat(4097)
	}.validate() or {
		assert err is InvalidConfigError
		return
	}
	assert false
}

fn test_notification_closed_ticket_has_no_state() {
	mut ticket := NotificationTicket{}
	ticket.close()
	ticket.close()
	ticket.state() or {
		assert err is BackendError
		return
	}
	assert false
}
