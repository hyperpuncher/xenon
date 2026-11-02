#+test
package nfs

import "core:testing"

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
