#!/bin/bash -eux

# zstd for score's MSVC and clang-cl builds, which link the SDK's zstd and no
# copy of its own. In sysroot/, as in the MinGW SDK, which is where score looks
# for it ($OSSIA_SDK/sysroot/lib/cmake/zstd).
#
# Built with cl, without /GL: plain COFF objects that both of score's toolsets
# link, MSVC (link.exe) and ClangCL. The C runtime is CMake's default, the
# release DLL one (/MD), as score and the Qt it is built with use.
# zstd names the archive zstd_static.lib on MSVC; the installed CMake package
# (zstd::libzstd_static) points at it. The MinGW sysroot cannot be reused here:
# its objects call MinGW's ___chkstk_ms, which no MSVC link provides.
#
# Run from a shell with git and cmake on PATH (e.g. Git Bash or MSYS2), in this
# directory. Visual Studio does not need to be on PATH: the Visual Studio
# generator finds it.

COMPRESSION_LIBS=zstd source ../common/clone-zlib.sh

INSTALL_PREFIX=${INSTALL_PREFIX:-c:/ossia-sdk-msvc}
MSVC_GENERATOR=${MSVC_GENERATOR:-Visual Studio 18 2026}

cmake -S "$ZSTD_SRC/build/cmake" -B "$ZSTD_SRC-build" \
  -G "$MSVC_GENERATOR" -A x64 \
  -DZSTD_BUILD_PROGRAMS=0 \
  -DBUILD_SHARED_LIBS=0 \
  -DBUILD_TESTING=0 \
  -DZSTD_BUILD_SHARED=0 \
  -DZSTD_BUILD_STATIC=1 \
  -DCMAKE_INSTALL_PREFIX="$INSTALL_PREFIX/sysroot"

cmake --build "$ZSTD_SRC-build" --config Release
cmake --build "$ZSTD_SRC-build" --config Release --target INSTALL

rm -rf "$INSTALL_PREFIX/sysroot/bin" "$INSTALL_PREFIX/sysroot/share/man"
