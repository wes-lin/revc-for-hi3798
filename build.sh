#!/usr/bin/env bash
# Cross-build the reVC (GTA: Vice City) port for Hi3798MV200 / EmuELEC.
#
# The engine is a native AArch64 rebuild that talks GLES2 through the Mali
# fbdev SDL2 and plays audio through OpenAL/mpg123.  Game data is never
# included: the user supplies their own Vice City PC files.
#
# Pinned sources (see SOURCES.lock):
#   reVC   nosro1/re3      @ b9f0b23466ab4db76615cc2c761df9013a838184
#   librw  nosro1/librw    @ 81c9426cdde73717b04ae4dfc0f6c255f74a3a8a
#   openal openal-soft     @ 1.19.1
#   mpg123 mpg123          @ 1.31.2
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "${SCRIPT_DIR}/scripts/env.sh"

[[ "${HISTB_TARGET}" == mv200 ]] || { echo "reVC: skipped for ${HISTB_TARGET}"; exit 0; }

REVC_COMMIT=b9f0b23466ab4db76615cc2c761df9013a838184
REVC_ARCHIVE="${HISTB_WORK_ROOT}/cache/sources/re3-${REVC_COMMIT}.tar.gz"
REVC_SHA256=9ed831bc2942eacf68117df3d6407ca3dc79f2544badf933307b68883824f126
LIBRW_COMMIT=81c9426cdde73717b04ae4dfc0f6c255f74a3a8a
LIBRW_ARCHIVE="${HISTB_WORK_ROOT}/cache/sources/librw-${LIBRW_COMMIT}.tar.gz"
LIBRW_SHA256=a94faf62cdeed5ef62cc39ff9bb290e0201a8892c205373806376ed788975afe
OPENAL_VERSION=1.19.1
OPENAL_ARCHIVE="${HISTB_WORK_ROOT}/cache/sources/openal-soft-${OPENAL_VERSION}.tar.gz"
MPG123_VERSION=1.31.2
MPG123_ARCHIVE="${HISTB_WORK_ROOT}/cache/sources/mpg123-${MPG123_VERSION}.tar.bz2"

WORK="${HISTB_WORK_ROOT}/build/ports/revc-${REVC_COMMIT}"

DEPS="${WORK}/deps"
SRC="${WORK}/re3"
CMAKE="${HISTB_WORK_ROOT}/host-tools/cmake-3.20.6-linux-x86_64/bin/cmake"
JOBS="${HISTB_JOBS:-4}"
DESTINATION=${PORT_DESTDIR:-$HISTB_WORK_ROOT/staging/ports/revc}
[[ "${1:-}" != --plan ]] || { echo "Build revc using $CC and runtime $HISTB_RUNTIME_PREFIX -> $DESTINATION"; exit 0; }
python3 "$HISTB_WORKSPACE_ROOT/scripts/fetch.py" "$SCRIPT_DIR/SOURCES.lock" --cache "$HISTB_WORK_ROOT/cache/sources"
if [[ ! -x "$CMAKE" ]]; then
  cmake_root=${CMAKE%/bin/cmake}
  [[ ! -e "$cmake_root" ]] || { echo "Incomplete CMake installation: $cmake_root" >&2; exit 1; }
  mkdir -p "$HISTB_WORK_ROOT/host-tools"
  cmake_stage=$(mktemp -d "$HISTB_WORK_ROOT/host-tools/.cmake-XXXXXX")
  trap 'rm -rf -- "$cmake_stage"' EXIT
  tar -xzf "$HISTB_WORK_ROOT/cache/sources/cmake-3.20.6-linux-x86_64.tar.gz" -C "$cmake_stage"
  mv "$cmake_stage/cmake-3.20.6-linux-x86_64" "$cmake_root"
  rmdir "$cmake_stage"
  trap - EXIT
fi
"$CMAKE" --version | head -n 1
if python3 "$HISTB_WORKSPACE_ROOT/scripts/port-package.py" current "$DESTINATION" --repo "$SCRIPT_DIR" >/dev/null 2>&1; then
 echo "Reuse verified revc package: $DESTINATION"; exit 0
fi
PREFIX=$HISTB_WORK_ROOT/build/ports/revc-stage
mkdir -p "$PREFIX"
case "$WORK" in "$HISTB_WORK_ROOT/build/ports/"*) rm -rf "$WORK";; *) exit 2;; esac
mkdir -p "$WORK"


