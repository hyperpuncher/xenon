#+test
package cache

import "core:fmt"
import "core:os"
import "core:slice"
import "core:testing"
import "core:thread"
import "core:time"

@(test)
original_bytes_survive_restart_and_source_versions_do_not_mix :: proc(t: ^testing.T) {
	root, err := os.make_directory_temp("/tmp", "xenon-cache-*", context.allocator)
	assert(err == nil)
	defer delete(root)
	defer os.remove_all(root)
	s: Store
	defer destroy(&s)
	assert(init(&s, root, "nfs://server-a/export"))
	version := Version{6, 100}
	original := []u8{0, 0xff, 0x89, 'P', 'N', 'G'}
	assert(put(&s, "/media/café.nfo", version, original))
	destroy(&s)
	assert(init(&s, root, "nfs://server-a/export"))
	data, found := get(&s, "/media/café.nfo", version)
	testing.expect(t, found && slice.equal(data, original[:]))
	delete(data)

	// A same-size edit must miss when the source timestamp changes.
	data, found = get(&s, "/media/café.nfo", {6, 101})
	testing.expect(t, !found && data == nil)
	changed := []u8{1, 2, 3, 4, 5, 6}
	assert(put(&s, "/media/café.nfo", {6, 101}, changed))
	data, found = get(&s, "/media/café.nfo", {6, 101})
	testing.expect(t, found && slice.equal(data, changed[:]))
	delete(data)
	data, found = get(&s, "/media/café.nfo", {7, 101})
	testing.expect(t, !found && data == nil)
	data, found = get(&s, "/other/café.nfo", {6, 101})
	testing.expect(t, !found && data == nil)
	destroy(&s)
	assert(init(&s, root, "nfs://server-b/export"))
	data, found = get(&s, "/media/café.nfo", version)
	testing.expect(t, !found && data == nil)
}

@(test)
cache_evicts_old_data_instead_of_growing_past_the_budget :: proc(t: ^testing.T) {
	root, err := os.make_directory_temp("/tmp", "xenon-cache-budget-*", context.allocator)
	assert(err == nil)
	defer delete(root)
	defer os.remove_all(root)
	s: Store
	defer destroy(&s)
	assert(init(&s, root, "server", budget = 40))
	version := Version{4, 1}
	assert(put(&s, "/a.jpg", version, []u8{1, 2, 3, 4}))
	assert(put(&s, "/b.nfo", version, []u8{5, 6, 7, 8}))
	// Advance past Linux coarse filesystem timestamp ticks so futimens orders /a.jpg after /b.nfo.
	time.sleep(15 * time.Millisecond)
	data, found := get(&s, "/a.jpg", version)
	assert(found)
	delete(data)
	// Browsing must not lose its access order when the process restarts.
	destroy(&s)
	assert(init(&s, root, "server", budget = 40))
	assert(put(&s, "/c.jpg", version, []u8{9, 10, 11, 12}))
	data, found = get(&s, "/b.nfo", version)
	defer delete(data)
	testing.expect(t, !found && data == nil, "a recent cache hit must survive eviction")
	a_data, a_found := get(&s, "/a.jpg", version)
	defer delete(a_data)
	testing.expect(t, a_found && len(a_data) == 4 && a_data[0] == 1)
	files, list_error := os.read_all_directory_by_path(root, context.allocator)
	assert(list_error == nil)
	defer os.file_info_slice_delete(files, context.allocator)
	bytes: i64
	for info in files {if info.type == .Regular {bytes += info.size}}
	testing.expect(t, bytes <= 40)
	// Apply a smaller budget to an existing cache, not only to new writes.
	destroy(&s)
	assert(init(&s, root, "server", budget = 20))
	remaining, remaining_error := os.read_all_directory_by_path(root, context.allocator)
	assert(remaining_error == nil)
	defer os.file_info_slice_delete(remaining, context.allocator)
	testing.expect_value(t, len(remaining), 1)
	oversized := make([]u8, 37)
	defer delete(oversized)
	testing.expect(t, !put(&s, "/too-large", {37, 1}, oversized))
}

