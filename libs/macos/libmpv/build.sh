#!/bin/bash
# Builds libmpv for macOS as one universal Mpv.xcframework: arm64 and x86_64,
# macOS 12 and up, everything but the system's own frameworks linked in.
#
#   ./build.sh [fetch] [arm64] [x86_64] [package]      all of it by default
#   ./build.sh arm64-mpv                               mpv alone, again
#
# WORK (default ./work) holds the sources, builds and the result. Needs Xcode
# and python3; meson, ninja, cmake and jinja2 go into a venv in WORK, and nasm
# (for the x86_64 assembly) is built there. Nothing is installed on the Mac.
set -euo pipefail

HERE=$(cd "$(dirname "$0")" && pwd)
WORK=${WORK:-$HERE/work}
mkdir -p "$WORK"
WORK=$(cd "$WORK" && pwd)
SRC=$WORK/src
LOGS=$WORK/logs
VENV=$WORK/venv
JOBS=${JOBS:-$(sysctl -n hw.ncpu)}
MIN=12.0
source "$HERE/versions.sh"
mkdir -p "$SRC" "$LOGS"

say() { echo "$(date +%H:%M:%S) $*"; }
quietly() { # log command...
  local log=$LOGS/$1.log; shift
  "$@" > "$log" 2>&1 || { tail -40 "$log"; echo "failed, see $log"; exit 1; }
}
# An empty folder, and only ever one inside WORK.
fresh() {
  local dir=${1:?}
  case $dir in
    *..*) echo "not cleared: $dir"; exit 1 ;;
    "${WORK:?}"/?*) ;;
    *) echo "not cleared: $dir"; exit 1 ;;
  esac
  if [ -d "$dir" ]; then find "${dir:?}" -mindepth 1 -delete; fi
  mkdir -p "$dir"
}

# --- Sources ---------------------------------------------------------------

checkout() { # name url revision
  local dir=$SRC/$1
  if [ "$(cat "$dir/.git/pinned" 2>/dev/null)" != "$3" ]; then
    fresh "$dir"; git init -q "$dir"
    git -C "$dir" fetch -q --depth 1 "$2" "$3"
    git -C "$dir" -c advice.detachedHead=false checkout -q FETCH_HEAD
    echo "$3" > "$dir/.git/pinned"
  else
    git -C "$dir" checkout -qf HEAD
    git -C "$dir" clean -qfdx
  fi
}

archive() { # file url sha256
  [ -f "$SRC/$1" ] || { curl -sSLf -o "$SRC/$1.part" "$2"; mv "$SRC/$1.part" "$SRC/$1"; }
  echo "$3  $SRC/$1" | shasum -a 256 -c - > /dev/null || { echo "$1: wrong checksum"; exit 1; }
}

fetch() {
  say "sources"
  local name url revision patch project
  while read -r name url revision; do
    [ -z "$name" ] || checkout "$name" "$url" "$revision"
  done <<< "$SOURCES"
  git -C "$SRC/libplacebo" submodule update -q --init --depth 1 3rdparty/glad 3rdparty/jinja 3rdparty/markupsafe 3rdparty/fast_float
  for project in mpv libplacebo; do
    for patch in "$HERE/patches/$project/"*.patch; do git -C "$SRC/$project" apply "$patch"; done
  done
  archive MoltenVK-macos.tar "$MOLTENVK_URL" "$MOLTENVK_SHA256"
  fresh "$SRC/MoltenVK"
  tar -xf "$SRC/MoltenVK-macos.tar" -C "$SRC/MoltenVK" --strip-components 1
  archive nasm.tar.xz "$NASM_URL" "$NASM_SHA256"
  if [ ! -x "$WORK/nasm/bin/nasm" ]; then
    fresh "$SRC/nasm"; tar -xf "$SRC/nasm.tar.xz" -C "$SRC/nasm" --strip-components 1
    mkdir -p "$WORK/nasm/bin"
    (cd "$SRC/nasm" && quietly nasm-setup ./configure && quietly nasm make -j "$JOBS" nasm && cp nasm "$WORK/nasm/bin/")
  fi
  if [ ! -x "$VENV/bin/meson" ]; then
    python3 -m venv "$VENV"
    quietly venv "$VENV/bin/pip" install -q $PYTHON_TOOLS
  fi
}

# --- One architecture ------------------------------------------------------