require_archive() {
  local path=$1 name=$2
  [[ -f "${path}" ]] || {
    echo "missing ${name} source archive: ${path}" >&2
    echo "run scripts/fetch-sources.sh to download the pinned archives" >&2
    exit 1
  }
}
verify_hash() {
  local path=$1 expected=$2 name=$3
  [[ -n "${expected}" ]] || return 0
  local actual
  actual="$(sha256sum "${path}" | awk '{print $1}')"
  [[ "${actual}" == "${expected}" ]] || {
    echo "${name} source checksum mismatch" >&2
    echo "  expected: ${expected}" >&2
    echo "  actual:   ${actual}" >&2
    exit 1
  }
}

require_archive "${REVC_ARCHIVE}" reVC
require_archive "${LIBRW_ARCHIVE}" librw
require_archive "${OPENAL_ARCHIVE}" openal-soft
require_archive "${MPG123_ARCHIVE}" mpg123
verify_hash "${REVC_ARCHIVE}" "${REVC_SHA256}" reVC
verify_hash "${LIBRW_ARCHIVE}" "${LIBRW_SHA256}" librw

ALSA_LIB_DIR="$(dirname "${HISTB_ALSA_LIBRARY}")"
[[ -d "${ALSA_LIB_DIR}" ]] || { echo "alsa runtime library is missing: ${HISTB_ALSA_LIBRARY}" >&2; exit 1; }

# ---------------------------------------------------------------- dependencies
# OpenAL is needed by reVC's audio engine; mpg123 decodes the radio stations.
build_openal() {
  local tree="${WORK}/openal-soft-${OPENAL_VERSION}"
  [[ -d "${tree}" ]] || { mkdir -p "${tree}"; tar -xzf "${OPENAL_ARCHIVE}" --strip-components=1 -C "${tree}"; }
  local bld="${WORK}/openal-build"

  # openal-soft generates headers with build-time helpers (bin2h, bsincgen).  Its
  # nested cmake build inherits the cross compiler, so those helpers would come
  # out as AArch64 binaries the build host cannot run.  Pre-build them with the
  # host compiler; the targets then already exist and are not rebuilt.
  mkdir -p "${bld}/native-tools"
  for tool in bin2h bsincgen; do
    if [ ! -x "${bld}/native-tools/${tool}" ]; then
      gcc -O2 -o "${bld}/native-tools/${tool}" "${tree}/native-tools/${tool}.c" -lm
    fi
  done
  "${CMAKE}" -S "${tree}" -B "${bld}" \
    -DCMAKE_SYSTEM_NAME=Linux -DCMAKE_SYSTEM_PROCESSOR=aarch64 \
    -DCMAKE_C_COMPILER="${HISTB_CROSS_PREFIX}gcc" \
    -DCMAKE_CXX_COMPILER="${HISTB_CROSS_PREFIX}g++" \
    -DCMAKE_C_COMPILER_FOR_BUILD=gcc \
    -DCMAKE_CXX_COMPILER_FOR_BUILD=g++ \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX="${DEPS}" \
    -DALSOFT_BACKEND_ALSA=ON -DALSOFT_BACKEND_PULSEAUDIO=OFF \
    -DALSOFT_BACKEND_OSS=OFF -DALSOFT_BACKEND_PORTAUDIO=OFF \
    -DALSOFT_BACKEND_JACK=OFF -DALSOFT_EXAMPLES=OFF -DALSOFT_TESTS=OFF \
    -DALSOFT_UTILS=OFF -DALSOFT_CONFIG=ON -DALSOFT_EMBED_HRTF_DATA=ON \
    -DALSA_INCLUDE_DIR="${HISTB_ALSA_INCLUDE}" \
    -DALSA_LIBRARY="${HISTB_ALSA_LIBRARY}" \
    -DCMAKE_C_FLAGS="-D_GNU_SOURCE -I${HISTB_ALSA_INCLUDE}" \
    -DCMAKE_EXE_LINKER_FLAGS="-L${ALSA_LIB_DIR}" \
    -DCMAKE_SHARED_LINKER_FLAGS="-L${ALSA_LIB_DIR}"
  "${CMAKE}" --build "${bld}" -j"${JOBS}"
  "${CMAKE}" --install "${bld}"
}

