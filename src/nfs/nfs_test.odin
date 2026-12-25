#+test
package nfs

import "core:encoding/endian"
import "core:fmt"
import "core:net"
import "core:slice"
import "core:sync"
import "core:testing"
import "core:thread"

@(private = "file")
Mock_Server :: struct {
	listener: net.TCP_Socket,
	port:     int,
	stop:     bool,
	t:        ^thread.Thread,
}

@(private = "file")
write_fattr3 :: proc(w: ^XDR_Writer, ftype: u32, size: u64, fileid: u64, mtime_sec: u32) {
	xdr_put_u32(w, ftype)
	xdr_put_u32(w, ftype == NF3_DIR ? 0o755 : 0o644)
	xdr_put_u32(w, 1) // nlink
	xdr_put_u32(w, 0) // uid
	xdr_put_u32(w, 0) // gid
	xdr_put_u64(w, size)
	xdr_put_u64(w, size) // used
	xdr_put_u64(w, 0) // rdev
	xdr_put_u64(w, 1) // fsid
	xdr_put_u64(w, fileid)
	xdr_put_u64(w, 0) // atime
	xdr_put_u32(w, mtime_sec)
	xdr_put_u32(w, 0)
	xdr_put_u64(w, 0) // ctime
}

@(private = "file")
send_rpc_reply :: proc(sock: net.TCP_Socket, xid: u32, body: []u8) -> bool {
	w := xdr_writer_init(32 + len(body), context.temp_allocator)
	xdr_put_u32(&w, 0)
	xdr_put_u32(&w, xid)
	xdr_put_u32(&w, RPC_REPLY)
	xdr_put_u32(&w, RPC_MSG_ACCEPTED)
	xdr_put_u32(&w, AUTH_NONE)
	xdr_put_u32(&w, 0)
	xdr_put_u32(&w, RPC_SUCCESS)
	append(&w.buf, ..body)
	endian.put_u32(w.buf[0:4], .Big, 0x80000000 | u32(len(w.buf) - 4))
	return send_all(sock, w.buf[:])
}

