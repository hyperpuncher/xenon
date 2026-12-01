#+build linux:android
package player

import "../nfs"
import "base:runtime"
import "core:c"
import "core:fmt"
import "core:net"
import "core:strings"
import "core:sync"
import "core:sys/android"

@(private = "file")
NFS_READ_CHUNK :: 256 * 1024

@(private = "file")
Nfs_Stream :: struct {
	ctx:       ^nfs.NFS_Context,
	file:      ^nfs.NFS_File,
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
	if stream.file != nil {
		_ = nfs.nfs_close(stream.ctx, stream.file)
	}
	if stream.ctx != nil {
		nfs.nfs_destroy_context(stream.ctx)
	}
	delete(stream.url)
	free(stream)
}

@(private = "file")
open_via_export :: proc(
	export_url, url_str: string,
) -> (
	ctx: ^nfs.NFS_Context,
	file: ^nfs.NFS_File,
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

	cpath := strings.clone_to_cstring(decoded, context.temp_allocator)
	if nfs.nfs_open(ctx, cpath, 0, &file) != 0 || file == nil {
		fmt.eprintln("nfs_jni: open failed:", decoded, string(nfs.nfs_get_error(ctx)))
		nfs.nfs_destroy_context(ctx)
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
		cur_pos: u64
		if nfs.nfs_lseek(
			   reused.ctx,
			   reused.file,
			   start_pos,
			   0,
			   /* SEEK_SET */
			   &cur_pos,
		   ) == 0 {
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
		ctx = nfs.nfs_init_context()
		if ctx == nil {return 0}
		nfs.nfs_set_timeout(ctx, 5000)
		nfs.nfs_set_autoreconnect(ctx, 0)
		nfs.nfs_set_readonly(ctx, 1)

		parsed := nfs.nfs_parse_url_full(ctx, raw_url)
		if parsed == nil {
			fmt.eprintln("nfs_jni: parse failed:", string(nfs.nfs_get_error(ctx)))
			nfs.nfs_destroy_context(ctx)
			return 0
		}
		defer nfs.nfs_destroy_url(parsed)

		if nfs.nfs_mount(ctx, parsed.server, parsed.path) != 0 {
			fmt.eprintln("nfs_jni: mount failed:", string(nfs.nfs_get_error(ctx)))
			nfs.nfs_destroy_context(ctx)
			return 0
		}

		if nfs.nfs_open(ctx, parsed.file, 0, &file) != 0 || file == nil {
			fmt.eprintln("nfs_jni: open failed:", string(nfs.nfs_get_error(ctx)))
			nfs.nfs_destroy_context(ctx)
			return 0
		}
	}

	end_pos: u64
	if nfs.nfs_lseek(
		   ctx,
		   file,
		   0,
		   2,
		   /* SEEK_END */
		   &end_pos,
	   ) != 0 {
		fmt.eprintln("nfs_jni: seek end failed:", string(nfs.nfs_get_error(ctx)))
		_ = nfs.nfs_close(ctx, file)
		nfs.nfs_destroy_context(ctx)
		return 0
	}

	cur_pos: u64
	if nfs.nfs_lseek(
		   ctx,
		   file,
		   start_pos,
		   0,
		   /* SEEK_SET */
		   &cur_pos,
	   ) != 0 {
		fmt.eprintln("nfs_jni: seek start failed:", string(nfs.nfs_get_error(ctx)))
		_ = nfs.nfs_close(ctx, file)
		nfs.nfs_destroy_context(ctx)
		return 0
	}

	stream := new(Nfs_Stream)
	stream.ctx = ctx
	stream.file = file
	stream.size = i64(end_pos)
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
	if handle == 0 || jbuf == nil || length <= 0 {return 0}
	stream := cast(^Nfs_Stream)uintptr(handle)

	if stream.buf_pos >= stream.buf_len {
		// Refill the 256 KiB read-ahead buffer in a single NFS RPC so 1-byte EBML reads stay in RAM.
		stream.buf_start += i64(stream.buf_len)
		stream.buf_pos = 0
		stream.buf_len = 0
		n := nfs.nfs_read(
			stream.ctx,
			stream.file,
			raw_data(stream.buf[:]),
			c.size_t(len(stream.buf)),
		)
		if n < 0 {
			stream.failed = true
			fmt.eprintln("nfs_jni: read failed:", string(nfs.nfs_get_error(stream.ctx)))
			return -1
		}
		if n == 0 {return 0}
		stream.buf_len = int(n)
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
