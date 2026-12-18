#!/bin/bash
# Shared recipe for the `extra` SDK stage: build onnxruntime from source for one
# platform and package it as a release asset an addon can drop in.
#
# Every platform builds the same source: $ONNXRUNTIME_VERSION from
# $ONNXRUNTIME_REF of ossia/onnxruntime (upstream + our patches, see
# common/versions.sh). Built from source rather than repackaged from Microsoft's
# NuGet so that every platform gets the SDK's deployment targets (macOS 12.0, the
# AlmaLinux 9 glibc), the same execution providers, and no telemetry.
#
#   wasm    : STATIC lib built with JSPI => -fwasm-exceptions, matching score's
#             -sJSPI link (public prebuilts are legacy-EH and leave
#             __resumeException undefined at link).
#   desktop : SHARED lib. It bundles the EPs + third-party deps
#             (abseil/protobuf/onnx/re2/...) inside one library, so the consumer
#             links one library and there are no protobuf/Abseil symbol clashes
#             with score's own copies.
#             Execution providers: the default CPU EP (MLAS; +KleidiAI, ORT's
#             default on arm64) everywhere, XNNPACK on arm64 macOS/Linux (not
#             with MSVC: its fp16 kernels need <arm_fp16.h>), CoreML on Apple.
#             NOT enabled: GPU EPs (CUDA/TensorRT/DirectML/WebGPU), ACL, ArmNN.
#             QNN/RKNPU/Hailo are separate runtimes, handled as their own
#             `extra` artifacts.
#             Telemetry is off (--no_telemetry): since 1.32 build.py enables
#             1DS telemetry by default for native builds.
#
# Output: $SDK_ROOT/onnxruntime-<version>-<tag>.tar.xz, tag one of
#   wasm macos-arm64 macos-x86_64 linux-x86_64 linux-aarch64 windows-x86_64
#   windows-arm64. Layout (the contract score-addon-onnx / sherpa-plugins rely on):
#     include/                 C/C++ session headers + enabled-EP factory headers
#     lib/                     see below
#     LICENSE, ThirdPartyNotices.txt
#     VERSION_NUMBER           "<version>\n", as in onnxruntime's source tree
#   lib/ keeps the identity of Microsoft's packages, so consumers can switch:
#     macOS  : libonnxruntime.<v>.dylib, + libonnxruntime.1.dylib and
#              libonnxruntime.dylib symlinks; install name @rpath/libonnxruntime.1.dylib
#     Linux  : libonnxruntime.so.<v>, + .so.1 and .so symlinks; SONAME libonnxruntime.so.1
#     Windows: onnxruntime.dll + its import library onnxruntime.lib (MSVC-built,
#              static CRT; a plain C ABI, so MinGW/clang consumers link it too)
#     wasm   : libonnxruntime.a
#
# macOS deployment target. Microsoft's own macOS packages are built for 14.0
# (MACOSX_DEPLOYMENT_TARGET in mac-cpu-packing-jobs.yml), which is what made the
# NuGet dylib refuse to load on anything older than score's 12.0. The sources
# support 12.0: the one C++20 library feature that needs 13.3 (std::chrono's
# operator<<, logging.cc) is guarded on __MAC_OS_X_VERSION_MIN_REQUIRED and falls
# back to date.h, and the CoreML EP's newer APIs are behind @available once
# ossia/onnxruntime's patch is in. So build for the SDK's own target.
ORT_MACOS_DEPLOY_TARGET="${ORT_MACOS_DEPLOY_TARGET:-${MACOS_VERSION:-12.0}}"
source "$(dirname "${BASH_SOURCE[0]}")/versions.sh"

_ort_src() {   # -- ensure the pinned onnxruntime source tree exists, set ORT_SRC_DIR
  # One tree per version+ref: the self-hosted runners keep their work dir, and a
  # tree left by an older pin would otherwise be built under the new one's name.
  local v="$ONNXRUNTIME_VERSION" ref="${ONNXRUNTIME_REF:-v$ONNXRUNTIME_VERSION}" dir
  dir="onnxruntime-$v"; [[ "$ref" == "v$v" ]] || dir="onnxruntime-$v-${ref//\//-}"
  [[ -d "$dir" ]] || git clone --quiet --depth 1 --recursive \
    --branch "$ref" https://github.com/ossia/onnxruntime "$dir"
  ORT_SRC_DIR="$PWD/$dir"
}

