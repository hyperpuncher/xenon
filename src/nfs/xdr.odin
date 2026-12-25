package nfs

import "core:encoding/endian"

@(private)
XDR_Writer :: struct {
	buf: [dynamic]u8,
}

@(private)
xdr_writer_init :: proc(cap := 256, allocator := context.temp_allocator) -> XDR_Writer {
	return {buf = make([dynamic]u8, 0, cap, allocator)}
}

@(private)
xdr_put_u32 :: proc(w: ^XDR_Writer, v: u32) {
	b: [4]u8
	endian.put_u32(b[:], .Big, v)
	append(&w.buf, ..b[:])
}

@(private)
xdr_put_u64 :: proc(w: ^XDR_Writer, v: u64) {
	b: [8]u8
	endian.put_u64(b[:], .Big, v)
	append(&w.buf, ..b[:])
}

@(private)
xdr_put_fixed :: proc(w: ^XDR_Writer, data: []u8) {
	append(&w.buf, ..data)
	pad := (4 - (len(data) & 3)) & 3
	for _ in 0 ..< pad {append(&w.buf, 0)}
}

@(private)
xdr_put_opaque :: proc(w: ^XDR_Writer, data: []u8) {
	xdr_put_u32(w, u32(len(data)))
	xdr_put_fixed(w, data)
}

@(private)
xdr_put_string :: proc(w: ^XDR_Writer, s: string) {
	xdr_put_opaque(w, transmute([]u8)s)
}

@(private)
XDR_Reader :: struct {
	data: []u8,
	pos:  int,
}

@(private)
xdr_get_u32 :: proc(r: ^XDR_Reader) -> (v: u32, ok: bool) {
	if r.pos + 4 > len(r.data) {return 0, false}
	v, ok = endian.get_u32(r.data[r.pos:r.pos + 4], .Big)
	r.pos += 4
	return
}

@(private)
xdr_get_u64 :: proc(r: ^XDR_Reader) -> (v: u64, ok: bool) {
	if r.pos + 8 > len(r.data) {return 0, false}
	v, ok = endian.get_u64(r.data[r.pos:r.pos + 8], .Big)
	r.pos += 8
	return
}

@(private)
xdr_get_fixed :: proc(r: ^XDR_Reader, n: int) -> (out: []u8, ok: bool) {
	if n < 0 || r.pos + n > len(r.data) {return nil, false}
	padded := n + ((4 - (n & 3)) & 3)
	if r.pos + padded > len(r.data) {return nil, false}
	out = r.data[r.pos:r.pos + n]
	r.pos += padded
	return out, true
}

@(private)
xdr_get_opaque :: proc(r: ^XDR_Reader) -> (out: []u8, ok: bool) {
	n := xdr_get_u32(r) or_return
	if n > u32(len(r.data) - r.pos) {return nil, false}
	return xdr_get_fixed(r, int(n))
}

@(private)
xdr_get_string :: proc(r: ^XDR_Reader) -> (s: string, ok: bool) {
	raw := xdr_get_opaque(r) or_return
	return string(raw), true
}

@(private)
Fattr3 :: struct {
	type:     u32,
	mode:     u32,
	size:     u64,
	fileid:   u64,
	mtime_ns: i64,
}

@(private)
xdr_get_fattr3 :: proc(r: ^XDR_Reader) -> (attr: Fattr3, ok: bool) {
	attr.type = xdr_get_u32(r) or_return
	attr.mode = xdr_get_u32(r) or_return
	_ = xdr_get_u32(r) or_return // nlink
	_ = xdr_get_u32(r) or_return // uid
	_ = xdr_get_u32(r) or_return // gid
	attr.size = xdr_get_u64(r) or_return
	_ = xdr_get_u64(r) or_return // used
	_ = xdr_get_u64(r) or_return // rdev (specdata1 + specdata2)
	_ = xdr_get_u64(r) or_return // fsid
	attr.fileid = xdr_get_u64(r) or_return
	_ = xdr_get_u64(r) or_return // atime (sec + nsec)
	m_sec := xdr_get_u32(r) or_return
	m_nsec := xdr_get_u32(r) or_return
	_ = xdr_get_u64(r) or_return // ctime (sec + nsec)
	attr.mtime_ns = i64(m_sec) * 1_000_000_000 + i64(m_nsec)
	return attr, true
}

@(private)
xdr_get_post_op_attr :: proc(r: ^XDR_Reader) -> (attr: Fattr3, present: bool, ok: bool) {
	follows := xdr_get_u32(r) or_return
	if follows == 0 {return {}, false, true}
	attr = xdr_get_fattr3(r) or_return
	return attr, true, true
}

@(private)
xdr_get_post_op_fh3 :: proc(r: ^XDR_Reader) -> (fh: []u8, present: bool, ok: bool) {
	follows := xdr_get_u32(r) or_return
	if follows == 0 {return nil, false, true}
	fh = xdr_get_opaque(r) or_return
	return fh, true, true
}