@(test)
damaged_cache_entries_become_misses_and_can_be_replaced :: proc(t: ^testing.T) {
	root, err := os.make_directory_temp("/tmp", "xenon-cache-damage-*", context.allocator)
	assert(err == nil)
	defer delete(root)
	defer os.remove_all(root)
	s: Store
	defer destroy(&s)
	assert(init(&s, root, "server"))
	version := Version{4, 1}
	original := []u8{1, 2, 3, 4}
	assert(put(&s, "/poster.jpg", version, original))
	key := file_key(&s, "/poster.jpg", version)
	path := fmt.aprintf("%s/%02x.bin", root, string(key[:]))
	defer delete(path)
	broken, read_error := os.read_entire_file(path, context.allocator)
	assert(read_error == nil)
	defer delete(broken)
	broken[len(broken) - 1] = 99
	assert(os.write_entire_file(path, broken) == nil)
	data, found := get(&s, "/poster.jpg", version)
	testing.expect(t, !found && data == nil, "same-length damage must not reach the decoder")
	assert(put(&s, "/poster.jpg", version, original))
	assert(os.write_entire_file(path, "short") == nil)
	data, found = get(&s, "/poster.jpg", version)
	testing.expect(t, !found && data == nil)
	assert(put(&s, "/poster.jpg", version, original))
	data, found = get(&s, "/poster.jpg", version)
	testing.expect(t, found && slice.equal(data, original[:]))
	delete(data)
}

@(test)
unavailable_cache_and_failed_writes_do_not_claim_a_hit :: proc(t: ^testing.T) {
	root, err := os.make_directory_temp("/tmp", "xenon-cache-failure-*", context.allocator)
	assert(err == nil)
	defer delete(root)
	defer os.remove_all(root)
	s: Store
	defer destroy(&s)
	block := fmt.aprintf("%s/block", root)
	defer delete(block)
	assert(os.write_entire_file(block, "not a directory") == nil)
	path := fmt.aprintf("%s/cache", block)
	defer delete(path)
	testing.expect(t, !init(&s, path, "server"))
	data, found := get(&s, "/movie.nfo", {4, 1})
	testing.expect(t, !found && data == nil)
	testing.expect(t, !put(&s, "/movie.nfo", {4, 1}, []u8{1, 2, 3, 4}))
	destroy(&s)
	assert(init(&s, root, "server"))
	key := file_key(&s, "/movie.nfo", {4, 1})
	staging := fmt.aprintf("%s/%02x.bin.new", root, string(key[:]))
	defer delete(staging)
	assert(os.make_directory(staging) == nil)
	assert(os.write_entire_file(fmt.tprintf("%s/occupied", staging), "block") == nil)
	testing.expect(t, !put(&s, "/movie.nfo", {4, 1}, []u8{1, 2, 3, 4}))
	data, found = get(&s, "/movie.nfo", {4, 1})
	testing.expect(t, !found && data == nil)
}

Cache_Job :: struct {
	store: ^Store,
	id:    int,
	ok:    bool,
}

write_and_read_cache :: proc(worker: ^thread.Thread) {
	job := cast(^Cache_Job)worker.data
	for i in 0 ..< 8 {
		path := fmt.aprintf("/worker-%d/file-%d.nfo", job.id, i)
		if !put(job.store, path, {4, 1}, []u8{1, 2, 3, 4}) {delete(path); return}
		data, found := get(job.store, path, {4, 1})
		delete(path)
		valid := found && slice.equal(data, []u8{1, 2, 3, 4})
		delete(data)
		if !valid {return}
		if !put(job.store, "/shared-poster.jpg", {4, 1}, []u8{5, 6, 7, 8}) {return}
	}
	job.ok = true
}

