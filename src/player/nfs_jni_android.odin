#+build linux:android
package player

import "../nfs"
import "base:runtime"
import "core:fmt"
import "core:net"
import "core:strings"
import "core:sync"
import "core:sys/android"

@(private = "file")
NFS_READ_CHUNK :: 256 * 1024

@(private = "file")
Nfs_Stream :: struct {
	ctx:       ^nfs.Client,
	file:      ^nfs.File,
	size:      i64,
	url:       string,
	failed:    bool,
	buf_start: i64,
	buf_pos:   int,
	buf_len:   int,
	buf:       [NFS_READ_CHUNK]u8,
}

// Reuse the mounted NFS handle across ExoPlayer's close()+open() seek cycles.
@(private = "file")
nfs_cache_mutex: sync.Mutex
@(private = "file")
nfs_cached_stream: ^Nfs_Stream
@(private = "file")
nfs_export_url: string

@(private)
nfs_jni_set_export :: proc(export_url: string) {
	sync.mutex_lock(&nfs_cache_mutex)
	defer sync.mutex_unlock(&nfs_cache_mutex)
	delete(nfs_export_url)
	nfs_export_url = strings.clone(export_url)
}

@(private = "file")
destroy_stream :: proc(stream: ^Nfs_Stream) {
	if stream == nil {return}
	nfs.close(stream.file)
	nfs.destroy(stream.ctx)
	delete(stream.url)
	free(stream)
}

@(private = "file")
open_via_export :: proc(
	export_url, url_str: string,
) -> (
	ctx: ^nfs.Client,
	file: ^nfs.File,
	matched: bool,
) {
	if export_url == "" {return nil, nil, false}
	base := export_url
	if q := strings.index_byte(base, '?'); q >= 0 {base = base[:q]}
	base = strings.trim_right(base, "/")
	if !strings.has_prefix(url_str, base) {return nil, nil, false}

	rel := url_str[len(base):]
	if q := strings.index_byte(rel, '?'); q >= 0 {rel = rel[:q]}
	if rel == "" || rel[0] != '/' {return nil, nil, false}

	decoded, ok_dec := net.percent_decode(rel, context.temp_allocator)
	if !ok_dec {decoded = rel}

	err: string
	ctx, err = nfs.connect(export_url)
	if ctx == nil {
		fmt.eprintln("nfs_jni: connect failed:", err)
		delete(err)
		return nil, nil, true
	}
	delete(err)

	opened: bool
	file, opened = nfs.open(ctx, decoded)
	if !opened {
		fmt.eprintln("nfs_jni: open failed:", decoded, nfs.error_message(ctx))
		nfs.destroy(ctx)
		return nil, nil, true
	}
	return ctx, file, true
}

@(export, link_name = "Java_org_hyperpuncher_xenon_NfsDataSource_nativeFlushCache")
jni_nfs_flush_cache :: proc "c" (_: ^android.JNIEnv, _: android.jclass) {
	context = runtime.default_context()
	sync.mutex_lock(&nfs_cache_mutex)
	stream := nfs_cached_stream
	nfs_cached_stream = nil
	sync.mutex_unlock(&nfs_cache_mutex)
	destroy_stream(stream)
}

