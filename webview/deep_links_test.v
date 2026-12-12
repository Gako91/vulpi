module webview

fn test_deep_link_exact_route() {
	route := DeepLinkRoute{
		scheme:    'myapp'
		authority: 'callback'
	}
	assert route.accepts('myapp://callback/oauth?code=demo')
	assert !route.accepts('other://callback')
	assert !route.accepts('myapp://callback.example')
	assert !route.accepts('myapp://callback:123')
	assert !route.accepts('myapp://callback@other')
	assert !route.accepts('myapp://callback/with space')
}

fn test_deep_link_startup_filter() {
	route := DeepLinkRoute{
		scheme:    'myapp'
		authority: 'callback'
	}
	assert route.from_args(['--debug', 'myapp://callback/ok', 'https://example.com'])! == [
		'myapp://callback/ok',
	]
}

fn test_deep_link_reserved_scheme() {
	DeepLinkRoute{
		scheme:    'https'
		authority: 'callback'
	}.validate() or {
		assert err.msg().contains('reserved')
		return
	}
	assert false
}

fn test_deep_link_empty_inbox() {
	mut inbox := DeepLinkInbox{}
	inbox.close()
	inbox.close()
	inbox.take(DeepLinkRoute{ scheme: 'myapp', authority: 'callback' }) or {
		assert err.msg().contains('closed')
		return
	}
	assert false
}