@(test)
artwork_and_metadata_workers_can_share_the_disk_cache :: proc(t: ^testing.T) {
	root, err := os.make_directory_temp("/tmp", "xenon-cache-workers-*", context.allocator)
	assert(err == nil)
	defer delete(root)
	defer os.remove_all(root)
	s: Store
	defer destroy(&s)
	assert(init(&s, root, "server"))
	jobs: [4]Cache_Job
	workers: [4]^thread.Thread
	for &job, i in jobs {
		job = {
			store = &s,
			id    = i,
		}
		workers[i] = thread.create(write_and_read_cache)
		assert(workers[i] != nil)
		workers[i].data = &job
		thread.start(workers[i])
	}
	for worker in workers {thread.destroy(worker)}
	for job in jobs {testing.expect(t, job.ok)}
	data, found := get(&s, "/shared-poster.jpg", {4, 1})
	testing.expect(t, found && slice.equal(data, []u8{5, 6, 7, 8}))
	delete(data)
}

@(test)
derived_payloads_replace_atomically_without_losing_the_previous_snapshot :: proc(t: ^testing.T) {
	root, err := os.make_directory_temp("/tmp", "xenon-cache-derived-*", context.allocator)
	assert(err == nil)
	defer delete(root)
	defer os.remove_all(root)
	s: Store
	defer destroy(&s)
	assert(init(&s, root, "server", budget = 48))
	// The source length is not the length of a parsed catalog or decoded pixels.
	version := Version{999, 7}
	assert(put(&s, "snapshot", version, []u8{1, 2, 3}))
	assert(put(&s, "other", {}, []u8{1, 2, 3, 4, 5, 6, 7, 8}))
	payload := []u8{4, 5, 6, 7, 8, 9, 10, 11, 12}
	assert(put(&s, "snapshot", version, payload, replace = true))
	destroy(&s)
	assert(init(&s, root, "server", budget = 48))
	data, found := get(&s, "snapshot", version)
	testing.expect(t, found && slice.equal(data, payload))
	delete(data)
	data, found = get(&s, "other", {})
	testing.expect(
		t,
		!found && data == nil,
		"growing a replacement must evict other entries first",
	)
	key := file_key(&s, "snapshot", version)
	staging := fmt.aprintf("%s/%02x.bin.new", root, string(key[:]))
	defer delete(staging)
	assert(os.make_directory(staging) == nil)
	assert(os.write_entire_file(fmt.tprintf("%s/block", staging), "block") == nil)
	testing.expect(
		t,
		put(&s, "snapshot", version, payload, replace = true),
		"unchanged replacement must skip rewriting the file",
	)
	testing.expect(t, !put(&s, "snapshot", version, []u8{8, 9}, replace = true))
	data, found = get(&s, "snapshot", version)
	testing.expect(
		t,
		found && slice.equal(data, payload),
		"failed replacement must preserve the previous complete snapshot",
	)
	delete(data)
}

@(test)
restart_removes_incomplete_cache_files_but_preserves_other_files :: proc(t: ^testing.T) {
	root, err := os.make_directory_temp("/tmp", "xenon-cache-recovery-*", context.allocator)
	assert(err == nil)
	defer delete(root)
	defer os.remove_all(root)
	s: Store
	defer destroy(&s)
	assert(init(&s, root, "server"))
	key := file_key(&s, "/poster.jpg", {4, 1})
	staging := fmt.aprintf("%s/%02x.bin.new", root, string(key[:]))
	defer delete(staging)
	broken := fmt.aprintf("%s/%02x.bin", root, string(key[:]))
	defer delete(broken)
	other_path := fmt.aprintf("%s/keep.txt", root)
	defer delete(other_path)
	assert(os.write_entire_file(staging, "partial write") == nil)
	assert(os.write_entire_file(broken, "bad") == nil)
	assert(os.write_entire_file(other_path, "keep me") == nil)
	destroy(&s)
	assert(init(&s, root, "server"))
	testing.expect(t, !os.exists(staging) && !os.exists(broken))
	contents, read_error := os.read_entire_file(other_path, context.allocator)
	testing.expect(t, read_error == nil && string(contents) == "keep me")
	delete(contents)
}
