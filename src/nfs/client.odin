package nfs

import "core:fmt"
import "core:net"
import "core:strconv"
import "core:strings"
import "core:sync"
import "core:sys/posix"

NF3_REG :: u32(1)
NF3_DIR :: u32(2)

Client :: struct {
	host:          string,
	nfs_port:      int,
	root_fh:       []u8,
	uid, gid:      u32,
	sock:          net.TCP_Socket,
	connected:     bool,
	next_xid:      u32,
	timeout_ms:    int,
	autoreconnect: int,
	last_error:    string,
	dir_cache:     map[string][]u8,
}

File :: struct {
	fh:     []u8,
	size:   u64,
	offset: u64,
}

Dir_Entry :: struct {
	name:     string,
	is_dir:   bool,
	size:     u64,
	mtime_ns: i64,
}

Read_Request :: struct {
	path:  string,
	size:  u64,
	data:  []u8,
	error: i32,
}

Parsed_URL :: struct {
	host:       string,
	path:       string,
	file:       string,
	nfs_port:   int,
	mount_port: int,
	pmap_port:  int,
}

destroy_parsed_url :: proc(u: ^Parsed_URL) {
	delete(u.host)
	delete(u.path)
	delete(u.file)
	u^ = {}
}

parse_url :: proc(raw: string, dir_only: bool) -> (u: Parsed_URL, ok: bool) {
	rest := raw
	if !strings.has_prefix(rest, "nfs://") {return {}, false}
	rest = rest[6:]

	query := ""
	if q := strings.index_byte(rest, '?'); q >= 0 {
		query = rest[q + 1:]
		rest = rest[:q]
	}

	slash := strings.index_byte(rest, '/')
	if slash <= 0 {return {}, false}
	host_part := rest[:slash]
	path_part := rest[slash:]

	// Strip optional user@ prefix.
	if at := strings.last_index_byte(host_part, '@'); at >= 0 {
		host_part = host_part[at + 1:]
	}
	if len(host_part) == 0 {return {}, false}

	// Optional :port on host (handle IPv6 [::1]:port too).
	port := 0
	if host_part[0] == '[' {
		if end := strings.index_byte(host_part, ']'); end > 0 {
			if end + 1 < len(host_part) && host_part[end + 1] == ':' {
				if p, p_ok := strconv.parse_int(host_part[end + 2:]); p_ok && p > 0 && p <= 65535 {
					port = p
				} else {
					return {}, false
				}
			}
			host_part = host_part[1:end]
		} else {
			return {}, false
		}
	} else if colon := strings.last_index_byte(host_part, ':'); colon > 0 {
		if p, p_ok := strconv.parse_int(host_part[colon + 1:]); p_ok && p > 0 && p <= 65535 {
			port = p
			host_part = host_part[:colon]
		} else {
			return {}, false
		}
	}

	decoded_host, host_ok := net.percent_decode(host_part)
	if !host_ok || len(decoded_host) == 0 {
		delete(decoded_host)
		return {}, false
	}
	u.host = decoded_host
	defer if !ok {destroy_parsed_url(&u)}

	u.nfs_port = port
	q_it := query
	for pair in strings.split_iterator(&q_it, "&") {
		if pair == "" {continue}
		if eq := strings.index_byte(pair, '='); eq > 0 {
			k, v := pair[:eq], pair[eq + 1:]
			if p, p_ok := strconv.parse_int(v); p_ok && p > 0 && p <= 65535 {
				switch k {
				case "nfsport":
					u.nfs_port = p
				case "mountport":
					u.mount_port = p
				case "portmap":
					u.pmap_port = p
				}
			}
		}
	}

	decoded_path, path_ok := net.percent_decode(path_part)
	if !path_ok || len(decoded_path) == 0 {
		delete(decoded_path)
		return {}, false
	}
	defer delete(decoded_path)

	if dir_only {
		trimmed := strings.trim_right(decoded_path, "/")
		u.path = strings.clone(trimmed == "" ? "/" : trimmed)
		return u, true
	}

	last_slash := strings.last_index_byte(decoded_path, '/')
	if last_slash < 0 || last_slash + 1 >= len(decoded_path) {return {}, false}
	dir_part := last_slash == 0 ? "/" : decoded_path[:last_slash]
	u.path = strings.clone(dir_part)
	u.file = strings.clone(decoded_path[last_slash:])
	return u, true
}

