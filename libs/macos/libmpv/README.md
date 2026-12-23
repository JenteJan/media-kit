# libmpv for macOS

`build.sh` builds the `Mpv.xcframework` that `media_kit_libs_macos_video`
downloads: mpv with everything but the system's frameworks linked in, for
arm64 and x86_64, macOS 12 and up.

    ./build.sh

It needs Xcode and python3 and takes about seven minutes on an M1 Max. Sources
are pinned by revision, and the MoltenVK and nasm downloads by checksum, in
`versions.sh`. The result is in `work/dist`.

What it has that the older libmpv-darwin-build did not:

- mpv's gpu-next renderer (libplacebo), over OpenGL for media_kit's texture and
  over Vulkan (MoltenVK) into a `CAMetalLayer` handed over as `wid`
  (`vo=gpu-next`, `gpu-api=vulkan`, `gpu-context=moltenvk`), which is how HDR
  reaches the screen on a Mac
- only `mpv_*` is exported, so neither MoltenVK nor FFmpeg can clash with
  another copy in the app

It is an LGPL build (`-Dgpl=false`, FFmpeg without `--enable-gpl`). The licences
of all that is linked in are in `LICENSES.txt`, in the framework too.

`patches/` holds what is changed in mpv and libplacebo; each patch says why.

`test/smoke.c` plays files through the packaged library without a window. The
workflow `libmpv-macos.yml` runs it on an Intel and an Apple silicon Mac.