# build.py arguments shared by every desktop build.
#   CMAKE_POLICY_VERSION_MINIMUM: XNNPACK pulls psimd, whose
#   cmake_minimum_required(2.8) CMake 4 refuses outright.
_ORT_DESKTOP_ARGS=(
  --config Release --parallel ${ORT_JOBS:-} --skip_tests
  --build_shared_lib --enable_lto --no_telemetry
)
_ORT_DESKTOP_DEFINES=(
  onnxruntime_BUILD_UNIT_TESTS=OFF
  CMAKE_POLICY_VERSION_MINIMUM=3.5
)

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

_ort_headers() {   # src stage [ep...] -- public C/C++ API + enabled-EP factory headers
  local src="$1" stage="$2" ep; shift 2
  cp -a "$src/include/onnxruntime/core/session/." "$stage/include/"
  # cpu_provider_factory.h is in Microsoft's packages too; XNNPACK has no factory
  # header (it is appended by name through the generic provider API).
  for ep in cpu "$@"; do
    cp "$src/include/onnxruntime/core/providers/$ep/${ep}_provider_factory.h" "$stage/include/"
  done
}

# onnxruntime's license and the notices of everything it embeds travel with the
# binary: consumers register them for their about box / bundle (score-addon-onnx
# reads LICENSE and ThirdPartyNotices.txt from the archive root).
_ort_notices() {   # src stage
  local f
  for f in LICENSE ThirdPartyNotices.txt; do
    cp "$1/$f" "$2/"
  done
}

# Lay out the libs the way consumers expect: one real library and the
# soname / link-name symlinks to it. A plain `cp` of CMake's output would
# dereference its symlink chain into three full copies.
_ort_dylib_layout() {   # builddir stage version
  local b="$1" stage="$2" v="$3"
  [[ -f "$b/libonnxruntime.$v.dylib" ]] ||
    { echo "build-onnxruntime: no libonnxruntime.$v.dylib in $b" >&2; exit 1; }
  cp "$b/libonnxruntime.$v.dylib" "$stage/lib/"
  ln -sf "libonnxruntime.$v.dylib" "$stage/lib/libonnxruntime.1.dylib"
  ln -sf "libonnxruntime.$v.dylib" "$stage/lib/libonnxruntime.dylib"
}
_ort_so_layout() {   # builddir stage version
  local b="$1" stage="$2" v="$3"
  [[ -f "$b/libonnxruntime.so.$v" ]] ||
    { echo "build-onnxruntime: no libonnxruntime.so.$v in $b" >&2; exit 1; }
  cp "$b/libonnxruntime.so.$v" "$stage/lib/"
  ln -sf "libonnxruntime.so.$v" "$stage/lib/libonnxruntime.so.1"
  ln -sf libonnxruntime.so.1 "$stage/lib/libonnxruntime.so"
}

# The dylib must load on every macOS score supports: check what the linker wrote
# rather than trust that the deployment target reached every object (LTO, asm).
_ort_check_macos() {   # dylib arch
  local minos arch
  minos="$(otool -l "$1" | awk '/LC_BUILD_VERSION/{f=1} f&&$1=="minos"{print $2; exit}')"
  arch="$(lipo -archs "$1")"
  echo "build-onnxruntime: $(basename "$1") arch=$arch minos=$minos (wanted $2, $ORT_MACOS_DEPLOY_TARGET)"
  otool -L "$1"
  if [[ "$minos" != "$ORT_MACOS_DEPLOY_TARGET" || "$arch" != "$2" ]]; then
    echo "build-onnxruntime: $1 is $arch/minos $minos, not $2/$ORT_MACOS_DEPLOY_TARGET" >&2
    exit 1
  fi
}

# Report what the .so needs from the system: the highest GLIBC / GLIBCXX symbol
# versions bound the oldest distro it loads on. Built in the SDK's AlmaLinux 9
# image, like the rest of the Linux SDK, so it runs wherever score's AppImage runs.
_ort_check_linux() {   # so
  echo "build-onnxruntime: $(basename "$1")"
  objdump -p "$1" | grep -E 'SONAME|NEEDED'
  local tag
  for tag in GLIBC GLIBCXX CXXABI; do
    echo "  max $tag: $(objdump -T "$1" | grep -oE "\b${tag}_[0-9.]+" | sort -uV | tail -1)"
  done
  [[ "$(objdump -p "$1" | awk '$1=="SONAME"{print $2}')" == libonnxruntime.so.1 ]] ||
    { echo "build-onnxruntime: unexpected SONAME" >&2; exit 1; }
}