@(private)
set_error :: proc(c: ^Client, msg: string) {
	if c == nil {return}
	delete(c.last_error)
	c.last_error = strings.clone(msg)
}

error_message :: proc(c: ^Client) -> string {
	if c == nil {return ""}
	return c.last_error
}

@(private)
clear_dir_cache :: proc(c: ^Client) {
	for k, v in c.dir_cache {
		delete(k)
		delete(v)
	}
	clear(&c.dir_cache)
}

destroy :: proc(c: ^Client) {
	if c == nil {return}
	if c.connected {net.close(c.sock); c.connected = false}
	clear_dir_cache(c)
	delete(c.dir_cache)
	delete(c.host)
	delete(c.root_fh)
	delete(c.last_error)
	free(c)
}

close :: proc(f: ^File) {
	if f == nil {return}
	delete(f.fh)
	free(f)
}

@(private)
ensure_connected :: proc(c: ^Client) -> bool {
	if c.connected {return true}
	sock, ok := dial_tcp_timeout(c.host, c.nfs_port, c.timeout_ms)
	if !ok {
		set_error(c, "cannot connect to NFS server")
		return false
	}
	c.sock = sock
	c.connected = true
	return true
}

@(private)
disconnect :: proc(c: ^Client) {
	if c.connected {
		net.close(c.sock)
		c.connected = false
	}
}

@(private)
next_xid :: proc(c: ^Client) -> u32 {
	c.next_xid += 1
	if c.next_xid == 0 {c.next_xid = 1}
	return c.next_xid
}

@(private)
nfs_call :: proc(
	c: ^Client,
	proc_num: u32,
	args: []u8,
	allocator := context.allocator,
) -> (
	record: []u8,
	body: XDR_Reader,
	ok: bool,
) {
	attempts := 1 + max(0, c.autoreconnect)
	for attempt in 0 ..< attempts {
		if !ensure_connected(c) {return nil, {}, false}
		xid := next_xid(c)
		msg := build_rpc_call(
			xid,
			NFS_PROG,
			NFS_VERS,
			proc_num,
			args,
			c.uid,
			c.gid,
			context.temp_allocator,
		)
		if !send_all(c.sock, msg) {
			disconnect(c)
			if attempt + 1 < attempts {continue}
			set_error(c, "NFS send failed")
			return nil, {}, false
		}
		rec, got := recv_rpc_record(c.sock, allocator)
		if !got {
			disconnect(c)
			if attempt + 1 < attempts {continue}
			set_error(c, "NFS receive failed")
			return nil, {}, false
		}
		got_xid, r, parsed := parse_rpc_reply(rec)
		if !parsed || got_xid != xid {
			delete(rec, allocator)
			disconnect(c)
			set_error(c, "invalid NFS RPC reply")
			return nil, {}, false
		}
		return rec, r, true
	}
	return nil, {}, false
}

@(private)
resolve_ports :: proc(u: Parsed_URL, timeout_ms: int) -> (nfs_port, mount_port: int, err: string) {
	pmap := u.pmap_port > 0 ? u.pmap_port : 111
	mount_port = u.mount_port
	if mount_port <= 0 {
		p, ok := portmap_getport(u.host, MOUNT_PROG, MOUNT_VERS, timeout_ms, pmap)
		if !ok {return 0, 0, strings.clone("cannot resolve NFS mount port")}
		mount_port = p
	}
	nfs_port = u.nfs_port
	if nfs_port <= 0 {
		if p, ok := portmap_getport(u.host, NFS_PROG, NFS_VERS, timeout_ms, pmap); ok {
			nfs_port = p
		} else {
			nfs_port = 2049
		}
	}
	return nfs_port, mount_port, ""
}

