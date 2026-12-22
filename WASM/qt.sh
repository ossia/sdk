#!/bin/bash -eux

mkdir -p qt6-build-host
(
  # The host Qt tools build with the NATIVE compiler, so the emscripten target
  # flags exported by common.sh (inherited here from all.sh) must not leak into
  # it -- c++ rejects -sABORTING_MALLOC, -fwasm-exceptions, -msimd128, ...
  # Only the wasm build below (which re-sources common.sh) gets them.
  unset CFLAGS CXXFLAGS LDFLAGS
  cd qt6-build-host
  ../qt/configure \
     -skip qtwayland \
     -skip qtconnectivity \
     -skip qtserialport \
     -skip qtmultimedia \
     -skip qtquicktimeline \
     -skip qtquick3dphysics \
     -release \
     -nomake tests \
     -nomake examples \
     -cmake-generator Ninja \
     -no-feature-zstd \
     -no-intelcet \
     -no-glibc-fortify-source \
     -no-stack-protector \
     -no-stack-clash-protection \
     -no-relro-now-linker \
     -prefix /opt/ossia-sdk-wasm/qt6-host
  ninja
  ninja install
)

source ./common.sh

mkdir -p qt6-build-static
(
  # Safety net so the qt6-host tools (qlalr, moc, qmlcachegen, ...) invoked
  # during the cross-build always find their Qt libs even if rpath is off;
  # affects native host tools only, not the emcc/wasm output.
  export LD_LIBRARY_PATH="/opt/ossia-sdk-wasm/qt6-host/lib:${LD_LIBRARY_PATH:-}"
  cd qt6-build-static
  # Skip the same modules as the host build above: the wasm cross-build pulls
  # host tools (Qt6::balsam / Qt6Quick3DTools, QuickTimeline) from qt6-host, so
  # anything built here must also exist there. Multimedia isn't needed here.
  # Quick3D stays in: QML apps built on score (SAT's Domeport, for one) import
  # QtQuick3D, and a static wasm app can only link the QML plugins the SDK
  # ships. Its assimp model importer is left out, a viewer doesn't need it.
  ../qt/configure \
     -skip qtwayland \
     -skip qtconnectivity \
     -skip qtserialport \
     -skip qtmultimedia \
     -skip qtquicktimeline \
     -skip qtquick3dphysics \
     -release \
     -nomake tests \
     -nomake examples \
     -cmake-generator Ninja \
     -prefix /opt/ossia-sdk-wasm/qt-wasm \
     -feature-thread \
     -feature-wasm-jspi -feature-wasm-exceptions \
     -feature-wasm-simd128 \
     -feature-opengles3 \
     -feature-zstd \
     -qt-host-path /opt/ossia-sdk-wasm/qt6-host \
     -platform wasm-emscripten \
     -no-feature-quick3d-assimp \
     -- \
     -Dzstd_DIR=$INSTALL_PREFIX/sysroot/lib/cmake/zstd
  cmake .  -DCMAKE_C_FLAGS="$CFLAGS" \
  -DCMAKE_CXX_FLAGS="$CXXFLAGS" \
  -DCMAKE_CXX_STANDARD=23
  ninja
  ninja install
)

# Qt6Core now needs the SDK's zstd. The emscripten toolchain only searches below
# its root paths, which do not include sysroot/: this file, which Qt's toolchain
# includes, adds it, for every project configured with this Qt's qt-cmake.
cp qt.toolchain.extra.cmake "$INSTALL_PREFIX/qt-wasm/lib/cmake/Qt6/"
