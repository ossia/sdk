# renovate: datasource=github-tags depName=libsdl-org/SDL
export SDL_VERSION=2.32.10
# renovate: datasource=github-tags depName=FFmpeg/FFmpeg
export FFMPEG_VERSION=9.1

# ---------------------------------------------------------------------------
# ffmpeg media dependencies (common/build-media-deps.sh).
#
# Installed into the platform's shared dep prefix with .pc files, NOT into
# ffmpeg's own prefix: a later gstreamer build needs the same codecs and the
# same hardware-acceleration headers, and should find them by pointing
# PKG_CONFIG_PATH at the one place they live.
#
# Both hwaccel entries are HEADERS ONLY. ffmpeg dlopen()s libcuda / libnvcuvid /
# libnvidia-encode / libvulkan at runtime, so enabling them adds no link-time or
# runtime dependency -- `ldd` on the result is unchanged. That is what makes
# hardware decoding safe to turn on in binaries that must run everywhere.
export NVCODEC_VERSION=n13.0.19.1          # ffmpeg 9 needs ffnvcodec >= 12.1.14.0
# renovate: datasource=github-tags depName=KhronosGroup/Vulkan-Headers
export VULKAN_HEADERS_VERSION=vulkan-sdk-1.4.370.0   # ffmpeg 9 needs vulkan >= 1.3.277
# GPU filter stage (common/build-media-deps-gpu.sh; Linux + MSYS only, macOS has
# no Vulkan). glslang is pinned to the same Vulkan SDK release as the headers:
# ffmpeg 9 compiles its Vulkan filter shaders with the `glslang` BINARY at build
# time (no runtime dependency), and libplacebo links the static glslang
# libraries. libplacebo: ffmpeg 9 requires >= 7.351.0.
# renovate: datasource=github-tags depName=KhronosGroup/glslang
export GLSLANG_VERSION=vulkan-sdk-1.4.370.0
# renovate: datasource=github-tags depName=haasn/libplacebo
export LIBPLACEBO_VERSION=v7.387.0
# meson for libplacebo only. Separate from MESON_VERSION, which pipewire pins
# in the core stage; this one runs from its tarball and is never installed.
# 1.11 is the last release that runs on the Python 3.9 of the Linux build
# image (1.12 requires 3.10; libplacebo itself only needs >= 0.63).
# renovate: datasource=github-tags depName=meson-gpu packageName=mesonbuild/meson
export MESON_GPU_VERSION=1.11.2
# AMD AMF headers. ffmpeg 9 requires AMF_FULL_VERSION >= 1.5.2.0.
# renovate: datasource=github-tags depName=GPUOpen-LibrariesAndSDKs/AMF
export AMF_VERSION=v1.5.3
# renovate: datasource=github-tags depName=videolan/dav1d
export DAV1D_VERSION=1.5.5
# x264 publishes no tags; this is refs/heads/stable.
# renovate: datasource=git-refs depName=x264 branch=stable packageName=https://code.videolan.org/videolan/x264.git
export X264_VERSION=b35605ace3ddf7c1a5d67a2eb553f034aef41d55
# renovate: datasource=git-tags depName=x265 packageName=https://bitbucket.org/multicoreware/x265_git.git
export X265_VERSION=4.2
# renovate: datasource=github-tags depName=xiph/opus
export OPUS_VERSION=v1.6.1
# renovate: datasource=github-tags depName=Haivision/srt
export SRT_VERSION=v1.5.7
# Compression libraries installed by the Linux and Windows core stages.
# macOS builds the same Snappy release in its media stage.
# renovate: datasource=github-tags depName=zlib-ng/zlib-ng
export ZLIB_NG_VERSION=2.3.3
# renovate: datasource=git-tags depName=bzip2 packageName=https://sourceware.org/git/bzip2.git
export BZIP2_VERSION=bzip2-1.0.8
# renovate: datasource=github-tags depName=meta/zstd
export ZSTD_VERSION=v1.6.0
# renovate: datasource=github-tags depName=google/brotli
export BROTLI_VERSION=v1.2.1
# renovate: datasource=github-tags depName=tukaani-project/xz
export XZ_VERSION=v5.8.5
# renovate: datasource=github-tags depName=google/snappy
export SNAPPY_VERSION=1.3.1
# VP8/VP9 software encoding -- the webm muxer has no usable software video
# encoder without it (see common/build-media-deps.sh).
# renovate: datasource=github-tags depName=webmproject/libvpx
export VPX_VERSION=v1.17.0
# Also what qtimageformats' webp plugin wants; see the note in
# common/build-media-deps.sh about -system-webp vs Qt's bundled copy.
# renovate: datasource=github-tags depName=webmproject/libwebp
export WEBP_VERSION=v1.6.0
# libjpeg. Two consumers, and they have to agree on ONE copy:
#  - Qt bundles a libjpeg unless configured -system-libjpeg (common/qtfeatures),
#    exactly like the libwebp situation above.
#  - ffmpeg's --enable-libv4l2 on aarch64 Linux: libv4l2.pc's Libs.private is
#    "-lv4l2 -lpthread -lv4lconvert -lrt -lm -ljpeg", and with
#    --pkg-config-flags=--static (which our own static .pc files require) that
#    -ljpeg has to resolve against something. Against the build image's libjpeg
#    it would be a host leak; against ours it is just another SDK library.
# Building it ourselves is what lets both point at the same archive.
# renovate: datasource=github-tags depName=libjpeg-turbo/libjpeg-turbo
export LIBJPEGTURBO_VERSION=3.2.1
# MP3 encoding: ffmpeg ships no native MP3 encoder at all. SourceForge is lame's
# only home, so the tarball is mirrored on the ossia sdk36 release
# (sha256 ddfe36cab873794038ae2c1210557ad34857a4b6bdc515785d1da9e175b1da1e).
# renovate: datasource=custom.lame depName=lame
export LAME_VERSION=3.100
# ffmpeg's dash and imf demuxers are gated on libxml2.
# renovate: datasource=github-tags depName=GNOME/libxml2
export LIBXML2_VERSION=v2.15.4
# ossia/SVT-JPEG-XS branch ossia-arm64 = upstream main @ 8056642 (0.10.0, the
# minimum ffmpeg 9 accepts; their newest TAG is only v0.9.0) plus one commit
# making the build work off x86. Upstream unconditionally does
# enable_language(ASM_NASM) + add_definitions(-DARCH_X86_64=1), so aarch64 could
# not configure at all -- which would have cost us JPEG XS on Apple Silicon,
# Linux aarch64 and Windows ARM. Verified: x86 unit tests still 11997/11997, and
# the aarch64 C-only build is bit-exact with the x86 SIMD build. The branch also
# turns upstream's unconditional -flto off: with it every archive member is LLVM
# bitcode, which ld can only consume from a link targeting that exact arch, so
# the library could not be linked into a fat (x86_64 + x86_64h) macOS binary,
# and lets -DSVT_JPEGXS_ARCH_X86 override the arch auto-detection, which is what
# makes a cross build to x86_64 from an arm64 host possible at all.
export SVTJPEGXS_VERSION=9cbff356bc6de08462cbf4a6b916b940cedfca53
# emsdk pin for the WASM SDK. Must match Qt's QT_EMCC_RECOMMENDED_VERSION for
# $QT_VERSION (qtbase/cmake/QtPublicWasmToolchainHelpers.cmake); still 5.0.5 on
# the 6.12 branch. Re-check this when moving QT_VERSION.
export EMSDK_VERSION=5.0.5
# renovate: datasource=github-tags depName=FFTW/fftw3
export FFTW_VERSION=3.3.11
# Track the branches previously cloned at HEAD, but build exact commits.
# renovate: datasource=git-refs depName=jackaudio/jack2 branch=develop
export JACK_VERSION=17959465a722225a36a8b612aed26764036f258e
# renovate: datasource=git-refs depName=portaudio/portaudio branch=master
export PORTAUDIO_VERSION=628552cae0e9fefc3d035cc86ad93fa7574928cf
# ossia/lv2kit: lv2/lv2kit with ossia/lilv, whose plug-in path strings come
# from the C library's malloc (score may link its own allocator).
# renovate: datasource=git-refs depName=ossia/lv2kit branch=ossia-2026-12
export LV2KIT_VERSION=d1b0de2e280e327558aef67d89978a8b9242b8e0
# Faust does tag releases (2.85.9 is the latest) but the SDK tracks master-dev:
# the stable tags lag it by a month or so, and the fixes in FAUST_PRS are written
# against master-dev. Full SHA, because a shallow clone can only fetch a commit
# by its full name.
export FAUST_VERSION=2e20dde10938821e68395f5e25e8414c6767f13e
# Unmerged fixes we carry, as grame-cncm/faust pull request numbers.
#  1281: std::less<CTree*> was specialized to order trees by serial(). libc++
#        rewrites std::less<T> to std::less<> on the container insert path, so
#        std::set<Tree>/std::map<Tree, T> end up built in address order and
#        queried in serial order; lookups then miss entries that are present and
#        the compiler recurses until its stack is gone. Intermittent, and it hit
#        223 of the 296 faust examples on libc++ (macOS, MSYS/CLANG64, WASM).
export FAUST_PRS="1281"
# renovate: datasource=github-tags depName=mstorsjo/llvm-mingw
export LLVM_MINGW_VERSION=20261215
# renovate: datasource=github-tags depName=llvm/llvm-project
export LLVM_VERSION=llvmorg-23.1.8
# renovate: datasource=github-tags depName=openssl/openssl
export OPENSSL_VERSION=4.1.1
# qt5.git super-repo commit, not a tag: use the current 6.12 branch tip.
# A full SHA rather than a branch name keeps the build reproducible; github.com
# and code.qt.io both allow fetching one directly into a shallow clone, which
# is what clone-qt.sh and WASM/qt-deps.sh rely on.
# To bump: take the current tip of https://github.com/qt/qt5 refs/heads/6.12.
# renovate: datasource=git-refs depName=qt/qt5 branch=6.12
export QT_VERSION=d9818c95ceb3ba4178ca390b3be44518d61ce91a
# qtbase and qtshadertools are checked out at their own 6.12 branch tips on top
# of that, ahead of the pointers the super-repo carries; see clone-qt.sh. Move
# all three together: the qtbase RHI picks pair with the qtshadertools patches.
# renovate: datasource=git-refs depName=qt/qtbase branch=6.12
export QTBASE_VERSION=2596c62657d70ab7d0874623a57586414e7515a2
# renovate: datasource=git-refs depName=qt/qtshadertools branch=6.12
export QTSHADERTOOLS_VERSION=193253e5990f070aaddf46ad8127be0292d7311e
# renovate: datasource=github-tags depName=Kitware/CMake
export CMAKE_VERSION=4.5.1
export CMAKE_VERSION_SHORT=${CMAKE_VERSION%.*}
# renovate: datasource=github-tags depName=ninja-build/ninja
export NINJA_VERSION=1.13.1
# renovate: datasource=git-refs depName=skeeto/u-config branch=master
export UCONFIG_VERSION=7af1973d0ab81c50e5588002fcb99a9b3e8d047d
# renovate: datasource=github-tags depName=python/cpython
export PYTHON_VERSION=3.13.18
# renovate: datasource=github-tags depName=meson-legacy packageName=mesonbuild/meson
export MESON_VERSION=0.61.1
# renovate: datasource=github-tags depName=PipeWire/pipewire
export PIPEWIRE_VERSION=1.6.12
export FREETYPE_VERSION=2.15.0
# renovate: datasource=github-tags depName=harfbuzz/harfbuzz
export HARFBUZZ_VERSION=15.2.0
# Linux core stage: a static fontconfig (+ expat, its XML parser) for Qt, which
# reads the host's /etc/fonts at runtime. fontconfig 2.18 needs meson >= 1.11,
# the last release that runs on the build image's Python 3.9.
# renovate: datasource=git-tags depName=fontconfig packageName=https://gitlab.freedesktop.org/fontconfig/fontconfig.git
export FONTCONFIG_VERSION=2.18.4
# renovate: datasource=github-tags depName=meson-fontconfig packageName=mesonbuild/meson
export FONTCONFIG_MESON_VERSION=1.11.2
export EXPAT_VERSION=2.11.0
# `extra` stage: prebuilt extension dependencies (see common/build-*.sh)
# onnxruntime: one version for every platform, wasm included, built from source
# (common/build-onnxruntime.sh). Every plugin that needs onnxruntime
# (score-addon-onnx, sherpa-plugins, ...) fetches the same
# onnxruntime-<version>-<tag>.tar.xz, so they move together with this pin.
export ONNXRUNTIME_VERSION=1.32.0
# ossia/onnxruntime ref to build: upstream v1.32.0 + our patches (CoreML
# availability guards so the EP builds for macOS 12, ossia/onnxruntime#3).
# TODO before merging: switch to the v1.32.0-ossia1 tag once ossia/onnxruntime#3
# is merged into ossia/v1.32.0 and tagged. Points at the PR branch meanwhile.
export ONNXRUNTIME_REF=fix/coreml-availability-v1.32.0