@(private = "file")
init_client :: proc(
	host: string,
	nfs_port: int,
	root_fh: []u8,
	timeout_ms, autoreconnect: int,
) -> (
	^Client,
	string,
) {
	c := new(Client)
	c.host = strings.clone(host)
	c.nfs_port = nfs_port
	c.root_fh = root_fh
	c.uid = u32(posix.getuid())
	c.gid = u32(posix.getgid())
	c.timeout_ms = timeout_ms
	c.autoreconnect = autoreconnect
	if !ensure_connected(c) {
		msg := strings.clone(c.last_error)
		destroy(c)
		return nil, msg
	}
	return c, ""
}

connect :: proc(source: string, timeout_ms := 5000, autoreconnect := 2) -> (^Client, string) {
	u, parsed := parse_url(source, dir_only = true)
	if !parsed {return nil, strings.clone("invalid NFS export URL")}
	defer destroy_parsed_url(&u)

	nfs_port, mount_port, port_err := resolve_ports(u, timeout_ms)
	if port_err != "" {return nil, port_err}

	fh, status, mounted := mount_export(u.host, mount_port, u.path, timeout_ms)
	if !mounted {return nil, strings.clone("NFS mount RPC failed")}
	if status != 0 {
		return nil, fmt.aprintf("NFS mount failed (status %d)", status)
	}

	return init_client(u.host, nfs_port, fh, timeout_ms, autoreconnect)
}

open_url :: proc(raw: string, timeout_ms := 5000, autoreconnect := 1) -> (^Client, ^File, string) {
	u, parsed := parse_url(raw, dir_only = false)
	if !parsed {return nil, nil, strings.clone("invalid NFS file URL")}
	defer destroy_parsed_url(&u)

	nfs_port, mount_port, port_err := resolve_ports(u, timeout_ms)
	if port_err != "" {return nil, nil, port_err}

	// Try mounting the parent directory first; if the server only exports an
	// ancestor, walk up until MOUNT succeeds and prepend popped segments to rel.
	mount_path := u.path
	rel_buf := strings.builder_make(0, len(u.path) + len(u.file), context.temp_allocator)
	strings.write_string(&rel_buf, u.file)

	root_fh: []u8
	for {
		fh, status, ok := mount_export(u.host, mount_port, mount_path, timeout_ms)
		if !ok {return nil, nil, strings.clone("NFS mount RPC failed")}
		if status == 0 {
			root_fh = fh
			break
		}
		if mount_path == "/" {
			return nil, nil, fmt.aprintf("NFS mount failed (status %d)", status)
		}
		slash := strings.last_index_byte(mount_path, '/')
		if slash < 0 {
			return nil, nil, fmt.aprintf("NFS mount failed (status %d)", status)
		}
		popped := mount_path[slash:]
		mount_path = slash == 0 ? "/" : mount_path[:slash]
		cur := strings.clone(strings.to_string(rel_buf), context.temp_allocator)
		strings.builder_reset(&rel_buf)
		strings.write_string(&rel_buf, popped)
		strings.write_string(&rel_buf, cur)
	}

	c, c_err := init_client(u.host, nfs_port, root_fh, timeout_ms, autoreconnect)
	if c_err != "" {return nil, nil, c_err}
	f, f_ok := open(c, strings.to_string(rel_buf))
	if !f_ok {
		msg := strings.clone(c.last_error)
		destroy(c)
		return nil, nil, msg
	}
	return c, f, ""
}

