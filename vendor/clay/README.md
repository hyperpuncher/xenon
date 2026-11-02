# clay

copied from leantube, which pins upstream revision
`e6cc36941ab2af5d81107617039d6f527a1c660b`.

source: https://github.com/nicbarker/clay

`clay.h`, `clay.odin`, and `LICENSE.md` are vendored together. `just clay`
builds the Linux x86-64 archive from this header. no prebuilt archive is tracked.
the Odin binding uses leantube's ARM32 system-library import on webOS.
`just tv-build` compiles Clay for ARM32 and links it into the TV app.
