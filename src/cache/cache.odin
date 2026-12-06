package cache

import "../storage"
import hex "core:encoding/hex"
import "core:fmt"
import "core:hash"
import "core:mem"
import "core:os"
import "core:strings"
import "core:sync"
import "core:sys/posix"
import sdl "vendor:sdl3"

BUDGET :: 256 * 1024 * 1024
MAX_ENTRIES :: 2048
MAX_FILE :: 8 * 1024 * 1024
HEADER_SIZE :: 16 // Non-cryptographic checksum of the cached payload.
// The version describes the source. Derived payloads may have a different size.
Version :: struct {
	size:        u64,
	modified_ns: i64,
}
Entry :: struct {
	size, used: i64,
}
Store :: struct {
	mutex:                sync.Mutex,
	directory, source:    string,
	entries:              map[[16]u8]Entry,
	bytes, budget, clock: i64,
	allocator:            mem.Allocator,
	enabled:              bool,
}

// Cache files are optional. The server remains the source of truth.
init :: proc(s: ^Store, directory, source: string, budget: i64 = BUDGET) -> bool {
	s.allocator = context.allocator
	s.directory = strings.clone(directory, s.allocator)
	s.source = strings.clone(source, s.allocator)
	s.entries = make(map[[16]u8]Entry, s.allocator)
	s.budget = budget
	if budget < HEADER_SIZE {return false}
	if err := os.make_directory_all(directory, {.Read_User, .Write_User, .Execute_User});
	   err != nil && err != .Exist {return false}
	// SDL uses libc filesystem calls, which also work without Linux statx.
	cpath := strings.clone_to_cstring(directory)
	defer delete(cpath)
	names := sdl.GlobDirectory(cpath, "*", {}, nil)
	if names == nil {return false}
	defer sdl.free(names)
	for i := 0; names[i] != nil; i += 1 {
		name := string(cstring(names[i]))
		staging :=
			strings.has_suffix(name, ".new") && owned_name(strings.trim_suffix(name, ".new"))
		if !staging && !owned_name(name) {continue}
		path := fmt.caprintf("%s/%s", directory, cstring(names[i]))
		defer delete(path)
		info: sdl.PathInfo
		if !sdl.GetPathInfo(path, &info) {return false}
		if info.type != .FILE {continue}
		if staging || info.size < HEADER_SIZE || info.size > MAX_FILE + HEADER_SIZE {
			if os.remove(string(path)) != nil {return false}
			continue
		}
		stamp := i64(info.modify_time)
		s.clock = max(s.clock, stamp)
		key: [16]u8
		hex.decode_into_buffer(transmute([]u8)name[:32], key[:])
		s.entries[key] = {i64(info.size), stamp}
		s.bytes += i64(info.size)
	}
	for s.bytes > s.budget || len(s.entries) > MAX_ENTRIES {
		if !evict(s) {return false}
	}
	s.enabled = true
	return true
}

// Stop all callers before destroying the store.
destroy :: proc(s: ^Store) {
	delete(s.entries)
	delete(s.directory, s.allocator)
	delete(s.source, s.allocator)
	s^ = {}
}

owned_name :: proc(name: string) -> bool {
	if len(name) != 36 || !strings.has_suffix(name, ".bin") {return false}
	for ch in name[:32] {
		if !(ch >= '0' && ch <= '9') && !(ch >= 'a' && ch <= 'f') {return false}
	}
	return true
}

digest :: proc(data: []u8) -> [16]u8 {
	return transmute([16]u8)hash.murmur3_x86_128(data)
}

file_key :: proc(s: ^Store, path: string, version: Version) -> [16]u8 {
	buf: [512]u8
	if len(s.source) + len(path) + 64 <= len(buf) {
		key := fmt.bprintf(
			buf[:],
			"%s\x00%s\x00%d\x00%d",
			s.source,
			path,
			version.size,
			version.modified_ns,
		)
		return digest(transmute([]u8)key)
	}
	key := fmt.aprintf("%s\x00%s\x00%d\x00%d", s.source, path, version.size, version.modified_ns)
	defer delete(key)
	return digest(transmute([]u8)key)
}

@(private = "file")
entry_cpath :: proc(buf: []u8, directory: string, key: [16]u8) -> (path: cstring, owned: bool) {
	key := key
	if len(directory) + 38 <= len(buf) {
		formatted := fmt.bprintf(buf[:len(buf) - 1], "%s/%02x.bin", directory, string(key[:]))
		buf[len(formatted)] = 0
		return cstring(&buf[0]), false
	}
	return fmt.caprintf("%s/%02x.bin", directory, string(key[:])), true
}

