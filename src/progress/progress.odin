package progress

import "../storage"
import "core:encoding/json"
import "core:math"
import "core:os"
import "core:strings"

MIN_RESUME_SEC :: 30.0
FINISHED_RATIO :: 0.95

is_finished :: proc(position, duration: f64, eof: bool = false) -> bool {
	return eof || (duration > 0 && position >= duration * FINISHED_RATIO)
}

Entry :: struct {
	source:      string,
	position:    f64,
	last_played: i64,
}
Store :: struct {
	entries: [dynamic]Entry,
	dirty:   bool,
}

get :: proc(store: ^Store, source: string) -> f64 {
	for entry in store.entries {if entry.source == source {return entry.position}}
	return 0
}

last_played :: proc(store: ^Store, source: string, descendants: bool = false) -> (latest: i64) {
	for entry in store.entries {
		if entry.source == source || (descendants && strings.has_prefix(entry.source, source)) {
			latest = max(latest, entry.last_played)
		}
	}
	return
}

record :: proc(
	store: ^Store,
	source: string,
	position: f64,
	finished: bool = false,
	played_at: i64 = 0,
) {
	if source == "" ||
	   played_at < 0 ||
	   (!finished && (position < 0 || math.is_nan(position) || math.is_inf(position))) {return}
	under_min := !finished && position < MIN_RESUME_SEC
	position := finished ? 0 : position
	for &entry, i in store.entries {
		if entry.source != source {continue}
		if under_min {
			// Rewinding an in-progress item to the start resets it; already-watched items stay watched.
			if entry.position > 0 {
				delete(entry.source)
				unordered_remove(&store.entries, i)
				store.dirty = true
			}
			return
		}
		latest := max(entry.last_played, played_at)
		if entry.position == position && entry.last_played == latest {return}
		if position == 0 && latest == 0 {
			delete(entry.source)
			unordered_remove(&store.entries, i)
		} else {
			entry.position, entry.last_played = position, latest
		}
		store.dirty = true
		return
	}
	if !under_min && (position > 0 || played_at > 0) {
		append(&store.entries, Entry{strings.clone(source), position, played_at})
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
	if unmarshal_err := json.unmarshal(data, &entries, .JSON); unmarshal_err != nil {
		if e, is_unsupported := unmarshal_err.(json.Unsupported_Type_Error); is_unsupported {
			delete(e.field)
		}
		return {}, false
	}
	for entry in entries {
		watched := entry.position == 0 && entry.last_played > 0
		record(
			&store,
			entry.source,
			entry.position,
			finished = watched,
			played_at = entry.last_played,
		)
	}
	store.dirty = false
	return store, true
}

save :: proc(store: ^Store, path: string) -> bool {
	if !store.dirty {return true}
	data, err := json.marshal(store.entries[:])
	if err != nil {return false}
	defer delete(data)
	if !storage.write_atomic(path, data) {return false}
	store.dirty = false
	return true
}

destroy :: proc(store: ^Store) {
	for entry in store.entries {delete(entry.source)}
	delete(store.entries)
	store^ = {}
}