@(private)
nfs3_getattr :: proc(c: ^Client, fh: []u8) -> (attr: Fattr3, ok: bool) {
	w := xdr_writer_init(len(fh) + 8, context.temp_allocator)
	xdr_put_opaque(&w, fh)
	rec, r, called := nfs_call(c, NFS3_PROC_GETATTR, w.buf[:])
	if !called {return {}, false}
	defer delete(rec)
	status := xdr_get_u32(&r) or_return
	if status != 0 {
		set_error(c, fmt.tprintf("NFS GETATTR failed (%d)", status))
		return {}, false
	}
	attr = xdr_get_fattr3(&r) or_return
	return attr, true
}

@(private)
nfs3_lookup :: proc(
	c: ^Client,
	dir_fh: []u8,
	name: string,
	allocator := context.allocator,
) -> (
	fh: []u8,
	attr: Fattr3,
	has_attr: bool,
	ok: bool,
) {
	w := xdr_writer_init(len(dir_fh) + len(name) + 16, context.temp_allocator)
	xdr_put_opaque(&w, dir_fh)
	xdr_put_string(&w, name)
	rec, r, called := nfs_call(c, NFS3_PROC_LOOKUP, w.buf[:])
	if !called {return nil, {}, false, false}
	defer delete(rec)
	status := xdr_get_u32(&r) or_return
	if status != 0 {
		set_error(c, fmt.tprintf("NFS LOOKUP %q failed (%d)", name, status))
		return nil, {}, false, false
	}
	raw_fh := xdr_get_opaque(&r) or_return
	if len(raw_fh) == 0 {return nil, {}, false, false}
	attr, has_attr = xdr_get_post_op_attr(&r) or_return
	fh = make([]u8, len(raw_fh), allocator)
	copy(fh, raw_fh)
	return fh, attr, has_attr, true
}

@(private)
cache_dir_fh :: proc(c: ^Client, path: string, fh: []u8) {
	if path in c.dir_cache {return}
	if len(c.dir_cache) >= 512 {clear_dir_cache(c)}
	key := strings.clone(path)
	val := make([]u8, len(fh))
	copy(val, fh)
	c.dir_cache[key] = val
}

@(private)
lookup_dir :: proc(c: ^Client, path: string) -> (fh: []u8, ok: bool) {
	clean := strings.trim(path, "/")
	if clean == "" {return c.root_fh, true}
	if cached, found := c.dir_cache[clean]; found {return cached, true}

	cur_fh := c.root_fh
	owned := false
	defer if owned {delete(cur_fh)}

	prefix := strings.builder_make(0, len(clean), context.temp_allocator)
	it := clean
	for seg in strings.split_iterator(&it, "/") {
		if seg == "" || seg == "." {continue}
		if strings.builder_len(prefix) > 0 {strings.write_byte(&prefix, '/')}
		strings.write_string(&prefix, seg)
		key := strings.to_string(prefix)
		if cached, found := c.dir_cache[key]; found {
			if owned {delete(cur_fh); owned = false}
			cur_fh = cached
			continue
		}
		next_fh, _, _, looked := nfs3_lookup(c, cur_fh, seg)
		if !looked {return nil, false}
		cache_dir_fh(c, key, next_fh)
		if owned {delete(cur_fh)}
		cur_fh = next_fh
		owned = true
	}
	if cached, found := c.dir_cache[clean]; found {return cached, true}
	return c.root_fh, true
}

open :: proc(c: ^Client, path: string) -> (f: ^File, ok: bool) {
	if c == nil {return nil, false}
	clean := strings.trim(path, "/")
	if clean == "" {return nil, false}
	dir_part, name := "", clean
	if slash := strings.last_index_byte(clean, '/'); slash >= 0 {
		dir_part = clean[:slash]
		name = clean[slash + 1:]
	}
	dir_fh := lookup_dir(c, dir_part) or_return
	fh, attr, has_attr := nfs3_lookup(c, dir_fh, name) or_return
	if !has_attr {
		got_attr, attr_ok := nfs3_getattr(c, fh)
		if !attr_ok {delete(fh); return nil, false}
		attr = got_attr
	}
	f = new(File)
	f.fh = fh
	f.size = attr.size
	return f, true
}