remove_entry :: proc(s: ^Store, key: [16]u8) -> bool {
	buf: [512]u8
	cpath, owned := entry_cpath(buf[:], s.directory, key)
	defer if owned {delete(cpath)}
	if err := os.remove(string(cpath)); err != nil && err != .Not_Exist {return false}
	s.bytes -= s.entries[key].size
	delete_key(&s.entries, key)
	return true
}

evict :: proc(s: ^Store) -> bool {
	if len(s.entries) == 0 {return false}
	oldest: [16]u8
	used := max(i64)
	for key, entry in s.entries {if entry.used < used {oldest, used = key, entry.used}}
	return remove_entry(s, oldest)
}

// The caller owns the result. A missing, stale, or damaged file is a cache miss.
get :: proc(s: ^Store, path: string, version: Version) -> ([]u8, bool) {
	if !s.enabled {return nil, false}
	key := file_key(s, path, version)
	sync.mutex_guard(&s.mutex)
	entry, found := s.entries[key]
	if !found {return nil, false}
	buf: [512]u8
	fullpath, owned := entry_cpath(buf[:], s.directory, key)
	defer if owned {delete(fullpath)}
	file, err := os.open(string(fullpath))
	if err != nil {_ = remove_entry(s, key); return nil, false}
	defer os.close(file)
	info: sdl.PathInfo
	if !sdl.GetPathInfo(fullpath, &info) ||
	   info.type != .FILE ||
	   info.size < HEADER_SIZE ||
	   info.size > MAX_FILE + HEADER_SIZE {
		_ = remove_entry(s, key); return nil, false
	}
	header: [HEADER_SIZE]u8
	n, header_error := os.read_full(file, header[:])
	if header_error != nil || n != HEADER_SIZE {_ = remove_entry(s, key); return nil, false}
	data := make([]u8, int(info.size) - HEADER_SIZE)
	n, err = os.read_full(file, data)
	if err != nil || n != len(data) || digest(data) != header {
		delete(data); _ = remove_entry(s, key); return nil, false
	}
	// Only touch on-disk mtime when approaching eviction pressure, avoiding
	// inode metadata writes on every read when the cache has ample headroom.
	if s.bytes >= s.budget * 3 / 4 || len(s.entries) >= MAX_ENTRIES * 3 / 4 {
		_ = posix.futimens(posix.FD(os.fd(file)), nil)
	}
	s.clock += 1
	entry.used = s.clock
	s.entries[key] = entry
	return data, true
}

put :: proc(s: ^Store, path: string, version: Version, data: []u8, replace: bool = false) -> bool {
	if !s.enabled || len(data) > MAX_FILE {return false}
	size := i64(len(data) + HEADER_SIZE)
	if size > s.budget {return false}
	key := file_key(s, path, version)
	hash := digest(data)
	sync.mutex_guard(&s.mutex)
	previous, exists := s.entries[key]
	if exists && !replace {return true}
	buf: [512]u8
	cpath, owned := entry_cpath(buf[:], s.directory, key)
	defer if owned {delete(cpath)}
	fullpath := string(cpath)
	if exists && previous.size == size {
		if file, open_err := os.open(fullpath); open_err == nil {
			header: [HEADER_SIZE]u8
			n, read_err := os.read_full(file, header[:])
			_ = os.close(file)
			if read_err == nil && n == HEADER_SIZE && header == hash {return true}
		}
	}
	// A replacement keeps the previous file until the atomic rename succeeds.
	old_size: i64
	incoming := 1
	if exists {
		old_size, incoming = previous.size, 0
		s.clock += 1
		previous.used = s.clock
		s.entries[key] = previous
	}
	for s.bytes + size - old_size > s.budget || len(s.entries) + incoming > MAX_ENTRIES {
		if !evict(s) {return false}
	}
	body := make([]u8, int(size))
	defer delete(body)
	copy(body[:HEADER_SIZE], hash[:])
	copy(body[HEADER_SIZE:], data)
	if !storage.write_atomic(fullpath, body, durable = false) {return false}
	s.clock += 1
	s.entries[key] = {size, s.clock}
	s.bytes += size - old_size
	return true
}