build_mpg123() {
  local tree="${WORK}/mpg123-${MPG123_VERSION}"
  [[ -d "${tree}" ]] || { mkdir -p "${tree}"; tar -xjf "${MPG123_ARCHIVE}" --strip-components=1 -C "${tree}"; }
  ( cd "${tree}" && ./configure --host=aarch64-linux-gnu --prefix="${DEPS}" \
      --with-cpu=aarch64 --enable-shared --disable-static \
      CC="${HISTB_CROSS_PREFIX}gcc" CFLAGS="-O2" >/dev/null && make -j"${JOBS}" >/dev/null && make install >/dev/null )
}

mkdir -p "${DEPS}"
if [ ! -f "${DEPS}/lib/libopenal.so" ]; then
  echo "reVC: building openal-soft ${OPENAL_VERSION}"
  build_openal
fi
if [ ! -f "${DEPS}/lib/libmpg123.so" ]; then
  echo "reVC: building mpg123 ${MPG123_VERSION}"
  build_mpg123
fi

# ------------------------------------------------------------------------- SDL2
# reVC asks SDL for a 960x540 video mode, but the Mali fbdev backend only
# exposes the panel mode.  This patch teaches it to advertise 960x540 when
# HISTB_REVC_FULLSCREEN_720 is set, which the launcher exports.  A private SDL2
# is built here so the runtime copy (used by RetroArch and the frontend) keeps
# its own behaviour.
SDL_VERSION=2.0.9
SDL_ARCHIVE="${HISTB_WORK_ROOT}/cache/sources/SDL2-${SDL_VERSION}.tar.gz"
SDL_SRC="${WORK}/SDL2-${SDL_VERSION}"
SDL_BLD="${WORK}/SDL2-${SDL_VERSION}-build"
SDL_PREFIX="${DEPS}/sdl2"
require_archive "${SDL_ARCHIVE}" SDL2

if [ ! -f "${SDL_PREFIX}/lib/libSDL2-2.0.so.0.9.0" ]; then
  echo "reVC: building SDL2 ${SDL_VERSION} with the 540p display-mode patch"
  rm -rf -- "${SDL_SRC}" "${SDL_BLD}"
  mkdir -p "${SDL_SRC}" "${SDL_BLD}"
  tar -xzf "${SDL_ARCHIVE}" --strip-components=1 -C "${SDL_SRC}"
  patch -d "${SDL_SRC}" -p1 --batch --forward \
    < "${HISTB_WORKSPACE_ROOT}/packages/runtime/patches/SDL2-git-001-enable_mali.patch"
  # This patch also touches the generated ./configure, where hunks can mismatch;
  # --forward keeps the already-correct hunks and ignores the rest, matching
  # what build-sdl2.sh does for the runtime copy.
  patch -d "${SDL_SRC}" -p1 --batch --forward \
    < "${HISTB_WORKSPACE_ROOT}/packages/runtime/patches/SDL2-git-HiSTB.patch"
  patch -d "${SDL_SRC}" -p1 --batch --forward \
    < "${HISTB_WORKSPACE_ROOT}/packages/runtime/patches/SDL2-git-evdev-scan.patch"
  patch -d "${SDL_SRC}" -p1 --batch --forward \
    < "${SCRIPT_DIR}/patches/SDL2-Mali-ReVC-540p.patch"
  ( cd "${SDL_BLD}" && \
    CPPFLAGS="-DEGL_API_FBDEV=1 -DEGL_API_UTGARD=1 -I${HISTB_ALSA_INCLUDE} -I${HISTB_VENDOR_INCLUDE}" \
    CFLAGS="-O2" \
    LDFLAGS="-L${ALSA_LIB_DIR}" \
    "${SDL_SRC}/configure" --host=aarch64-linux-gnu --prefix="${SDL_PREFIX}" \
      --enable-video-mali --disable-video-x11 --disable-video-wayland \
      --disable-video-dummy --disable-video-opengl --disable-video-vulkan \
      --enable-video-opengles --enable-video-opengles1 --enable-video-opengles2 \
      --disable-libudev --enable-alsa --disable-pulseaudio --disable-jack \
      --disable-esd --disable-pipewire --disable-libsamplerate \
      --disable-shared --enable-static=no --enable-shared \
      --disable-static --disable-rpath \
      CC="${HISTB_CROSS_PREFIX}gcc" >/dev/null && \
    make -j"${JOBS}" >/dev/null && make install >/dev/null )
