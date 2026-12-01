#+build linux:android
package browser

import sdl "vendor:sdl3"
import img "vendor:sdl3/image"

decode_jpeg :: proc(bytes: []u8, request: Image_Request) -> ^sdl.Surface {
	_ = request
	io := sdl.IOFromConstMem(raw_data(bytes), uint(len(bytes)))
	if io == nil {return nil}
	return img.Load_IO(io, true)
}
