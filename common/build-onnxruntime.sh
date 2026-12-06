#!/bin/bash
# Shared recipe for the `extra` SDK stage: produce a per-platform onnxruntime an
# addon can drop in.
#
#   wasm        : STATIC lib built from source with JSPI => -fwasm-exceptions,
#                 matching score's -sJSPI link (public prebuilts are legacy-EH
#                 and leave __resumeException undefined at link).
#   arm desktop : SHARED lib (libonnxruntime.so/.dylib) built from source with the
#                 accelerator EPs that help score's real-time-CV workload -- MLAS
#                 +KleidiAI (default on aarch64) plus XNNPACK, and CoreML on Apple.
#                 Shared, not static: it bundles the EPs + third-party deps
#                 (abseil/protobuf/onnx/re2/...) inside the .so, so the consumer
#                 links one library and there are no protobuf/Abseil symbol clashes
#                 with score's own copies. (Static is only needed for wasm.)
#                 NOT enabled: ACL, ArmNN (removed from ORT v1.25), DirectML,
#                 WebGPU, Vulkan/OpenCL. QNN/RKNPU/Hailo are separate runtimes,
#                 not ORT EPs -- handled as their own `extra` artifacts.
#   x86_64      : the upstream prebuilt is already well-tuned -> repackage.
#
# Output: $SDK_ROOT/onnxruntime-<version>-<platform>[-<arch>].tar.xz
#   <version> is $ONNXRUNTIME_VERSION for wasm, $ONNXRUNTIME_NATIVE_VERSION for
#   everything else (see common/versions.sh).
#
# macOS deployment target of the arm64 build. Microsoft's own macOS packages are
# built for 14.0 (MACOSX_DEPLOYMENT_TARGET in mac-cpu-packing-jobs.yml), which is
# what made the NuGet dylib refuse to load on anything older than score's 12.0.
# The sources themselves still support 12.0: the one C++20 library feature that
# needs 13.3 (std::chrono's operator<<, logging.cc) is guarded on
# __MAC_OS_X_VERSION_MIN_REQUIRED and falls back to date.h, and CoreML ops newer
# than the target are behind @available. So build for the SDK's own target.
ORT_MACOS_DEPLOY_TARGET="${ORT_MACOS_DEPLOY_TARGET:-${MACOS_VERSION:-12.0}}"
source ../common/versions.sh

_ort_src() {   # version -- ensure the pinned onnxruntime source tree exists
  # One tree per version: the self-hosted runners keep their work dir, and a tree
  # left by an older pin would otherwise be built under the new version's name.
  local v="$1"
  [[ -d "onnxruntime-$v" ]] || git clone --quiet --depth 1 --recursive \
    --branch "v$v" https://github.com/ossia/onnxruntime "onnxruntime-$v"
}

# A static archive may legitimately leave libc/libc++ symbols undefined, so grepping
# for individual names only catches what we already know about. Link a trivial user
# with score's flags instead: anything the archive needs and cannot get is an error
# here rather than in every consumer.
_ort_wasm_linktest() {   # stage
  local stage="$1" d; d="$(mktemp -d)"
  cat > "$d/t.cpp" <<'EOF'
#include <onnxruntime_c_api.h>
int main() { return OrtGetApiBase() == nullptr; }
EOF
  em++ -fwasm-exceptions -pthread -msimd128 -sJSPI -sERROR_ON_UNDEFINED_SYMBOLS=1 \
    -I"$stage/include" "$d/t.cpp" "$stage/lib/libonnxruntime.a" -o "$d/t.js"
  rm -rf "$d"
}

_ort_headers() {   # src stage -- public C/C++ API + enabled-EP provider factory headers
  local src="$1" stage="$2"
  cp -a "$src/include/onnxruntime/core/session/." "$stage/include/"
  for h in coreml/coreml_provider_factory.h xnnpack/xnnpack_provider_factory.h; do
    if [[ -f "$src/include/onnxruntime/core/providers/$h" ]]; then
      cp "$src/include/onnxruntime/core/providers/$h" "$stage/include/"
    fi
  done
}

# onnxruntime's license and the notices of everything it embeds travel with the
# binary: consumers register them for their about box / bundle (score-addon-onnx
# reads LICENSE and ThirdPartyNotices.txt from the archive root).
_ort_notices() {   # src stage
  local f
  for f in LICENSE ThirdPartyNotices.txt; do
    if [[ -f "$1/$f" ]]; then cp "$1/$f" "$2/"; fi
  done
}

# Lay out the libs the way the repackaged NuGet runtimes are (_ort_repackage) and
# the way consumers expect: one real libonnxruntime.<v>.dylib, and
# libonnxruntime.1.dylib / libonnxruntime.dylib as symlinks to it. A plain `cp` of
# CMake's output would dereference its symlink chain into three full copies.
_ort_dylib_layout() {   # builddir stage version
  local b="$1" stage="$2" v="$3"
  [[ -f "$b/libonnxruntime.$v.dylib" ]] ||
    { echo "build-onnxruntime: no libonnxruntime.$v.dylib in $b" >&2; exit 1; }
  cp "$b/libonnxruntime.$v.dylib" "$stage/lib/"
  ln -sf "libonnxruntime.$v.dylib" "$stage/lib/libonnxruntime.1.dylib"
  ln -sf "libonnxruntime.$v.dylib" "$stage/lib/libonnxruntime.dylib"
}

