package progress

import "core:encoding/json"
import "core:math"
import "core:os"
import "core:strings"

Entry :: struct {
	source:   string,
	position: f64,
}
Store :: struct {
	entries: [dynamic]Entry,
	dirty:   bool,
}

get :: proc(store: ^Store, source: string) -> f64 {
	for entry in store.entries {if entry.source == source {return entry.position}}
	return 0
}

record :: proc(store: ^Store, source: string, position: f64, finished: bool = false) {
	if source == "" ||
	   (!finished && (position < 0 || math.is_nan(position) || math.is_inf(position))) {return}
	for &entry, i in store.entries {
		if entry.source != source {continue}
		if finished || position == 0 {
			delete(entry.source)
			unordered_remove(&store.entries, i)
		} else {
			if entry.position == position {return}
			entry.position = position
		}
		store.dirty = true
		return
	}
	if !finished && position > 0 {
		append(&store.entries, Entry{strings.clone(source), position})
		store.dirty = true
	}
}

load :: proc(path: string) -> (store: Store, ok: bool) {
	data, err := os.read_entire_file(path, context.allocator)
	defer delete(data)
	if err != nil {return {}, err == .Not_Exist}
	entries: []Entry
	defer {
		for entry in entries {delete(entry.source)}
		delete(entries)
	}
	if json.unmarshal(data, &entries, .JSON) != nil {return {}, false}
	for entry in entries {record(&store, entry.source, entry.position)}
	store.dirty = false
	return store, true
}

save :: proc(store: ^Store, path: string) -> bool {
	if !store.dirty {return true}
	data, err := json.marshal(store.entries[:])
	if err != nil {return false}
	defer delete(data)
	temporary := strings.concatenate({path, ".new"})
	defer delete(temporary)
	_ = os.remove(temporary)
	file, open_error := os.open(temporary, {.Create, .Write, .Excl}, {.Read_User, .Write_User})
	if open_error != nil {return false}
	defer os.remove(temporary)
	written, write_error := os.write(file, data)
	sync_error := os.sync(file)
	close_error := os.close(file)
	if write_error != nil ||
	   written != len(data) ||
	   sync_error != nil ||
	   close_error != nil {return false}
	if os.rename(temporary, path) != nil {return false}
	store.dirty = false
	return true
}

destroy :: proc(store: ^Store) {
	for entry in store.entries {delete(entry.source)}
	delete(store.entries)
	store^ = {}
}
