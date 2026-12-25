package nfs

import "core:encoding/endian"
import "core:net"
import "core:sys/posix"
import "core:time"

@(private)
RPC_VERSION :: u32(2)
@(private)
RPC_CALL :: u32(0)
@(private)
RPC_REPLY :: u32(1)
@(private)
RPC_MSG_ACCEPTED :: u32(0)
@(private)
RPC_SUCCESS :: u32(0)
@(private)
AUTH_NONE :: u32(0)
@(private)
AUTH_UNIX :: u32(1)

@(private)
PMAP_PROG :: u32(100000)
@(private)
PMAP_VERS :: u32(2)
@(private)
PMAP_PROC_GETPORT :: u32(3)
@(private)
IPPROTO_TCP :: u32(6)

@(private)
MOUNT_PROG :: u32(100005)
@(private)
MOUNT_VERS :: u32(3)
@(private)
MOUNT_PROC_MNT :: u32(1)

@(private)
NFS_PROG :: u32(100003)
@(private)
NFS_VERS :: u32(3)
@(private)
NFS3_PROC_GETATTR :: u32(1)
@(private)
NFS3_PROC_LOOKUP :: u32(3)
@(private)
NFS3_PROC_READ :: u32(6)
@(private)
NFS3_PROC_READDIRPLUS :: u32(17)

@(private)
RPC_MAX_RECORD :: 4 * 1024 * 1024

@(private)
dial_tcp_timeout :: proc(
	host: string,
	port: int,
	timeout_ms: int,
) -> (
	sock: net.TCP_Socket,
	ok: bool,
) {
	s, err := net.dial_tcp(host, port)
	if err != nil {return {}, false}
	d := time.Duration(max(1000, timeout_ms)) * time.Millisecond
	_ = net.set_option(s, .Receive_Timeout, d)
	_ = net.set_option(s, .Send_Timeout, d)
	_ = net.set_option(s, .TCP_Nodelay, true)
	return s, true
}

@(private)
send_all :: proc(sock: net.TCP_Socket, data: []u8) -> bool {
	sent := 0
	for sent < len(data) {
		n, err := net.send_tcp(sock, data[sent:])
		if err != nil || n <= 0 {return false}
		sent += n
	}
	return true
}

@(private)
recv_exact :: proc(sock: net.TCP_Socket, buf: []u8) -> bool {
	got := 0
	for got < len(buf) {
		n, err := net.recv_tcp(sock, buf[got:])
		if err != nil || n <= 0 {return false}
		got += n
	}
	return true
}

@(private)
build_rpc_call :: proc(
	xid, prog, vers, proc_num: u32,
	args: []u8,
	uid, gid: u32,
	allocator := context.temp_allocator,
) -> []u8 {
	cred := xdr_writer_init(32, context.temp_allocator)
	xdr_put_u32(&cred, 0) // stamp
	xdr_put_string(&cred, "xenon")
	xdr_put_u32(&cred, uid)
	xdr_put_u32(&cred, gid)
	xdr_put_u32(&cred, 0) // aux gids

	w := xdr_writer_init(64 + len(args), allocator)
	xdr_put_u32(&w, 0) // record marking placeholder
	xdr_put_u32(&w, xid)
	xdr_put_u32(&w, RPC_CALL)
	xdr_put_u32(&w, RPC_VERSION)
	xdr_put_u32(&w, prog)
	xdr_put_u32(&w, vers)
	xdr_put_u32(&w, proc_num)
	xdr_put_u32(&w, AUTH_UNIX)
	xdr_put_opaque(&w, cred.buf[:])
	xdr_put_u32(&w, AUTH_NONE)
	xdr_put_u32(&w, 0)
	append(&w.buf, ..args)

	body_len := u32(len(w.buf) - 4)
	endian.put_u32(w.buf[0:4], .Big, 0x80000000 | body_len)
	return w.buf[:]
}