build_onnxruntime() {
  local plat="${EXTRA_PLATFORM:?set EXTRA_PLATFORM}"
  local arch="${CPU_ARCH:-${TARGET_ARCH:-$(uname -m)}}"
  local stage tag out src v="$ONNXRUNTIME_NATIVE_VERSION"
  if [[ "$plat" == wasm ]]; then v="$ONNXRUNTIME_VERSION"; fi
  src="onnxruntime-$v"
  stage="$PWD/.ort-stage"; rm -rf "$stage"; mkdir -p "$stage/lib" "$stage/include"

  case "$plat" in
    wasm)
      tag="wasm"; _ort_src "$v"
      ( cd "$src"
        # build.py hardcodes cmake/external/emsdk, both to install a toolchain and
        # to locate Emscripten.cmake. Point it at ours so it cannot pull its own.
        # It is a submodule path, so `git submodule sync` refuses to see a symlink
        # there; _ort_src already cloned recursively, so skip that step.
        rm -rf cmake/external/emsdk
        ln -s "${EMSDK:?EMSDK unset}" cmake/external/emsdk
        # $CXXFLAGS et al. reach CMAKE_CXX_FLAGS and add -mrelaxed-simd, which turns
        # on MLAS dispatch declarations whose definitions ORT never compiles. Its own
        # flags already match what score links with.
        env -u CFLAGS -u CXXFLAGS -u LDFLAGS \
        python3 tools/ci_build/build.py \
          --config Release --build_dir build-wasm \
          --build_wasm_static_lib --enable_wasm_simd --enable_wasm_threads \
          --enable_wasm_jspi --skip_tests --parallel --compile_no_warning_as_error \
          --emsdk_version "${EMSDK_VERSION:?EMSDK_VERSION unset}" --skip_submodule_sync \
          --cmake_extra_defines onnxruntime_BUILD_UNIT_TESTS=OFF
        cp build-wasm/Release/libonnxruntime_webassembly.a "$stage/lib/libonnxruntime.a"
        cp -a include/onnxruntime/core/session/. "$stage/include/" )
      _ort_wasm_linktest "$stage"
      _ort_notices "$src" "$stage"
      ;;

    macos)
      tag="macos-$arch"
      if [[ "$arch" =~ (arm64|aarch64) ]]; then
        _ort_src "$v"
        # CMAKE_POLICY_VERSION_MINIMUM: XNNPACK pulls psimd, whose
        # cmake_minimum_required(2.8) CMake 4 (Homebrew's) refuses outright.
        # CMAKE_IGNORE_PREFIX_PATH: as everywhere in the SDK (common.sh), keep
        # Homebrew out. onnxruntime's FetchContent deps try find_package first, and
        # a Homebrew protobuf (36.x) gets picked over the vendored 21.12, whose
        # protoc then generates CoreML sources the 36.x headers reject.
        # Deployment target: build.py only turns --apple_deploy_target into
        # CMAKE_OSX_DEPLOYMENT_TARGET for --macos framework / iOS builds; for this
        # plain shared-lib build it only reaches vcpkg, so the dylib silently got
        # the host SDK's version (minos 26.0 on Xcode 26). Pass it to CMake and in
        # MACOSX_DEPLOYMENT_TARGET (what onnxruntime's own mac pipeline sets).
        # common.sh's CFLAGS/CXXFLAGS carry -ffast-math and their own
        # -mmacosx-version-min; replace them so neither changes onnxruntime's
        # numerics or its target. build.py sets every flag it needs, except:
        # the CoreML EP (coreml/model/model.mm, ConfigureOptimizationHints) uses
        # MLOptimizationHints (macOS 14.4) and MLSpecializationStrategy (15.0)
        # behind a compile-time SDK check only, no @available. With an Xcode 16+
        # SDK and any target below 15.0 -- 13.3 included -- that is an
        # -Werror=unguarded-availability-new error. Keep it a warning: clang
        # weak-links the class, and the code only runs when a session sets the
        # CoreML "ModelSpecializationStrategy" option, which score-addon-onnx
        # does not (it passes MLComputeUnits only).
        ( cd "$src"
          env -u LDFLAGS -u CFLAGS_NOARCH \
              CFLAGS="-Wno-error=unguarded-availability-new" \
              CXXFLAGS="-Wno-error=unguarded-availability-new" \
              OBJCXXFLAGS="-Wno-error=unguarded-availability-new" \
              MACOSX_DEPLOYMENT_TARGET="$ORT_MACOS_DEPLOY_TARGET" \
          python3 tools/ci_build/build.py \
            --config Release --build_dir build-mac --parallel ${ORT_JOBS:-} --skip_tests \
            --use_coreml --use_xnnpack --osx_arch arm64 \
            --apple_deploy_target "$ORT_MACOS_DEPLOY_TARGET" \
            --enable_lto --build_shared_lib \
            --cmake_extra_defines onnxruntime_BUILD_UNIT_TESTS=OFF \
                                  CMAKE_POLICY_VERSION_MINIMUM=3.5 \
                                  CMAKE_OSX_DEPLOYMENT_TARGET="$ORT_MACOS_DEPLOY_TARGET" \
                                  "CMAKE_IGNORE_PREFIX_PATH=/opt/homebrew;/usr/local" )
        _ort_dylib_layout "$src/build-mac/Release" "$stage" "$v"
        _ort_headers "$src" "$stage"
        _ort_notices "$src" "$stage"
        _ort_check_macos_target "$stage/lib/libonnxruntime.$v.dylib"
      else
        _ort_repackage macos "$arch" "$stage" "$v"
      fi
      ;;

    linux)
      tag="linux-$arch"
      if [[ "$arch" =~ (aarch64|arm64) ]]; then
        _ort_src "$v"
        ( cd "$src"
          python3 tools/ci_build/build.py \
            --config Release --build_dir build-linux --parallel --skip_tests \
            --use_xnnpack --enable_lto --build_shared_lib \
            --cmake_extra_defines onnxruntime_BUILD_UNIT_TESTS=OFF \
                                  onnxruntime_USE_ARM_NEON_NCHWC=ON \
                                  CMAKE_POLICY_VERSION_MINIMUM=3.5 )
        cp -a "$src"/build-linux/Release/libonnxruntime.so* "$stage/lib/"
        _ort_headers "$src" "$stage"
        _ort_notices "$src" "$stage"
      else
        _ort_repackage linux "$arch" "$stage" "$v"
      fi
      ;;

    windows) tag="windows-$arch"; _ort_repackage windows "$arch" "$stage" "$v" ;;
    *) echo "build-onnxruntime: unknown EXTRA_PLATFORM='$plat'" >&2; exit 1 ;;
  esac

  # Versioned, so a consumer can pin the onnxruntime it wants rather than whatever
  # the release happens to carry.
  out="$SDK_ROOT/onnxruntime-$v-$tag.tar.xz"
  ( cd "$stage" && XZ_OPT='-T0 -9' tar caf "$out" . )
  rm -rf "$stage"
  echo "build-onnxruntime: produced $out"
}

