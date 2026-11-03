# Starfish C interface

source: https://github.com/mariotaku/ss4s

revision: `dfba721b85420ccabf91dac65be73984bf1865f9`

this interface comes from the upstream SMP wrapper through LeanTube. LeanTube
adds playback rate and installed video capability queries. optional LG
functions use weak references and return false when unavailable.
the seek wrapper forwards LG `Seek` without direct pipeline access. Odin supplies
`position` in milliseconds and `retainLastRenderedFrame: true`. the reader,
decoder, and display window stay open. the last picture stays visible.

license: LGPL-3.0. the license and the GNU GPL version 3 text are included.

the interface lets Odin call the installed LG C++ library without copying a
C++ object or `std::string` layout into Odin. it contains no reader, network,
queue, or player control logic.

`just tv-build` compiles a separate, replaceable shared library with the
webOS SDK headers and compiler. the TV supplies `libplayerAPIs.so.1` and
the C++ runtime. neither is copied into the package or replaced.

to replace the interface, build the same C API and replace the app-private
shared library while the app is closed.
