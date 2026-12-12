#!/bin/bash -eux
# `extra` stage for Windows: onnxruntime built with MSVC, its supported Windows
# toolchain (see common/build-onnxruntime.sh). Not MSYS/: nothing here uses the
# MinGW SDK, and onnxruntime's C API is a plain C ABI that score's MinGW/clang
# build links against all the same. Run from Git Bash with a native Python on
# PATH and TARGET_ARCH=x86_64|arm64.
export SDK_ROOT=$PWD
source ../common/build-onnxruntime.sh
EXTRA_PLATFORM=windows build_onnxruntime