fi

# ---------------------------------------------------------------------- engine
rm -rf -- "${SRC}"
mkdir -p "${SRC}"
tar -xzf "${REVC_ARCHIVE}" --strip-components=1 -C "${SRC}"
# The archive carries the reVC tree only; librw is vendored separately.
rm -rf -- "${SRC}/vendor/librw"
mkdir -p "${SRC}/vendor/librw"
tar -xzf "${LIBRW_ARCHIVE}" --strip-components=1 -C "${SRC}/vendor/librw"

patch -d "${SRC}" -p1 --batch --fuzz=0 < "${SCRIPT_DIR}/patches/reVC-HiSTB-GLES2.patch"
patch -d "${SRC}" -p1 --batch --fuzz=0 < "${SCRIPT_DIR}/patches/reVC-locked-revision.patch"
patch -d "${SRC}/vendor/librw" -p1 --batch --fuzz=0 < "${SCRIPT_DIR}/patches/librw-HiSTB-GLES2.patch"

# librw insists on find_package(OpenGL) even though the board only has GLES2
# through the vendor Mali library, so hand CMake that library and its headers.
GPU_ROOT="${HISTB_SDK_ROOT}/source/msp/api/gpu"
MALI_LIB=$(find "${GPU_ROOT}/lib/platform_fbdev" -path '*aarch64*' -name 'libMali.so' 2>/dev/null | head -n1)
MALI_INC="${GPU_ROOT}/include"
[[ -n "${MALI_LIB}" && -d "${MALI_INC}" ]] || {
  echo "reVC: Mali GLES headers/library not found under ${GPU_ROOT}" >&2
  exit 1
}

# SDL2 headers come from the component build tree, like the other targets.
SDL2_INCLUDE="${SDL_PREFIX}/include/SDL2"
SDL2_LIBRARY="${SDL_PREFIX}/lib/libSDL2.so"
[[ -f "${SDL2_INCLUDE}/SDL.h" && -f "${SDL2_LIBRARY}" ]] || {
  echo "reVC: private SDL2 build is incomplete: ${SDL_PREFIX}" >&2
  exit 1
}

# librw must not try to build desktop GL or Vulkan paths.
"${CMAKE}" -S "${SRC}" -B "${WORK}/build" \
  -DCMAKE_SYSTEM_NAME=Linux -DCMAKE_SYSTEM_PROCESSOR=aarch64 \
  -DHISTB_SOURCE_REVISION="${REVC_COMMIT}" \
  -DCMAKE_C_COMPILER="${HISTB_CROSS_PREFIX}gcc" \
  -DCMAKE_CXX_COMPILER="${HISTB_CROSS_PREFIX}g++" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_C_FLAGS="-DHISTB_MALI_GLES2 -O2" \
  -DCMAKE_CXX_FLAGS="-DHISTB_MALI_GLES2 -O2" \
  -DCMAKE_EXE_LINKER_FLAGS="-Wl,-rpath-link,${DEPS}/lib -Wl,-rpath-link,${ALSA_LIB_DIR}" \
  -DSDL2_INCLUDE_DIR="${SDL2_INCLUDE}" \
  -DSDL2_LIBRARY="${SDL2_LIBRARY}" \
  -DOPENGL_INCLUDE_DIR="${MALI_INC}" \
  -DOPENGL_EGL_INCLUDE_DIR="${MALI_INC}" \
  -DOPENGL_egl_LIBRARY="${MALI_LIB}" \
  -DOPENGL_gl_LIBRARY="${MALI_LIB}" \
  -DLIBRW_PLATFORM=GL3 \
  -DLIBRW_GL3_GFXLIB=SDL2 \
  -DLIBRW_SHARED=OFF \
  -DOPENAL_LIBRARY="${DEPS}/lib/libopenal.so" \
  -DOPENAL_INCLUDE_DIR="${DEPS}/include/AL" \
  -Dmpg123_LIBRARIES="${DEPS}/lib/libmpg123.so" \
  -Dmpg123_INCLUDE_DIR="${DEPS}/include"
"${CMAKE}" --build "${WORK}/build" --target reVC -j"${JOBS}"