setup() { # arch
  ARCH=$1
  PREFIX=$WORK/$ARCH/prefix
  OUT=$WORK/$ARCH/build
  mkdir -p "$PREFIX/lib/pkgconfig" "$OUT" "$WORK/bin"
  # Only the tools above and the system's: nothing a Mac happens to have in
  # Homebrew gets linked in.
  export PATH="$WORK/bin:$VENV/bin:$WORK/nasm/bin:/usr/bin:/bin:/usr/sbin:/sbin"
  export MACOSX_DEPLOYMENT_TARGET=$MIN
  export PKG_CONFIG_PATH=$PREFIX/lib/pkgconfig PKG_CONFIG_LIBDIR=$PREFIX/lib/pkgconfig
  # The prefix holds static libraries only, so pkg-config always says all.
  printf '#!/bin/sh\nexec "%s/bin/pkgconf" --static "$@"\n' "$VENV" > "$WORK/bin/pkg-config-static"
  chmod +x "$WORK/bin/pkg-config-static"
  FLAGS="-arch $ARCH -mmacosx-version-min=$MIN"
  CROSS=$WORK/$ARCH/cross.ini
  cross > "$CROSS"
}

cross() { # link arguments...
  local family=$ARCH lang extra=
  [ "$ARCH" = arm64 ] && family=aarch64
  [ $# = 0 ] || extra=$(printf ", '%s'" "$@")
  printf "[binaries]\nc = 'clang'\ncpp = 'clang++'\nobjc = 'clang'\nobjcpp = 'clang++'\nar = 'ar'\nstrip = 'strip'\n"
  printf "nasm = '%s'\npkg-config = '%s'\n[built-in options]\n" "$WORK/nasm/bin/nasm" "$WORK/bin/pkg-config-static"
  for lang in c cpp objc objcpp; do
    printf "%s_args = ['-arch', '%s', '-mmacosx-version-min=%s', '-ffile-prefix-map=%s=.', '-I%s/include']\n" \
      $lang "$ARCH" $MIN "$WORK" "$PREFIX"
    printf "%s_link_args = ['-arch', '%s', '-mmacosx-version-min=%s', '-L%s/lib'%s]\n" $lang "$ARCH" $MIN "$PREFIX" "$extra"
  done
  printf "[properties]\nneeds_exe_wrapper = true\n[host_machine]\nsystem = 'darwin'\nsubsystem = 'macos'\n"
  printf "cpu_family = '%s'\ncpu = '%s'\nendian = 'little'\n" $family "$ARCH"
}

# mpv and FFmpeg keep how they were configured, and where, in the library:
# without this Mac's folders, and so its user's name.
nameless() { # config.h
  if [ -f "$1" ]; then sed -i '' "s|$WORK|/libmpv|g" "$1"; fi
}

mesonb() { # name options...
  local name=${1:?}; shift
  say "$ARCH $name"
  fresh "$OUT/$name"
  quietly "$ARCH-$name-setup" meson setup "$OUT/$name" "$SRC/$name" --cross-file "$CROSS" \
    --prefix="$PREFIX" --libdir=lib --buildtype=release --default-library=static \
    -Db_ndebug=true --wrap-mode=nodownload "$@"
  nameless "$OUT/$name/config.h"
  quietly "$ARCH-$name" ninja -C "$OUT/$name" -j "$JOBS" install
}

cmakeb() { # name options...
  local name=${1:?}; shift
  say "$ARCH $name"
  fresh "$OUT/$name"
  quietly "$ARCH-$name-setup" cmake -S "$SRC/$name" -B "$OUT/$name" -G Ninja -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX="$PREFIX" -DCMAKE_INSTALL_LIBDIR=lib -DBUILD_SHARED_LIBS=OFF \
    -DCMAKE_OSX_ARCHITECTURES="$ARCH" -DCMAKE_OSX_DEPLOYMENT_TARGET=$MIN -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
    -DCMAKE_C_FLAGS="-ffile-prefix-map=$WORK=." -DCMAKE_CXX_FLAGS="-ffile-prefix-map=$WORK=." "$@"
  quietly "$ARCH-$name" ninja -C "$OUT/$name" -j "$JOBS" install
}

vulkan() {
  # MoltenVK itself as the Vulkan library, without a loader.
  cp -R "$SRC/Vulkan-Headers/include/." "$PREFIX/include/"
  mkdir -p "$PREFIX/share/vulkan/registry"
  cp "$SRC/Vulkan-Headers/registry/vk.xml" "$PREFIX/share/vulkan/registry/"
  lipo "$SRC/MoltenVK/MoltenVK/static/MoltenVK.xcframework/macos-arm64_x86_64/libMoltenVK.a" \
    -thin "$ARCH" -output "$PREFIX/lib/libMoltenVK.a"
  local patch
  patch=$(awk '/^#define VK_HEADER_VERSION / {print $3}' "$PREFIX/include/vulkan/vulkan_core.h")
  cat > "$PREFIX/lib/pkgconfig/vulkan.pc" <<PC
Name: Vulkan
Description: MoltenVK, linked in
Version: 1.4.$patch
Libs: -L$PREFIX/lib -lMoltenVK -lc++ -framework Metal -framework IOSurface -framework QuartzCore -framework CoreGraphics -framework IOKit -framework Foundation -framework AppKit
Cflags: -I$PREFIX/include
PC
}

ffmpeg() {
  say "$ARCH ffmpeg"
  fresh "$OUT/ffmpeg"; cd "$OUT/ffmpeg"
  quietly "$ARCH-ffmpeg-setup" "$SRC/ffmpeg/configure" --prefix="$PREFIX" --enable-static --disable-shared --enable-pic \
    --enable-cross-compile --arch="$ARCH" --target-os=darwin --cc="clang $FLAGS" --cxx="clang++ $FLAGS" \
    --extra-cflags="-ffile-prefix-map=$WORK=." \
    --pkg-config="$WORK/bin/pkg-config-static" --x86asmexe="$WORK/nasm/bin/nasm" \
    --disable-programs --disable-doc --disable-debug \
    --enable-videotoolbox --enable-audiotoolbox --enable-securetransport --enable-libdav1d \
    --disable-sdl2 --disable-xlib --disable-libxcb --disable-vulkan --disable-lzma \
    --disable-indev=avfoundation --disable-outdev=audiotoolbox
  nameless config.h
  quietly "$ARCH-ffmpeg" make -j "$JOBS" install
  cd "$HERE"
}

build() { # arch
  setup "$1"
  mesonb freetype -Dharfbuzz=disabled -Dpng=disabled -Dbrotli=disabled -Dbzip2=disabled -Dzlib=internal -Dtests=disabled
  mesonb fribidi -Ddocs=false -Dbin=false -Dtests=false
  mesonb harfbuzz -Dfreetype=disabled -Dglib=disabled -Dgobject=disabled -Dcairo=disabled -Dicu=disabled -Dtests=disabled \
    -Dutilities=disabled -Ddocs=disabled -Dintrospection=disabled -Dcoretext=disabled -Dchafa=disabled
  mesonb libass -Dfontconfig=disabled -Dcoretext=enabled -Ddirectwrite=disabled -Drequire-system-font-provider=false \
    -Dasm=disabled -Dtest=disabled -Dprofile=disabled -Dfuzz=disabled -Dcompare=disabled
  mesonb dav1d -Denable_tools=false -Denable_tests=false -Denable_examples=false
  mesonb lcms2 -Dutils=false -Dtests=disabled -Dfastfloat=false -Dthreaded=false -Djpeg=disabled -Dtiff=disabled
  cmakeb uchardet -DBUILD_BINARY=OFF
  cmakeb glslang -DENABLE_OPT=OFF -DGLSLANG_TESTS=OFF -DENABLE_GLSLANG_BINARIES=OFF -DENABLE_SPVREMAPPER=OFF \
    -DENABLE_HLSL=OFF -DGLSLANG_ENABLE_INSTALL=ON
  vulkan
  LIBRARY_PATH="$PREFIX/lib" mesonb libplacebo -Dopengl=enabled -Dvulkan=enabled -Dvk-proc-addr=enabled \
    -Dvulkan-registry="$PREFIX/share/vulkan/registry/vk.xml" -Dglslang=enabled -Dshaderc=disabled -Dvulkan-sdk="$PREFIX" \
    -Dd3d11=disabled -Dlcms=enabled -Dlibdovi=disabled -Ddemos=false -Dtests=false -Dbench=false -Dfuzz=false \
    -Dunwind=disabled -Dxxhash=disabled
  ffmpeg
  mpv
}

mpv() {
  # Only mpv's own API is exported: neither MoltenVK's Vulkan nor FFmpeg can be
  # taken for another copy of it in the app.
  cross '-Wl,-exported_symbol,_mpv_*' > "$CROSS"
  mesonb mpv --default-library=shared \
    -Dswift-flags="-target $ARCH-apple-macos$MIN -Xcc -ffile-prefix-map=$WORK=." \
    -Dlibmpv=true -Dcplayer=false -Dgpl=false -Dtests=false -Dfuzzers=false \
    -Dlua=disabled -Djavascript=disabled -Dmanpage-build=disabled -Dhtml-build=disabled -Dpdf-build=disabled \
    -Dcocoa=enabled -Dgl=enabled -Dgl-cocoa=enabled -Dplain-gl=enabled \
    -Dvideotoolbox-gl=enabled -Dvideotoolbox-pl=enabled -Dswift-build=enabled -Dmacos-media-player=disabled \
    -Dmacos-cocoa-cb=disabled -Dmacos-touchbar=disabled -Dvulkan=enabled \
    -Dcoreaudio=enabled -Daudiounit=disabled -Davfoundation=disabled \
    -Dlcms2=enabled -Duchardet=enabled -Dlibarchive=disabled -Dlibbluray=disabled -Ddvdnav=disabled -Dcdda=disabled \
    -Drubberband=disabled -Dzimg=disabled -Dlibcurl=disabled -Djpeg=disabled \
    -Dsdl2-audio=disabled -Dsdl2-video=disabled -Dsdl2-gamepad=disabled -Dopenal=disabled -Dvapoursynth=disabled \
    -Dsixel=disabled -Dcaca=disabled -Dzlib=enabled -Diconv=enabled
}

# --- Mpv.xcframework -------------------------------------------------------

package() {
  say "package"
  local dist=$WORK/dist arch name path slices=()
  local framework=$dist/stage/Mpv.framework
  fresh "$dist"; mkdir -p "$framework/Versions/A/"{Headers,Modules,Resources} "$dist/libmpv-xcframeworks"
  for arch in arm64 x86_64; do
    if [ -f "$WORK/$arch/prefix/lib/libmpv.2.dylib" ]; then
      cp "$WORK/$arch/prefix/lib/libmpv.2.dylib" "$dist/stage/$arch.dylib"
      strip -x "$dist/stage/$arch.dylib"
      # Xcode's own Swift libraries: only /usr/lib/swift is on every Mac.
      for path in $(otool -l "$dist/stage/$arch.dylib" | awk '$1 == "path" && $2 ~ /Xcode/ {print $2}'); do
        install_name_tool -delete_rpath "$path" "$dist/stage/$arch.dylib"
      done
      slices+=("$dist/stage/$arch.dylib")
    fi
  done
  local binary=$framework/Versions/A/Mpv
  lipo -create "${slices[@]}" -output "$binary"
  install_name_tool -id @rpath/Mpv.framework/Versions/A/Mpv "$binary"
  cp "$WORK/arm64/prefix/include/mpv/"{client,render,render_gl,stream_cb}.h "$framework/Versions/A/Headers/"
  printf '#import "client.h"\n#import "render.h"\n#import "render_gl.h"\n#import "stream_cb.h"\n' > "$framework/Versions/A/Headers/Mpv.h"
  printf 'framework module Mpv {\n  umbrella header "Mpv.h"\n  export *\n  module * { export * }\n}\n' \
    > "$framework/Versions/A/Modules/module.modulemap"
  sed "s/@VERSION@/$MPV_VERSION/;s/@BUILD@/$BUILD/;s/@MIN@/$MIN/" "$HERE/Info.plist.in" > "$framework/Versions/A/Resources/Info.plist"
  licences > "$framework/Versions/A/Resources/LICENSES.txt"
  cp "$framework/Versions/A/Resources/LICENSES.txt" "$dist/"
  ln -s A "$framework/Versions/Current"
  for name in Mpv Headers Modules Resources; do ln -s "Versions/Current/$name" "$framework/$name"; done
  if strings - "$binary" | grep -F "$HOME"; then echo "the library names this Mac's folders"; exit 1; fi
  codesign --force -s - "$framework/Versions/A"
  quietly xcframework xcodebuild -create-xcframework -framework "$framework" -output "$dist/libmpv-xcframeworks/Mpv.xcframework"
  fresh "$dist/stage"; rmdir "$dist/stage"
  # For CocoaPods (the Makefile) and for the Swift Package Manager.
  local base=libmpv-xcframeworks_${BUILD}_macos-universal
  COPYFILE_DISABLE=1 tar --uid 0 --gid 0 --uname root --gname wheel -czf "$dist/$base.tar.gz" -C "$dist" libmpv-xcframeworks
  (cd "$dist/libmpv-xcframeworks" && zip -qry -X "../${base}_Mpv.zip" Mpv.xcframework)
  (cd "$dist" && shasum -a 256 ./*.tar.gz ./*.zip | sed 's| \./| |' | tee SHA256SUMS)
}

licences() {
  local name file
  echo "libmpv for macOS, build $BUILD. mpv is built without its GPL parts (LGPL 2.1"
  echo "or later), and so is FFmpeg. Linked in, from the sources and revisions below:"
  echo
  echo "$SOURCES" | awk 'NF {print "- " $1 ": " $2 " " $3}'
  echo "- MoltenVK: $MOLTENVK_URL"
  while read -r name file; do
    [ -n "$name" ] || continue
    printf '\n\n==================== %s: %s ====================\n\n' "$name" "$file"
    cat "$SRC/$name/$file"
  done <<< "$LICENCES"
}

[ $# -gt 0 ] || set -- fetch arm64 x86_64 package
for step in "$@"; do
  case $step in
    fetch | package) $step ;;
    arm64 | x86_64) build "$step" ;;
    arm64-mpv | x86_64-mpv) setup "${step%-mpv}"; mpv ;;
    *) echo "unknown step: $step"; exit 2 ;;
  esac
done
say "done"
