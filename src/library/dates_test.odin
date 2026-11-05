#+test
package library

import "core:fmt"
import "core:testing"

@(test)
nfo_added_dates_are_not_release_dates :: proc(t: ^testing.T) {
	for sample in ([]struct {
			value: string,
			stamp: i64,
		}{{"1970-01-01 00:00:01", 1_000_000_000}, {"1970-01-01T00:00:01Z", 1_000_000_000}, {"1970-01-01T01:00:01+01:00", 1_000_000_000}, {"", 0}, {"2026-02-30 12:00:00", 0}, {"not a date", 0}, {"1970-01-01T00:00:01Zjunk", 0}}) {
		text := fmt.aprintf(
			"<movie><title>Film</title><premiered>2050-01-01</premiered><dateadded>%s</dateadded></movie>",
			sample.value,
		)
		item, ok := parse_nfo(text)
		delete(text)
		assert(ok)
		testing.expect(t, item.added_at == sample.stamp, sample.value)
		destroy_item(item)
	}
}