# --------------------------------------------------------------- port payload
# A self-contained folder the user can copy to another device: engine, the
# four libraries it needs, and a launcher that resolves itself by relative path.
PORT="${PREFIX}"
install -d "${PORT}/lib" "${PREFIX}/licenses"
install -m 0755 "${WORK}/build/src/reVC" "${PORT}/reVC"
# libatomic ships with the toolchain (GCC runtime for 128-bit atomics).
ATOMIC_LIB="$("${HISTB_CROSS_PREFIX}gcc" -print-file-name=libatomic.so.1 2>/dev/null)"
[[ -f "${ATOMIC_LIB}" ]] || ATOMIC_LIB=""
# Ship each library once under the name the engine actually looks up (its
# SONAME).  No symlinks and no versioned duplicates: the port folder must copy
# cleanly to FAT/exFAT cards, which cannot store links.
ship_lib() {
  local soname=$1
  shift
  local src="" candidate
  for candidate in "$@"; do
    [[ -f "${candidate}" ]] && { src="${candidate}"; break; }
  done
  [[ -n "${src}" ]] || { echo "reVC: required library not found: ${soname}" >&2; exit 1; }
  install -m 0755 "${src}" "${PORT}/lib/${soname}"
}
ship_lib libSDL2-2.0.so.0 \
  "${SDL_PREFIX}/lib/libSDL2-2.0.so.0" \
  "${HISTB_RUNTIME_PREFIX}/lib/libSDL2-2.0.so.0"
ship_lib libopenal.so.1 "${DEPS}/lib/libopenal.so.1" \
  "${HISTB_RUNTIME_PREFIX}/lib/libopenal.so.1"
ship_lib libmpg123.so.0 "${DEPS}/lib/libmpg123.so.0" \
  "${HISTB_RUNTIME_PREFIX}/lib/libmpg123.so.0"
ship_lib libatomic.so.1 "${ATOMIC_LIB}"
install -m 0755 "${SCRIPT_DIR}/runtime/revc.sh" "${PORT}/revc.sh"
install -m 0644 "${SCRIPT_DIR}/README.md" "${PORT}/README.txt" 2>/dev/null || true

"${HISTB_CROSS_PREFIX}strip" "${PORT}/reVC"

# The build left the dependency and toolchain paths in RPATH.  The launcher
# passes an explicit --library-path, so the binary must not carry host paths.
# Rewrite the string table entries in place to a harmless value.
python3 "$HISTB_WORKSPACE_ROOT/scripts/strip-host-paths.py" \
  "${PORT}/reVC" "${DEPS}" "${HISTB_WORK_ROOT}" "${HISTB_SDK_ROOT}"


install -m 0644 "${SRC}/LICENSE" "${PREFIX}/licenses/LICENSE" 2>/dev/null || true
cat > "${PREFIX}/licenses/BUILD-INFO" <<INFO
version=1.0
revision=${REVC_COMMIT}
librw_revision=${LIBRW_COMMIT}
openal=${OPENAL_VERSION}
mpg123=${MPG123_VERSION}
binary_sha256=$(sha256sum "${PORT}/reVC" | awk '{print $1}')
INFO

"$HISTB_WORKSPACE_ROOT/scripts/check-elf-abi.sh" "${PORT}/reVC"
echo "reVC (@${REVC_COMMIT:0:12}) built into ${PORT}"

# The exported package is self-contained except for the target C runtime/Mali driver.
install -d "$PREFIX/lib" "$PREFIX/share"
install -m 755 "$HISTB_RUNTIME_PREFIX/lib/libasound.so.2" "$PREFIX/lib/libasound.so.2"
cp -a "$HISTB_RUNTIME_PREFIX/share/alsa" "$PREFIX/share/"
cp "$HISTB_RUNTIME_PREFIX/share/licenses/"* "$PREFIX/licenses/"
python3 "$HISTB_WORKSPACE_ROOT/scripts/port-package.py" record "$PREFIX" --repo "$SCRIPT_DIR"
bash "$SCRIPT_DIR/scripts/check.sh" "$PREFIX"
mkdir -p "$(dirname "$DESTINATION")"
[[ ! -e "$DESTINATION.previous" ]] || { echo 'A previous package needs review' >&2; exit 1; }
if [[ -d "$DESTINATION" ]]; then mv "$DESTINATION" "$DESTINATION.previous"; fi
mv "$PREFIX" "$DESTINATION"
rm -rf "$DESTINATION.previous"
echo "Published package: $DESTINATION"
