#!/bin/bash -eux
# `extra` stage for Linux: per-addon prebuilt deps (onnxruntime) shipped as their
# own release assets -- see common/build-onnxruntime.sh.
#
# Built in the same AlmaLinux 9 image as the SDK (Dockerfile.centos), so the
# result needs no newer glibc/libstdc++ than the rest of score's AppImage. It needs
# nothing from the core/media SDK, so unlike create-sdk.sh there is no
# /opt/ossia-sdk-$CPU_ARCH to mount, and this is a separate script: create-sdk.sh
# and build-all.sh are core-hash inputs (.github/actions/core-hash), and touching
# them would rebuild every Linux core.
#
# Output: ./onnxruntime-<version>-linux-$CPU_ARCH.tar.xz

docker build --pull --compress --force-rm -t ossia/score-sdk-base -f Dockerfile.centos .

image=/tmp/image-extra
rm -rf "$image"
mkdir -p "$image"
cp -rf * "$image/"
cp -rf ../common/* "$image/common/"

# No -it: must stay non-interactive so it works under CI.
# gcc-toolset-14 is what onnxruntime is built with (see build-onnxruntime.sh);
# common.release.sh is the SDK's release env (cmake.sh puts CMake 4 on PATH).
# No -u: scl_source reads unset variables.
# patch: onnxruntime's FetchContent deps apply their patches with it.
# python3.12: onnxruntime's build.py needs >= 3.10, the image's python3 is 3.9.
docker run --rm \
  -e CPU_ARCH="$CPU_ARCH" \
  -e CI="${CI:-}" \
  -e ORT_PYTHON=python3.12 \
  -v "$image/common:/common" \
  -v "$image:/image" \
  -w=/image \
  ossia/score-sdk-base \
  /bin/bash -exc '
    dnf -y install patch python3.12
    source scl_source enable gcc-toolset-14
    cp ./CentOS/common.release.sh ./common.sh
    ./cmake.sh
    ./onnxruntime.sh
  '

cp "$image"/onnxruntime-*-linux-*.tar.xz .
