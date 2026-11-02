package main

import "../library"
import "core:fmt"
import vm "core:mem/virtual"
import "core:os"

main :: proc() {
	if len(os.args) != 2 {fmt.eprintln("usage: catalog <media-root>"); os.exit(2)}
	arena: vm.Arena
	defer vm.arena_destroy(&arena)
	context.allocator = vm.arena_allocator(&arena)
	catalog := library.scan(os.args[1])
	counts: [library.Kind]int
	for item in catalog.items {counts[item.kind] += 1}
	fmt.printf(
		"%d movies, %d series, %d episodes\n",
		counts[.Movie],
		counts[.Series],
		counts[.Episode],
	)
	for issue in catalog.issues {fmt.eprintln(issue)}
	if len(catalog.items) == 0 || len(catalog.issues) > 0 {os.exit(1)}
}