# The dylib must load on every macOS score supports: check what the linker wrote
# rather than trust that the deployment target reached every object (LTO, asm).
_ort_check_macos_target() {   # dylib
  local minos
  minos="$(otool -l "$1" | awk '/LC_BUILD_VERSION/{f=1} f&&$1=="minos"{print $2; exit}')"
  echo "build-onnxruntime: $(basename "$1") minos=$minos (wanted $ORT_MACOS_DEPLOY_TARGET)"
  if [[ "$minos" != "$ORT_MACOS_DEPLOY_TARGET" ]]; then
    echo "build-onnxruntime: $1 has minos $minos, not $ORT_MACOS_DEPLOY_TARGET" >&2
    exit 1
  fi
}

_ort_repackage() {   # plat arch stage version -- repackage the upstream prebuilt (x86_64/win)
  local plat="$1" arch="$2" stage="$3" rid v="$4"
  case "$plat" in
    macos)   rid="osx-x64" ;;
    linux)   rid="linux-x64" ;;
    windows) rid="win-x64" ;;
  esac
  local d; d="$(mktemp -d)"
  curl -fsSL -o "$d/ort.nupkg" \
    "https://api.nuget.org/v3-flatcontainer/microsoft.ml.onnxruntime/$v/microsoft.ml.onnxruntime.$v.nupkg"
  unzip -q "$d/ort.nupkg" -d "$d/pkg"
  local native="$d/pkg/runtimes/$rid/native"
  [[ -d "$native" ]] || { echo "build-onnxruntime: no $rid runtime in onnxruntime $v" >&2; exit 1; }
  cp -a "$d/pkg/build/native/include/." "$stage/include/"
  _ort_notices "$d/pkg" "$stage"
  case "$plat" in
    macos)
      cp "$native/libonnxruntime.dylib" "$stage/lib/libonnxruntime.$v.dylib"
      ln -sf "libonnxruntime.$v.dylib" "$stage/lib/libonnxruntime.1.dylib"
      ln -sf "libonnxruntime.$v.dylib" "$stage/lib/libonnxruntime.dylib" ;;
    linux)
      cp "$native/libonnxruntime.so" "$stage/lib/libonnxruntime.so.$v"
      ln -sf "libonnxruntime.so.$v" "$stage/lib/libonnxruntime.so.1"
      ln -sf libonnxruntime.so.1 "$stage/lib/libonnxruntime.so"
      cp "$native/libonnxruntime_providers_shared.so" "$stage/lib/" ;;
    windows)
      cp "$native/"* "$stage/lib/" ;;
  esac
  rm -rf "$d"
}