seek :: proc "contextless" (f: ^File, offset: i64, whence: int) -> (pos: u64, ok: bool) {
	if f == nil {return 0, false}
	base: i64
	switch whence {
	case 0:
		base = 0
	case 1:
		base = i64(f.offset)
	case 2:
		base = i64(f.size)
	case:
		return 0, false
	}
	next := base + offset
	if next < 0 {return 0, false}
	f.offset = u64(next)
	return f.offset, true
}

read :: proc(c: ^Client, f: ^File, buf: []u8) -> int {
	if c == nil || f == nil {return -1}
	if len(buf) == 0 || f.offset >= f.size {return 0}
	want := u32(min(len(buf), 1024 * 1024))
	w := xdr_writer_init(len(f.fh) + 24, context.temp_allocator)
	xdr_put_opaque(&w, f.fh)
	xdr_put_u64(&w, f.offset)
	xdr_put_u32(&w, want)

	rec, r, called := nfs_call(c, NFS3_PROC_READ, w.buf[:])
	if !called {return -1}
	defer delete(rec)

	status, s_ok := xdr_get_u32(&r)
	if !s_ok || status != 0 {
		set_error(c, fmt.tprintf("NFS READ failed (%d)", status))
		return -1
	}
	if attr, has_attr, a_ok := xdr_get_post_op_attr(&r); !a_ok {
		return -1
	} else if has_attr {
		f.size = attr.size
	}
	_, c_ok := xdr_get_u32(&r) // count
	_, e_ok := xdr_get_u32(&r) // eof
	if !c_ok || !e_ok {return -1}
	data, d_ok := xdr_get_opaque(&r)
	if !d_ok {return -1}
	n := min(len(data), len(buf))
	copy(buf[:n], data[:n])
	f.offset += u64(n)
	return n
}

// A caller owns the returned bytes. Media files are not loaded through this API.
read_all :: proc(
	c: ^Client,
	path: string,
	limit: int = 32 * 1024 * 1024,
	known_size: Maybe(u64) = nil,
) -> (
	[]u8,
	bool,
) {
	f, opened := open(c, path)
	if !opened {return nil, false}
	defer close(f)
	size := known_size.? or_else f.size
	if size > u64(limit) {return nil, false}
	data := make([]u8, int(size))
	offset := 0
	for offset < len(data) {
		n := read(c, f, data[offset:])
		if n <= 0 {delete(data); return nil, false}
		offset += n
	}
	return data, true
}

list_dir :: proc(
	c: ^Client,
	path: string,
	cancelled: ^bool = nil,
) -> (
	entries: [dynamic]Dir_Entry,
	ok: bool,
) {
	if c == nil || (cancelled != nil && sync.atomic_load(cancelled)) {return nil, false}
	dir_fh := lookup_dir(c, path) or_return

	cookie: u64 = 0
	cookieverf: [8]u8
	defer if !ok {
		for e in entries {delete(e.name)}
		delete(entries)
	}

	for {
		if cancelled != nil && sync.atomic_load(cancelled) {return nil, false}
		w := xdr_writer_init(len(dir_fh) + 32, context.temp_allocator)
		xdr_put_opaque(&w, dir_fh)
		xdr_put_u64(&w, cookie)
		xdr_put_fixed(&w, cookieverf[:])
		xdr_put_u32(&w, 8192) // dircount
		xdr_put_u32(&w, 65536) // maxcount

		rec, r, called := nfs_call(c, NFS3_PROC_READDIRPLUS, w.buf[:])
		if !called {return nil, false}
		defer delete(rec)

		status := xdr_get_u32(&r) or_return
		if status != 0 {
			set_error(c, fmt.tprintf("NFS READDIRPLUS failed (%d)", status))
			return nil, false
		}
		_, _ = xdr_get_post_op_attr(&r) or_return
		verf := xdr_get_fixed(&r, 8) or_return
		copy(cookieverf[:], verf)

		count := 0
		for {
			follows := xdr_get_u32(&r) or_return
			if follows == 0 {break}
			_ = xdr_get_u64(&r) or_return // fileid
			name := xdr_get_string(&r) or_return
			entry_cookie := xdr_get_u64(&r) or_return
			attr, has_attr := xdr_get_post_op_attr(&r) or_return
			entry_fh, has_fh := xdr_get_post_op_fh3(&r) or_return
			cookie = entry_cookie
			count += 1
			if name == "." || name == ".." {continue}
			if !has_attr && has_fh {
				if got, g_ok := nfs3_getattr(c, entry_fh); g_ok {
					attr = got
					has_attr = true
				}
			}
			if !has_attr || (attr.type != NF3_REG && attr.type != NF3_DIR) {continue}
			append(
				&entries,
				Dir_Entry {
					name = strings.clone(name),
					is_dir = attr.type == NF3_DIR,
					size = attr.size,
					mtime_ns = attr.mtime_ns,
				},
			)
		}
		eof := xdr_get_u32(&r) or_return
		if eof != 0 || count == 0 {break}
	}
	return entries, true
}