@(private = "file")
mock_handle_conn :: proc(sock: net.TCP_Socket, port: int) {
	defer net.close(sock)
	file_a := "hello world from pure odin nfsv3!"
	file_b := "second file payload"

	for {
		free_all(context.temp_allocator)
		rec, got := recv_rpc_record(sock, context.temp_allocator)
		if !got {return}
		r := XDR_Reader {
			data = rec,
		}
		xid, ok0 := xdr_get_u32(&r)
		_, ok1 := xdr_get_u32(&r) // msg_type
		_, ok2 := xdr_get_u32(&r) // rpcvers
		prog, ok3 := xdr_get_u32(&r)
		_, ok4 := xdr_get_u32(&r) // vers
		proc_num, ok5 := xdr_get_u32(&r)
		_, ok6 := xdr_get_u32(&r) // cred flavor
		_, ok7 := xdr_get_opaque(&r) // cred body
		_, ok8 := xdr_get_u32(&r) // verf flavor
		_, ok9 := xdr_get_opaque(&r) // verf body
		if !(ok0 && ok1 && ok2 && ok3 && ok4 && ok5 && ok6 && ok7 && ok8 && ok9) {return}

		out := xdr_writer_init(256, context.temp_allocator)
		switch prog {
		case PMAP_PROG:
			xdr_put_u32(&out, u32(port))
		case MOUNT_PROG:
			path, _ := xdr_get_string(&r)
			if path == "/data" {
				xdr_put_u32(&out, 0) // MNT3_OK
				xdr_put_opaque(&out, transmute([]u8)string("fh:root"))
				xdr_put_u32(&out, 0)
			} else {
				xdr_put_u32(&out, 13) // MNT3ERR_ACCES -> exercises ancestor walk
			}
		case NFS_PROG:
			switch proc_num {
			case NFS3_PROC_LOOKUP:
				dir_fh, _ := xdr_get_opaque(&r)
				name, _ := xdr_get_string(&r)
				if string(dir_fh) == "fh:root" && name == "movies" {
					xdr_put_u32(&out, 0)
					xdr_put_opaque(&out, transmute([]u8)string("fh:movies"))
					xdr_put_u32(&out, 1)
					write_fattr3(&out, NF3_DIR, 4096, 2, 1700000000)
					xdr_put_u32(&out, 0)
				} else if string(dir_fh) == "fh:movies" && name == "a file.txt" {
					xdr_put_u32(&out, 0)
					xdr_put_opaque(&out, transmute([]u8)string("fh:a"))
					xdr_put_u32(&out, 1)
					write_fattr3(&out, NF3_REG, u64(len(file_a)), 3, 1700000010)
					xdr_put_u32(&out, 0)
				} else if string(dir_fh) == "fh:movies" && name == "b.txt" {
					xdr_put_u32(&out, 0)
					xdr_put_opaque(&out, transmute([]u8)string("fh:b"))
					xdr_put_u32(&out, 1)
					write_fattr3(&out, NF3_REG, u64(len(file_b)), 4, 1700000020)
					xdr_put_u32(&out, 0)
				} else {
					xdr_put_u32(&out, 2) // NFS3ERR_NOENT
					xdr_put_u32(&out, 0)
				}
			case NFS3_PROC_READ:
				fh, _ := xdr_get_opaque(&r)
				off, _ := xdr_get_u64(&r)
				cnt, _ := xdr_get_u32(&r)
				src := ""
				switch string(fh) {
				case "fh:a":
					src = file_a
				case "fh:b":
					src = file_b
				}
				if src == "" {
					xdr_put_u32(&out, 2)
					xdr_put_u32(&out, 0)
				} else {
					xdr_put_u32(&out, 0)
					xdr_put_u32(&out, 1)
					write_fattr3(&out, NF3_REG, u64(len(src)), 3, 1700000010)
					start := int(min(off, u64(len(src))))
					end := min(len(src), start + int(cnt))
					chunk := transmute([]u8)src[start:end]
					xdr_put_u32(&out, u32(len(chunk)))
					xdr_put_u32(&out, end >= len(src) ? 1 : 0)
					xdr_put_opaque(&out, chunk)
				}
			case NFS3_PROC_READDIRPLUS:
				_, _ = xdr_get_opaque(&r)
				cookie, _ := xdr_get_u64(&r)
				xdr_put_u32(&out, 0)
				xdr_put_u32(&out, 0) // dir_attr
				verf: [8]u8 = {1, 2, 3, 4, 5, 6, 7, 8}
				xdr_put_fixed(&out, verf[:])
				if cookie == 0 {
					// Page 1: "." and "a file.txt"
					xdr_put_u32(&out, 1)
					xdr_put_u64(&out, 2)
					xdr_put_string(&out, ".")
					xdr_put_u64(&out, 1)
					xdr_put_u32(&out, 1)
					write_fattr3(&out, NF3_DIR, 4096, 2, 1700000000)
					xdr_put_u32(&out, 0)

					xdr_put_u32(&out, 1)
					xdr_put_u64(&out, 3)
					xdr_put_string(&out, "a file.txt")
					xdr_put_u64(&out, 2)
					xdr_put_u32(&out, 1)
					write_fattr3(&out, NF3_REG, u64(len(file_a)), 3, 1700000010)
					xdr_put_u32(&out, 0)

					xdr_put_u32(&out, 0) // end of list
					xdr_put_u32(&out, 0) // eof = false -> exercises multi-page cookie
				} else {
					// Page 2: "b.txt"
					xdr_put_u32(&out, 1)
					xdr_put_u64(&out, 4)
					xdr_put_string(&out, "b.txt")
					xdr_put_u64(&out, 3)
					xdr_put_u32(&out, 1)
					write_fattr3(&out, NF3_REG, u64(len(file_b)), 4, 1700000020)
					xdr_put_u32(&out, 0)

					xdr_put_u32(&out, 0)
					xdr_put_u32(&out, 1) // eof = true
				}
			}
		}
		if !send_rpc_reply(sock, xid, out.buf[:]) {return}
	}
}

@(private = "file")
mock_server_proc :: proc(t: ^thread.Thread) {
	srv := cast(^Mock_Server)t.data
	for !sync.atomic_load(&srv.stop) {
		conn, _, err := net.accept_tcp(srv.listener)
		if err != nil {break}
		mock_handle_conn(conn, srv.port)
	}
}

