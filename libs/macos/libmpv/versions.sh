# What libmpv is built from. BUILD names the release.
BUILD=20261223
MPV_VERSION=0.42.0

# name, repository, revision
SOURCES='
mpv https://github.com/mpv-player/mpv.git ec87451370bfe19ad36976bc27658cce1648828d
libplacebo https://code.videolan.org/videolan/libplacebo.git 4cae5a1bdc32084b4757eca9906433d56f3aa3d4
ffmpeg https://github.com/FFmpeg/FFmpeg.git 74e4393595cf2b5857f0da925c4e0dd74ea306e5
libass https://github.com/libass/libass.git bbb3c7f1570a4a021e52683f3fbdf74fe492ae84
freetype https://gitlab.freedesktop.org/freetype/freetype.git 42608f77f20749dd6ddc9e0536788eaad70ea4b5
fribidi https://github.com/fribidi/fribidi.git 68162babff4f39c4e2dc164a5e825af93bda9983
harfbuzz https://github.com/harfbuzz/harfbuzz.git 33a3f8de60dcad7535f14f07d6710144548853ac
dav1d https://code.videolan.org/videolan/dav1d.git 42b2b24fb8819f1ed3643aa9cf2a62f03868e3aa
lcms2 https://github.com/mm2/Little-CMS.git 5176347635785e53ee5cee92328f76fda766ecc6
uchardet https://gitlab.freedesktop.org/uchardet/uchardet.git ae6302a016088ad07177f86d417b20010053632b
glslang https://github.com/KhronosGroup/glslang.git b5782e52ee2f7b3e40bb9c80d15b47016e008bc9
Vulkan-Headers https://github.com/KhronosGroup/Vulkan-Headers.git e3b1eec08173d6b825cd3ac88c885a63b621504a
'

# The Khronos release's own binary, both architectures in one static library.
MOLTENVK_URL=https://github.com/KhronosGroup/MoltenVK/releases/download/v1.4.2/MoltenVK-macos.tar
MOLTENVK_SHA256=f95765a6229cb7b915990a2890ce12ebe36a730b021545d3d52ae69ce4c4024e

NASM_URL=https://www.nasm.us/pub/nasm/releasebuilds/2.16.03/nasm-2.16.03.tar.xz
NASM_SHA256=1412a1c760bbd05db026b6c0d1657affd6631cd0a63cddb6f73cc6d4aa616148

PYTHON_TOOLS='meson==1.11.2 ninja==1.13.2 cmake==4.5.1 pkgconf==2.4.3.post2 jinja2==3.1.6'

# The licence texts that go into the framework.
LICENCES='
mpv Copyright
mpv LICENSE.LGPL
ffmpeg LICENSE.md
ffmpeg COPYING.LGPLv2.1
libplacebo LICENSE
libplacebo/3rdparty/fast_float LICENSE-MIT
libplacebo/3rdparty/glad LICENSE
MoltenVK LICENSE
glslang LICENSE.txt
libass COPYING
freetype LICENSE.TXT
freetype docs/FTL.TXT
fribidi COPYING
harfbuzz COPYING
dav1d COPYING
lcms2 LICENSE
uchardet COPYING
Vulkan-Headers LICENSE.md
'