// Pipelined batch reader: resolves directories through dir_cache and pipelines
// up to 8 concurrent LOOKUP/READ RPCs over one TCP socket.
read_many :: proc(c: ^Client, requests: []Read_Request, cancelled: ^bool) {
	Pending :: struct {
		req:  ^Read_Request,
		xid:  u32,
		fh:   []u8,
		done: bool,
	}
	BATCH :: 8
	slots: [BATCH]Pending

	next := 0
	for next < len(requests) {
		free_all(context.temp_allocator)
		if sync.atomic_load(cancelled) {break}
		n := 0
		for n < BATCH && next < len(requests) {
			req := &requests[next]
			next += 1
			if req.data != nil {continue} 	// Already supplied by local cache.
			if req.size > 2 * 1024 * 1024 {req.error = -27; continue}
			if c == nil {req.error = -5; continue}

			clean := strings.trim(req.path, "/")
			dir_part, name := "", clean
			if slash := strings.last_index_byte(clean, '/'); slash >= 0 {
				dir_part = clean[:slash]
				name = clean[slash + 1:]
			}
			dir_fh, dir_ok := lookup_dir(c, dir_part)
			if !dir_ok {req.error = -2; continue}
			if !ensure_connected(c) {req.error = -5; continue}

			xid := next_xid(c)
			w := xdr_writer_init(len(dir_fh) + len(name) + 16, context.temp_allocator)
			xdr_put_opaque(&w, dir_fh)
			xdr_put_string(&w, name)
			msg := build_rpc_call(
				xid,
				NFS_PROG,
				NFS_VERS,
				NFS3_PROC_LOOKUP,
				w.buf[:],
				c.uid,
				c.gid,
				context.temp_allocator,
			)
			if !send_all(c.sock, msg) {
				disconnect(c)
				req.error = -5
				continue
			}
			slots[n] = {
				req = req,
				xid = xid,
			}
			n += 1
		}
		if n == 0 {continue}

		// Collect LOOKUP replies.
		for _ in 0 ..< n {
			rec, got := recv_rpc_record(c.sock)
			if !got {
				disconnect(c)
				for &s in slots[:n] {
					if s.fh == nil && s.req.error == 0 {s.req.error = -5}
				}
				break
			}
			defer delete(rec)
			xid, r, parsed := parse_rpc_reply(rec)
			if !parsed {continue}
			for &s in slots[:n] {
				if s.xid != xid {continue}
				status, s_ok := xdr_get_u32(&r)
				if !s_ok || status != 0 {s.req.error = -2; break}
				raw_fh, fh_ok := xdr_get_opaque(&r)
				if !fh_ok || len(raw_fh) == 0 {s.req.error = -5; break}
				s.fh = make([]u8, len(raw_fh))
				copy(s.fh, raw_fh)
				break
			}
		}

		// Pipeline READ RPCs for resolved handles (handles files up to 2 MiB via loop).
		offsets: [BATCH]int
		for &s in slots[:n] {
			if s.fh != nil && s.req.error == 0 {
				if s.req.size == 0 {
					s.req.data = make([]u8, 0)
					s.done = true
				} else {
					s.req.data = make([]u8, int(s.req.size))
				}
			} else {
				s.done = true
			}
		}

		for !sync.atomic_load(cancelled) {
			in_flight := 0
			for &s, i in slots[:n] {
				if s.done {continue}
				if !ensure_connected(c) {s.req.error = -5; s.done = true; continue}
				want := u32(min(len(s.req.data) - offsets[i], 1024 * 1024))
				xid := next_xid(c)
				w := xdr_writer_init(len(s.fh) + 24, context.temp_allocator)
				xdr_put_opaque(&w, s.fh)
				xdr_put_u64(&w, u64(offsets[i]))
				xdr_put_u32(&w, want)
				msg := build_rpc_call(
					xid,
					NFS_PROG,
					NFS_VERS,
					NFS3_PROC_READ,
					w.buf[:],
					c.uid,
					c.gid,
					context.temp_allocator,
				)
				if !send_all(c.sock, msg) {
					disconnect(c)
					s.req.error = -5
					s.done = true
					continue
				}
				s.xid = xid
				in_flight += 1
			}
			if in_flight == 0 {break}
			for _ in 0 ..< in_flight {
				rec, got := recv_rpc_record(c.sock)
				if !got {
					disconnect(c)
					for &s in slots[:n] {
						if !s.done {s.req.error = -5; s.done = true}
					}
					break
				}
				defer delete(rec)
				xid, r, parsed := parse_rpc_reply(rec)
				if !parsed {continue}
				for &s, i in slots[:n] {
					if s.done || s.xid != xid {continue}
					status, s_ok := xdr_get_u32(&r)
					_, _, a_ok := xdr_get_post_op_attr(&r)
					_, c_ok := xdr_get_u32(&r)
					_, e_ok := xdr_get_u32(&r)
					data, d_ok := xdr_get_opaque(&r)
					if !s_ok || status != 0 || !a_ok || !c_ok || !e_ok || !d_ok || len(data) == 0 {
						s.req.error = -5
						s.done = true
						break
					}
					copied := min(len(data), len(s.req.data) - offsets[i])
					copy(s.req.data[offsets[i]:offsets[i] + copied], data[:copied])
					offsets[i] += copied
					if offsets[i] >= len(s.req.data) {s.done = true}
					break
				}
			}
		}

		for &s in slots[:n] {
			delete(s.fh)
			if s.req.error != 0 && s.req.data != nil {
				delete(s.req.data)
				s.req.data = nil
			}
			s = {}
		}
	}

	if sync.atomic_load(cancelled) {
		for &req in requests {
			if req.data == nil && req.error == 0 {req.error = -125}
		}
	}
}

// Escape each path component, preserving separators and the export's options.
file_url :: proc(base, path: string, allocator := context.allocator) -> string {
	root, query := base, ""
	if index := strings.index_byte(base, '?'); index >= 0 {
		root, query = base[:index], base[index:]
	}
	path := path
	encoded := strings.builder_make(0, len(base) + len(path) + 16, allocator)
	strings.write_string(&encoded, strings.trim_right(root, "/"))
	for part in strings.split_iterator(&path, "/") {
		if part == "" {continue}
		strings.write_byte(&encoded, '/')
		segment := net.percent_encode(part, allocator)
		strings.write_string(&encoded, segment)
		delete(segment, allocator)
	}
	strings.write_string(&encoded, query)
	return strings.to_string(encoded)
}