@(export, link_name = "Java_org_hyperpuncher_xenon_NfsDataSource_nativeOpen")
jni_nfs_open :: proc "c" (
	env: ^android.JNIEnv,
	_: android.jclass,
	jurl: android.jstring,
	offset: android.jlong,
) -> android.jlong {
	context = runtime.default_context()
	defer free_all(context.temp_allocator)
	if jurl == nil {return 0}
	raw_url := env->GetStringUTFChars(jurl, nil)
	if raw_url == nil {return 0}
	defer env->ReleaseStringUTFChars(jurl, raw_url)

	url_str := string(raw_url)
	start_pos := max(i64(0), i64(offset))

	sync.mutex_lock(&nfs_cache_mutex)
	reused: ^Nfs_Stream
	if nfs_cached_stream != nil && nfs_cached_stream.url == url_str {
		reused = nfs_cached_stream
		nfs_cached_stream = nil
	}
	export_copy := strings.clone(nfs_export_url, context.temp_allocator)
	sync.mutex_unlock(&nfs_cache_mutex)

	if reused != nil {
		// Serve in-buffer seeks with zero NFS RPCs.
		if start_pos >= reused.buf_start && start_pos <= reused.buf_start + i64(reused.buf_len) {
			reused.buf_pos = int(start_pos - reused.buf_start)
			return android.jlong(uintptr(reused))
		}
		if _, ok := nfs.seek(reused.file, start_pos, 0); ok {
			reused.buf_start = start_pos
			reused.buf_pos = 0
			reused.buf_len = 0
			return android.jlong(uintptr(reused))
		}
		destroy_stream(reused)
	}

	ctx, file, matched := open_via_export(export_copy, url_str)
	if matched {
		if ctx == nil || file == nil {return 0}
	} else {
		err: string
		ctx, file, err = nfs.open_url(url_str, timeout_ms = 5000, autoreconnect = 0)
		if err != "" {
			fmt.eprintln("nfs_jni: open_url failed:", err)
			delete(err)
			return 0
		}
	}

	if _, ok := nfs.seek(file, start_pos, 0); !ok {
		nfs.close(file)
		nfs.destroy(ctx)
		return 0
	}

	stream := new(Nfs_Stream)
	stream.ctx = ctx
	stream.file = file
	stream.size = i64(file.size)
	stream.url = strings.clone(url_str)
	stream.buf_start = start_pos
	return android.jlong(uintptr(stream))
}

@(export, link_name = "Java_org_hyperpuncher_xenon_NfsDataSource_nativeLength")
jni_nfs_length :: proc "c" (
	_: ^android.JNIEnv,
	_: android.jclass,
	handle: android.jlong,
) -> android.jlong {
	if handle == 0 {return -1}
	stream := cast(^Nfs_Stream)uintptr(handle)
	return android.jlong(stream.size)
}

@(export, link_name = "Java_org_hyperpuncher_xenon_NfsDataSource_nativeRead")
jni_nfs_read :: proc "c" (
	env: ^android.JNIEnv,
	_: android.jclass,
	handle: android.jlong,
	jbuf: android.jbyteArray,
	offset: android.jint,
	length: android.jint,
) -> android.jint {
	context = runtime.default_context()
	defer free_all(context.temp_allocator)
	if handle == 0 || jbuf == nil || length <= 0 {return 0}
	stream := cast(^Nfs_Stream)uintptr(handle)

	if stream.buf_pos >= stream.buf_len {
		// Refill the 256 KiB read-ahead buffer in a single NFS RPC so 1-byte EBML reads stay in RAM.
		stream.buf_start += i64(stream.buf_len)
		stream.buf_pos = 0
		stream.buf_len = 0
		n := nfs.read(stream.ctx, stream.file, stream.buf[:])
		if n < 0 {
			stream.failed = true
			fmt.eprintln("nfs_jni: read failed:", nfs.error_message(stream.ctx))
			return -1
		}
		if n == 0 {return 0}
		stream.buf_len = n
	}

	avail := stream.buf_len - stream.buf_pos
	copy_len := min(int(length), avail)
	env->SetByteArrayRegion(
		jbuf,
		offset,
		android.jsize(copy_len),
		cast(^android.jbyte)&stream.buf[stream.buf_pos],
	)
	stream.buf_pos += copy_len
	return android.jint(copy_len)
}

@(export, link_name = "Java_org_hyperpuncher_xenon_NfsDataSource_nativeClose")
jni_nfs_close :: proc "c" (_: ^android.JNIEnv, _: android.jclass, handle: android.jlong) {
	context = runtime.default_context()
	if handle == 0 {return}
	stream := cast(^Nfs_Stream)uintptr(handle)
	if stream.failed {
		destroy_stream(stream)
		return
	}
	sync.mutex_lock(&nfs_cache_mutex)
	old := nfs_cached_stream
	nfs_cached_stream = stream
	sync.mutex_unlock(&nfs_cache_mutex)
	destroy_stream(old)
}
