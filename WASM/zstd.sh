#!/bin/bash -eux

# zstd for Qt (its zstd feature) and for score, which links the SDK's zstd and
# no copy of its own; emscripten has no zstd port. In sysroot/, as on Linux and
# MSYS, which is where score looks for it ($OSSIA_SDK/sysroot/lib/cmake/zstd).
# Built with the SDK's flags: -pthread (zstd's multithreaded compression) and
# -fwasm-exceptions, which every object of the final link has to agree on.

source ./common.sh
COMPRESSION_LIBS=zstd source ../common/clone-zlib.sh

emcmake cmake -S "$ZSTD_SRC/build/cmake" -B "$ZSTD_SRC-build" \
  -GNinja \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_C_FLAGS="$CFLAGS" \
  -DZSTD_BUILD_PROGRAMS=0 \
  -DBUILD_SHARED_LIBS=0 \
  -DBUILD_TESTING=0 \
  -DZSTD_BUILD_SHARED=0 \
  -DZSTD_BUILD_STATIC=1 \
  -DCMAKE_INSTALL_PREFIX="$INSTALL_PREFIX/sysroot"

cmake --build "$ZSTD_SRC-build"
cmake --build "$ZSTD_SRC-build" --target install

rm -rf "$INSTALL_PREFIX/sysroot/bin" "$INSTALL_PREFIX/sysroot/share/man"