build_onnxruntime() {
  local plat="${EXTRA_PLATFORM:?set EXTRA_PLATFORM}"
  local arch="${CPU_ARCH:-${TARGET_ARCH:-$(uname -m)}}"
  local v="$ONNXRUNTIME_VERSION" stage tag out src b
  stage="$PWD/.ort-stage"; rm -rf "$stage"; mkdir -p "$stage/lib" "$stage/include"
  _ort_src; src="$ORT_SRC_DIR"

  case "$plat" in
    wasm)
      tag="wasm"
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
          --cmake_extra_defines onnxruntime_BUILD_UNIT_TESTS=OFF )
      cp "$src/build-wasm/Release/libonnxruntime_webassembly.a" "$stage/lib/libonnxruntime.a"
      _ort_headers "$src" "$stage"
      _ort_wasm_linktest "$stage"
      ;;

    macos)
      local osx_arch eps=(--use_coreml) hdrs=(coreml)
      case "$arch" in
        arm64|aarch64) osx_arch=arm64; tag=macos-arm64; eps+=(--use_xnnpack) ;;
        x86_64)        osx_arch=x86_64; tag=macos-x86_64 ;;
        *) echo "build-onnxruntime: unknown macOS arch '$arch'" >&2; exit 1 ;;
      esac
      b="build-mac-$osx_arch"
      # x86_64 is cross-built on the arm64 runners, as is the rest of the x86_64
      # SDK; the build tools it compiles (protoc) run under Rosetta.
      # CMAKE_IGNORE_PREFIX_PATH: as everywhere in the SDK (common.sh), keep
      # Homebrew out. onnxruntime's FetchContent deps try find_package first, and
      # a Homebrew protobuf (36.x) gets picked over the vendored one, whose protoc
      # then generates CoreML sources the 36.x headers reject.
      # Deployment target: build.py only turns --apple_deploy_target into
      # CMAKE_OSX_DEPLOYMENT_TARGET for --macos framework / iOS builds; for this
      # plain shared-lib build it only reaches vcpkg, so the dylib silently got
      # the host SDK's version (minos 26.0 on Xcode 26). Pass it to CMake and in
      # MACOSX_DEPLOYMENT_TARGET (what onnxruntime's own mac pipeline sets).
      # common.sh's CFLAGS/CXXFLAGS carry -ffast-math and their own
      # -mmacosx-version-min; drop them so neither changes onnxruntime's
      # numerics or its target. build.py sets every flag it needs.
      # Warnings stay errors here: that is what proves the CoreML availability
      # patch (-Werror=unguarded-availability-new at a 12.0 target).
      ( cd "$src"
        env -u CFLAGS -u CXXFLAGS -u LDFLAGS -u CFLAGS_NOARCH \
            MACOSX_DEPLOYMENT_TARGET="$ORT_MACOS_DEPLOY_TARGET" \
        python3 tools/ci_build/build.py "${_ORT_DESKTOP_ARGS[@]}" \
          --build_dir "$b" --cmake_generator Ninja "${eps[@]}" --osx_arch "$osx_arch" \
          --apple_deploy_target "$ORT_MACOS_DEPLOY_TARGET" \
          --cmake_extra_defines "${_ORT_DESKTOP_DEFINES[@]}" \
                                CMAKE_OSX_DEPLOYMENT_TARGET="$ORT_MACOS_DEPLOY_TARGET" \
                                "CMAKE_IGNORE_PREFIX_PATH=/opt/homebrew;/usr/local" )
      _ort_dylib_layout "$src/$b/Release" "$stage" "$v"
      _ort_headers "$src" "$stage" "${hdrs[@]}"
      _ort_check_macos "$stage/lib/libonnxruntime.$v.dylib" "$osx_arch"
      ;;

    linux)
      local eps=()
      case "$arch" in
        aarch64|arm64) tag=linux-aarch64; eps=(--use_xnnpack --enable_arm_neon_nchwc) ;;
        x86_64)        tag=linux-x86_64 ;;
        *) echo "build-onnxruntime: unknown Linux arch '$arch'" >&2; exit 1 ;;
      esac
      b="build-linux"
      # Runs inside the SDK's AlmaLinux 9 image (Linux/create-extra.sh), with
      # gcc-toolset-14: the toolchain onnxruntime supports on Linux, and its
      # libstdc++ keeps the .so's GLIBCXX at the system's (gcc 11) level.
      # common.release.sh's flags carry -march=x86-64-v3 / cortex tuning:
      # onnxruntime must run on any CPU and dispatches its kernels at runtime.
      # build.py needs Python >= 3.10 (`match`); the image's python3 is 3.9, so
      # create-extra.sh installs python3.12 and sets ORT_PYTHON.
      # --allow_running_as_root: the SDK container runs as root, like every
      # other Linux SDK build.
      ( cd "$src"
        env -u CFLAGS -u CXXFLAGS -u LDFLAGS CC=gcc CXX=g++ \
        "${ORT_PYTHON:-python3}" tools/ci_build/build.py "${_ORT_DESKTOP_ARGS[@]}" \
          --build_dir "$b" --cmake_generator Ninja --compile_no_warning_as_error \
          --allow_running_as_root \
          "${eps[@]}" --cmake_extra_defines "${_ORT_DESKTOP_DEFINES[@]}" )
      _ort_so_layout "$src/$b/Release" "$stage" "$v"
      _ort_headers "$src" "$stage"
      _ort_check_linux "$stage/lib/libonnxruntime.so.$v"
      ;;

    windows)
      local eps=()
      case "$arch" in
        # No XNNPACK: its fp16 microkernels include <arm_fp16.h>, which MSVC
        # does not have. MLAS + KleidiAI still cover arm64.
        arm64|aarch64|ARM64) tag=windows-arm64 ;;
        x86_64|AMD64)        tag=windows-x86_64 ;;
        *) echo "build-onnxruntime: unknown Windows arch '$arch'" >&2; exit 1 ;;
      esac
      # MSVC, onnxruntime's supported Windows toolchain (MSVC/onnxruntime.sh). The
      # host arch picks the target: build.py passes -A x64 or -A ARM64 from the
      # Python it runs under, so it must be a native one.
      # Static CRT: onnxruntime.dll then imports only system DLLs, and score
      # (MinGW) does not ship the VC++ redistributable.
      # Short build dir: MSBuild paths through _deps/ otherwise pass MAX_PATH.
      b="${ORT_WIN_BUILD_DIR:-C:/ort-b}/$tag"
      # Whichever Visual Studio the runner has: windows-2022 ships VS 2022 (17),
      # windows-11-arm a newer one and no 2022 instance.
      local vs gen
      vs="$("/c/Program Files (x86)/Microsoft Visual Studio/Installer/vswhere.exe" \
              -latest -products '*' -property installationVersion | tr -d '\r')"
      case "${vs%%.*}" in
        17) gen="Visual Studio 17 2022" ;;
        18) gen="Visual Studio 18 2026" ;;
        *) echo "build-onnxruntime: unsupported Visual Studio '$vs'" >&2; exit 1 ;;
      esac
      echo "build-onnxruntime: Visual Studio $vs -> $gen"
      ( cd "$src"
        python tools/ci_build/build.py "${_ORT_DESKTOP_ARGS[@]}" \
          --build_dir "$b" --cmake_generator "$gen" \
          --enable_msvc_static_runtime --compile_no_warning_as_error \
          "${eps[@]}" --cmake_extra_defines "${_ORT_DESKTOP_DEFINES[@]}" )
      cp "$b/Release/Release/onnxruntime.dll" "$b/Release/Release/onnxruntime.lib" "$stage/lib/"
      _ort_headers "$src" "$stage"
      ;;

    *) echo "build-onnxruntime: unknown EXTRA_PLATFORM='$plat'" >&2; exit 1 ;;
  esac
  _ort_notices "$src" "$stage"
  printf '%s\n' "$v" > "$stage/VERSION_NUMBER"

  # Versioned, so a consumer can pin the onnxruntime it wants rather than whatever
  # the release happens to carry.
  out="$SDK_ROOT/onnxruntime-$v-$tag.tar.xz"
  ( cd "$stage" && XZ_OPT='-T0 -9' tar caf "$out" . )
  rm -rf "$stage"
  echo "build-onnxruntime: produced $out"
}