# git 2.55 runs maintenance (gc / commit-graph) in the background after clone and
# fetch. On our many shallow clones it races the very next git command in the
# script -- two ways seen in CI, both on git-2.55 runners (macOS + Windows; the
# Linux container's git 2.54 is immune):
#   fatal: shallow file has changed since we read it        (during the Qt picks)
#   fatal: Unable to create '.../.git/index.lock': File exists   (during the llvm clone)
# Turn the background writers off globally, once, before any clone runs. This is
# sourced by every clone script (and each platform common.sh) ahead of its first
# git call, so it covers llvm/freetype/qt/... not just the Qt picks. Idempotent;
# skipped where git is absent. Not folded into the core hash (only the version
# pins above are), so this does not rotate the already-built cores.
if command -v git >/dev/null 2>&1; then
  git config --global gc.auto 0 || true
  git config --global maintenance.auto false || true
  git config --global fetch.writeCommitGraph false || true
fi

# In CI, clone shallow to cut clone time/bandwidth (LLVM and Qt history is huge).
# Local dev keeps full history. GitHub Actions exports CI=true on every runner;
# Linux/create-sdk.sh forwards CI into the build container.
if [[ -n "${CI:-}" ]]; then
  # No runner can answer a Git credential prompt (including inside Docker).
  export GIT_TERMINAL_PROMPT=0
  export SDK_CLONE_DEPTH="--depth 1"
  export SDK_SHALLOW_SUBMODULES="--shallow-submodules"
  # cherry-pick needs the change commit AND its parent, hence depth 2
  export SDK_FETCH_DEPTH="--depth 2"
else
  export SDK_CLONE_DEPTH=""
  export SDK_SHALLOW_SUBMODULES=""
  export SDK_FETCH_DEPTH=""
fi
