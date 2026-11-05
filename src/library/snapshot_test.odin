#+test
package library

import "../cache"
import "core:fmt"
import "core:os"
import "core:testing"
import "core:time"

@(test)
snapshot_survives_restart_and_keeps_the_last_complete_scan :: proc(t: ^testing.T) {
	root, err := os.make_directory_temp("/tmp", "xenon-snapshot-*", context.allocator)
	assert(err == nil)
	defer delete(root)
	defer os.remove_all(root)
	movie := fmt.aprintf("%s/movies/Film", root)
	defer delete(movie)
	assert(os.make_directory_all(movie) == nil)
	assert(os.make_directory(fmt.tprintf("%s/tv", root)) == nil)
	nfo := fmt.aprintf("%s/Film.nfo", movie)
	defer delete(nfo)
	assert(
		os.write_entire_file(
			nfo,
			`<movie><title>Film</title><ratings><rating name="imdb"><value>8.1</value></rating></ratings><fileinfo><streamdetails><video><width>1920</width></video></streamdetails></fileinfo></movie>`,
		) ==
		nil,
	)
	assert(os.write_entire_file(fmt.tprintf("%s/Film.mkv", movie), "") == nil)
	poster := fmt.aprintf("%s/poster.jpg", movie)
	defer delete(poster)
	assert(os.write_entire_file(poster, "poster") == nil)
	first := scan(root)
	assert(len(first.items) == 1 && len(first.issues) == 0)
	version, added_at := first.artwork[poster], first.items[0].added_at
	s: cache.Store
	defer cache.destroy(&s)
	assert(cache.init(&s, fmt.tprintf("%s/cache", root), "server-a"))
	assert(write_snapshot(&s, root, first))
	destroy(&first)
	cache.destroy(&s)
	assert(cache.init(&s, fmt.tprintf("%s/cache", root), "server-a"))
	warm, found := read_snapshot(&s, root)
	assert(found)
	testing.expect_value(t, warm.items[0].title, "Film")
	testing.expect_value(t, warm.items[0].added_at, added_at)
	testing.expect_value(t, warm.items[0].quality, "FHD")
	testing.expect_value(t, warm.items[0].rating_source, "IMDb")
	testing.expect_value(t, warm.artwork[poster], version)
	destroy(&warm)
	_, found = read_snapshot(&s, "/another-root")
	testing.expect(t, !found)

	assert(os.write_entire_file(nfo, `<movie><title>Updated film</title></movie>`) == nil)
	assert(os.write_entire_file(poster, "edited") == nil)
	assert(os.change_times(poster, time.now(), time.time_add(time.now(), time.Second)) == nil)
	fresh := scan(root)
	defer destroy(&fresh)
	testing.expect(
		t,
		fresh.artwork[poster] != version,
		"a same-size artwork edit must get a new version",
	)
	assert(write_snapshot(&s, root, fresh))
	warm, found = read_snapshot(&s, root)
	assert(found)
	testing.expect_value(t, warm.items[0].title, "Updated film")
	testing.expect_value(t, warm.artwork[poster], fresh.artwork[poster])
	destroy(&warm)

	assert(os.write_entire_file(nfo, `<movie><title>broken`) == nil)
	partial := scan(root)
	defer destroy(&partial)
	assert(len(partial.issues) > 0)
	testing.expect(t, !write_snapshot(&s, root, partial))
	warm, found = read_snapshot(&s, root)
	assert(found)
	testing.expect_value(t, warm.items[0].title, "Updated film")
	destroy(&warm)
}

@(test)
damaged_catalog_payloads_are_rejected_even_with_a_valid_checksum :: proc(t: ^testing.T) {
	root, err := os.make_directory_temp("/tmp", "xenon-snapshot-bad-*", context.allocator)
	assert(err == nil)
	defer delete(root)
	defer os.remove_all(root)
	s: cache.Store
	defer cache.destroy(&s)
	assert(cache.init(&s, root, "server"))
	for payload in ([]string{`{"items":[{"title":"bad","quality":"unknown","rating_source":"other"}]}`, `{"items":[{"title":"truncated"`}) {
		assert(cache.put(&s, "catalog-v2:/media", {}, transmute([]u8)payload, replace = true))
		_, found := read_snapshot(&s, "/media")
		testing.expect(t, !found, payload)
	}
}
