#!/bin/bash -eux

# zstd for Qt (its zstd feature: zstd-compressed resources) and for score,
# which links the SDK's zstd and no copy of its own. In sysroot/, as on Linux and
# MSYS, which is where score looks for it ($OSSIA_SDK/sysroot/lib/cmake/zstd).
# A core input: Qt is configured against it.

source ./common.sh
COMPRESSION_LIBS=zstd source ../common/clone-zlib.sh

# The architectures come from CMAKE_OSX_ARCHITECTURES in the environment, as for
# Qt: arm64, or x86_64 and x86_64h.
cmake -S "$ZSTD_SRC/build/cmake" -B "$ZSTD_SRC-build" \
  -GNinja \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_C_FLAGS="$CFLAGS" \
  -DCMAKE_POSITION_INDEPENDENT_CODE=1 \
  -DZSTD_BUILD_PROGRAMS=0 \
  -DBUILD_SHARED_LIBS=0 \
  -DBUILD_TESTING=0 \
  -DZSTD_BUILD_SHARED=0 \
  -DZSTD_BUILD_STATIC=1 \
  -DCMAKE_INSTALL_PREFIX="$INSTALL_PREFIX/sysroot" \
  $CMAKE_ADDITIONAL_FLAGS

cmake --build "$ZSTD_SRC-build"
cmake --build "$ZSTD_SRC-build" --target install/strip

rm -rf "$INSTALL_PREFIX/sysroot/bin" "$INSTALL_PREFIX/sysroot/share/man"
