module webview

import os
import vulpi.capabilities

// test_convert_file_src_unicode_windows_and_security verifies path-to-URL encoding.
fn test_convert_file_src_unicode_windows_and_security() {
	u_posix := convert_file_src('/tmp/my media/café song.mp3', 'asset')!
	assert u_posix == 'asset://localhost/tmp/my%20media/caf%C3%A9%20song.mp3'

	u_win := convert_file_src('C:\\Users\\Alice\\My Video.mp4', 'asset')!
	assert u_win.starts_with('asset://localhost/C%3A/Users/Alice/My%20Video.mp4')

	for bad_scheme in ['http', 'https', 'file', 'javascript', 'data', 'vulpi'] {
		convert_file_src('/tmp/a.txt', bad_scheme) or { continue }
		assert false, 'expected forbidden protocol ${bad_scheme} to fail'
	}
}

// test_asset_registry_grant_range_streaming_and_revocation verifies end-to-end AssetRegistry.
fn test_asset_registry_grant_range_streaming_and_revocation() {
	tmp := os.join_path(os.temp_dir(), 'vulpi_asset_reg_${os.getpid()}')
	os.rmdir_all(tmp) or {}
	os.mkdir_all(tmp)!
	defer { os.rmdir_all(tmp) or {} }

	media_path := os.join_path(tmp, 'clip.mp4')
	os.write_file(media_path, '0123456789ABCDEF')!

	mut grants := capabilities.new_grant_registry()
	mut reg := new_asset_registry()
	reg.attach_grants(grants, true)

	// Without a grant, registration fails closed.
	reg.register_asset(path: media_path) or {
		assert err.msg().contains('grant denied')
		_ := grants.grant(path: media_path, mode: .read, webview_id: 'main')!
		asset := reg.register_asset(path: media_path, webview_id: 'main')!
		assert asset.url.starts_with('asset://localhost/')
		assert asset.mime_type == 'video/mp4'
		assert asset.size == 16

		mut proto := new_protocol_registry()
		reg.install(mut proto, 'asset')!

		// 206 Partial Content stream request (no full RAM buffering).
		r206 := proto.resolve_request(ProtocolRequest{
			uri:    asset.url
			method: 'GET'
			range:  'bytes=4-9'
		})!
		assert r206.status == 206
		assert r206.headers['Content-Range'] == 'bytes 4-9/16'
		assert r206.file_path != ''
		slice := read_protocol_file_slice(r206.file_path, r206.range_start, r206.range_end)!
		assert slice.bytestr() == '456789'

		// Revocation immediately blocks further asset reads (403).
		assert reg.revoke(asset.url)
		r403 := proto.resolve_request(ProtocolRequest{
			uri:    asset.url
			method: 'GET'
		})!
		assert r403.status == 403
		return
	}
	assert false, 'expected ungranted asset registration to fail closed'
}

// test_large_file_range_math_over_1gib verifies u64 Range math > 1 GiB without buffering.
fn test_large_file_range_math_over_1gib() {
	five_gib := u64(5) * 1024 * 1024 * 1024
	start, end := parse_byte_range('bytes=4294967296-4294968319', five_gib)!
	assert start == u64(4294967296)
	assert end == u64(4294968319)
}