@(private)
recv_rpc_record :: proc(
	sock: net.TCP_Socket,
	allocator := context.allocator,
) -> (
	record: []u8,
	ok: bool,
) {
	out := make([dynamic]u8, 0, 256, allocator)
	defer if !ok {delete(out)}
	for {
		hdr: [4]u8
		if !recv_exact(sock, hdr[:]) {return nil, false}
		word, _ := endian.get_u32(hdr[:], .Big)
		last := (word & 0x80000000) != 0
		frag_len := int(word & 0x7fffffff)
		if frag_len < 0 || len(out) + frag_len > RPC_MAX_RECORD {return nil, false}
		if frag_len > 0 {
			old := len(out)
			resize(&out, old + frag_len)
			if !recv_exact(sock, out[old:]) {return nil, false}
		}
		if last {break}
	}
	return out[:], true
}

@(private)
parse_rpc_reply :: proc(record: []u8) -> (xid: u32, body: XDR_Reader, ok: bool) {
	r := XDR_Reader {
		data = record,
	}
	xid = xdr_get_u32(&r) or_return
	msg_type := xdr_get_u32(&r) or_return
	if msg_type != RPC_REPLY {return 0, {}, false}
	reply_stat := xdr_get_u32(&r) or_return
	if reply_stat != RPC_MSG_ACCEPTED {return 0, {}, false}
	_ = xdr_get_u32(&r) or_return // verf flavor
	_ = xdr_get_opaque(&r) or_return // verf body
	accept_stat := xdr_get_u32(&r) or_return
	if accept_stat != RPC_SUCCESS {return 0, {}, false}
	return xid, r, true
}

@(private)
rpc_call_oneshot :: proc(
	host: string,
	port: int,
	timeout_ms: int,
	xid, prog, vers, proc_num: u32,
	args: []u8,
	allocator := context.allocator,
) -> (
	record: []u8,
	body: XDR_Reader,
	ok: bool,
) {
	sock, dialed := dial_tcp_timeout(host, port, timeout_ms)
	if !dialed {return nil, {}, false}
	defer net.close(sock)
	msg := build_rpc_call(
		xid,
		prog,
		vers,
		proc_num,
		args,
		u32(posix.getuid()),
		u32(posix.getgid()),
		context.temp_allocator,
	)
	if !send_all(sock, msg) {return nil, {}, false}
	rec := recv_rpc_record(sock, allocator) or_return
	got_xid, r, parsed := parse_rpc_reply(rec)
	if !parsed || got_xid != xid {
		delete(rec, allocator)
		return nil, {}, false
	}
	return rec, r, true
}

@(private)
portmap_getport :: proc(
	host: string,
	prog, vers: u32,
	timeout_ms: int,
	pmap_port := 111,
) -> (
	port: int,
	ok: bool,
) {
	w := xdr_writer_init(16, context.temp_allocator)
	xdr_put_u32(&w, prog)
	xdr_put_u32(&w, vers)
	xdr_put_u32(&w, IPPROTO_TCP)
	xdr_put_u32(&w, 0)
	rec, r, called := rpc_call_oneshot(
		host,
		pmap_port,
		timeout_ms,
		1,
		PMAP_PROG,
		PMAP_VERS,
		PMAP_PROC_GETPORT,
		w.buf[:],
	)
	if !called {return 0, false}
	defer delete(rec)
	p := xdr_get_u32(&r) or_return
	if p == 0 || p > 65535 {return 0, false}
	return int(p), true
}

@(private)
mount_export :: proc(
	host: string,
	mount_port: int,
	export_path: string,
	timeout_ms: int,
) -> (
	fh: []u8,
	status: u32,
	ok: bool,
) {
	w := xdr_writer_init(len(export_path) + 8, context.temp_allocator)
	xdr_put_string(&w, export_path)
	rec, r, called := rpc_call_oneshot(
		host,
		mount_port,
		timeout_ms,
		2,
		MOUNT_PROG,
		MOUNT_VERS,
		MOUNT_PROC_MNT,
		w.buf[:],
	)
	if !called {return nil, 0, false}
	defer delete(rec)
	st := xdr_get_u32(&r) or_return
	if st != 0 {return nil, st, true}
	raw_fh := xdr_get_opaque(&r) or_return
	if len(raw_fh) == 0 {return nil, 0, false}
	fh = make([]u8, len(raw_fh))
	copy(fh, raw_fh)
	return fh, 0, true
}