@(test)
nfsv3_client_connect_list_read_seek_open_url_and_batch :: proc(t: ^testing.T) {
	listener, l_err := net.listen_tcp({net.IP4_Loopback, 0})
	assert(l_err == nil)
	ep, b_err := net.bound_endpoint(listener)
	assert(b_err == nil)

	srv := new(Mock_Server)
	srv.listener = listener
	srv.port = ep.port
	srv.t = thread.create(mock_server_proc)
	srv.t.data = srv
	thread.start(srv.t)
	defer {
		sync.atomic_store(&srv.stop, true)
		net.close(srv.listener)
		thread.join(srv.t)
		thread.destroy(srv.t)
		free(srv)
	}

	export_url := fmt.tprintf("nfs://127.0.0.1/data?portmap=%d", srv.port)
	client, err := connect(export_url)
	defer delete(err)
	if !testing.expect(t, client != nil && err == "", err) {return}
	defer destroy(client)

	// Multi-page READDIRPLUS
	entries, listed := list_dir(client, "/movies")
	if testing.expect(t, listed && len(entries) == 2) {
		testing.expect_value(t, entries[0].name, "a file.txt")
		testing.expect_value(t, entries[1].name, "b.txt")
		testing.expect(t, !entries[0].is_dir && entries[0].size == 33)
	}
	for e in entries {delete(e.name)}
	delete(entries)

	// read_all
	all, read_ok := read_all(client, "/movies/a file.txt")
	if testing.expect(t, read_ok) {
		testing.expect_value(t, string(all), "hello world from pure odin nfsv3!")
		delete(all)
	}

	// Pipelined read_many
	cancelled := false
	reqs := [2]Read_Request {
		{path = "/movies/a file.txt", size = 33},
		{path = "/movies/b.txt", size = 19},
	}
	read_many(client, reqs[:], &cancelled)
	defer for r in reqs {delete(r.data)}
	testing.expect(
		t,
		reqs[0].error == 0 && string(reqs[0].data) == "hello world from pure odin nfsv3!",
	)
	testing.expect(t, reqs[1].error == 0 && string(reqs[1].data) == "second file payload")

	// Close first client before opening second against single-threaded mock server.
	destroy(client)
	client = nil

	// open_url with ancestor mount walk + percent-encoded space + seek
	full := fmt.tprintf("nfs://127.0.0.1/data/movies/a%%20file.txt?portmap=%d", srv.port)
	c2, f2, err2 := open_url(full)
	defer delete(err2)
	if testing.expect(t, c2 != nil && f2 != nil && err2 == "", err2) {
		defer destroy(c2)
		defer close(f2)
		pos, s_ok := seek(f2, 6, 0)
		testing.expect(t, s_ok && pos == 6)
		buf: [5]u8
		n := read(c2, f2, buf[:])
		testing.expect(t, n == 5 && string(buf[:]) == "world")
	}
}

@(test)
media_urls_escape_names_and_keep_mount_options :: proc(t: ^testing.T) {
	url := file_url("nfs://server/data?version=4.2", "/media/movies/A & B/A #1 100%.mkv")
	defer delete(url)
	testing.expect_value(
		t,
		url,
		"nfs://server/data/media/movies/A%20%26%20B/A%20%231%20100%25.mkv?version=4.2",
	)
	plain := file_url("nfs://server/data/", "/media/film.mkv")
	defer delete(plain)
	testing.expect_value(t, plain, "nfs://server/data/media/film.mkv")
}

@(test)
cancelled_batch_does_not_start_any_network_operations :: proc(t: ^testing.T) {
	cancelled := true
	requests := [2]Read_Request{{path = "/a.nfo", size = 20}, {path = "/b.nfo", size = 20}}
	read_many(nil, requests[:], &cancelled)
	for request in requests {testing.expect_value(t, request.error, i32(-125)); testing.expect(t, request.data == nil)}
}

@(test)
oversized_metadata_is_rejected_before_allocation_or_network_access :: proc(t: ^testing.T) {
	cancelled: bool
	requests := [1]Read_Request{{path = "/oversized.nfo", size = 3 * 1024 * 1024}}
	read_many(nil, requests[:], &cancelled)
	testing.expect_value(t, requests[0].error, i32(-27))
	testing.expect(t, requests[0].data == nil)
}

@(test)
cached_metadata_does_not_start_network_operations :: proc(t: ^testing.T) {
	cancelled: bool
	first := []u8{1, 2, 3}
	second := []u8{4, 5}
	requests := [2]Read_Request {
		{path = "/a.nfo", size = 3, data = first},
		{path = "/b.nfo", size = 2, data = second},
	}
	read_many(nil, requests[:], &cancelled)
	testing.expect(
		t,
		slice.equal(requests[0].data, first) && slice.equal(requests[1].data, second),
	)
	for request in requests {testing.expect_value(t, request.error, i32(0))}
}
