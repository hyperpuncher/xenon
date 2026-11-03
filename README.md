# xenon

lightweight native media browser and player for webOS

uses existing NFO metadata and artwork, with direct NFS access. no video or
audio re-encoding.

## built with

- [odin](https://odin-lang.org/)
- [sdl3](https://www.libsdl.org/)
- [clay](https://github.com/nicbarker/clay)
- [ffmpeg](https://ffmpeg.org/)
- [libass](https://github.com/libass/libass) 0.17.5 or later
- [libnfs](https://github.com/sahlberg/libnfs)
- [libjpeg-turbo](https://libjpeg-turbo.org/) 3 or later

## development

work in progress. desktop and TV library browsing are available. playback is experimental.

```sh
just dev /path/to/media
just check
just test
```

TV builds use this project’s pinned tools and libraries in `.cache/toolchain`.
a LeanTube checkout is not needed. setup and builds do not access the TV.

```sh
just tv-setup
just tv-build
```
