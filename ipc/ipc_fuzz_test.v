module ipc

// Prng holds deterministic xorshift64 state for fuzz testing.
struct Prng {
mut:
	state u64
}

// next advances the xorshift64 state and returns the next word.
fn (mut p Prng) next() u64 {
	p.state ^= p.state << 13
	p.state ^= p.state >> 7
	p.state ^= p.state << 17
	return p.state
}

// bytes builds a deterministic pseudo-random byte sequence.
fn (mut p Prng) bytes(max_len int) []u8 {
	n := int(p.next() % u64(max_len + 1))
	mut out := []u8{len: n}
	for i in 0 .. n {
		out[i] = u8(p.next() & 0xff)
	}
	return out
}

// test_fuzz_ipc_message_and_channel_decoding exercises decode_message
// and decode_channel_frame against adversarial and PRNG-generated inputs.
fn test_fuzz_ipc_message_and_channel_decoding() {
	corpus := [
		'',
		'   ',
		'{',
		'[]',
		'null',
		'123',
		'{"id":"","command":"echo","payload":"x"}',
		'{"id":"1","command":"","payload":"x"}',
		'{"id":"1","command":"echo","payload":"\u0000\\n\\t\\"quote\\""}',
		'{"id":"' + 'a'.repeat(4096) + '","command":"echo","payload":"' + 'b'.repeat(4096) + '"}',
		'{"channel_id":"","event":"channel:1:data"}',
		'{"channel_id":"1","event":""}',
	]
	for item in corpus {
		_ = decode_message(item, 2048) or { Message{} }
		_ = decode_channel_frame(item, 2048) or { ChannelFrame{} }
	}
	mut prng := Prng{
		state: 0x9e3779b97f4a7c15
	}
	for _ in 0 .. 250 {
		raw := prng.bytes(512).bytestr()
		_ = decode_message(raw, 256) or { Message{} }
		_ = decode_channel_frame(raw, 256) or { ChannelFrame{} }
	}
	// Oversized input must always fail closed.
	big := '{"id":"1","command":"echo","payload":"' + 'x'.repeat(2048) + '"}'
	mut rejected := false
	decode_message(big, 512) or { rejected = err.msg().contains('exceeds max_bytes') }
	assert rejected
}

// test_fuzz_binary_envelope_and_assembler exercises binary decoding and
// chunk reassembly against corrupted metadata, bad base64, and bounds.
fn test_fuzz_binary_envelope_and_assembler() {
	bad_envelopes := [
		'',
		'{}',
		'{"id":"x","total_bytes":-1,"data_b64":""}',
		'{"id":"x","total_bytes":99999999,"data_b64":"AAAA"}',
		'{"id":"x","total_bytes":3,"data_b64":"not!base64"}',
		'{"id":"x","total_bytes":100,"data_b64":"Zm9v"}',
		'{"id":"","total_bytes":3,"data_b64":"Zm9v"}',
	]
	for raw in bad_envelopes {
		mut failed := false
		decode_binary_envelope(raw, 1024) or { failed = true }
		assert failed, 'expected bad binary envelope to fail: ${raw}'
	}

	mut assembler := new_binary_assembler(64)
	bad_chunks := [
		BinaryChunk{ id: '', index: 0, total_chunks: 1 },
		BinaryChunk{ id: 'c1', index: 0, total_chunks: 0 },
		BinaryChunk{ id: 'c1', index: -1, total_chunks: 2 },
		BinaryChunk{ id: 'c1', index: 2, total_chunks: 2 },
		BinaryChunk{ id: 'c1', index: 0, total_chunks: 1, total_bytes: 128 },
		BinaryChunk{ id: 'c1', index: 0, total_chunks: 1, total_bytes: 2, data_b64: '!!!' },
	]
	for ch in bad_chunks {
		mut failed := false
		assembler.add_chunk(ch) or { failed = true }
		assert failed
	}

	mut prng := Prng{
		state: 0x123456789abcdef0
	}
	for i in 0 .. 150 {
		raw := prng.bytes(256).bytestr()
		_ = decode_binary_envelope(raw, 128) or { BinaryPayload{} }
		_ = assembler.add_chunk(BinaryChunk{
			id:           'f-${i % 4}'
			index:        i % 3
			total_chunks: 2
			total_bytes:  8
			data_b64:     raw
		}) or { AssemblyResult{} }
	}
}
