#!/bin/bash

source ./common.sh clang
source ../common/clone-portaudio.sh

# PortAudio's FindASIO extracts the ZIP named by ASIO_SDK_ZIP_PATH, and only
# downloads the latest ASIO SDK when it has none. ASIO SDK 2.3.5 changed its
# API from long to ASIOInt32 and its headers include each other from the SDK
# root, neither of which pa_asio.cpp builds with, so stay on 2.3.3.
ASIO_SDK_ZIP=$PWD/portaudio-build/asiosdk_2.3.3_2019-06-14.zip
ASIO_SDK_SHA256=bc425d9b98701af74b43639798566c48bc005af7328a2251cff722c1885076b2
mkdir -p portaudio-build
if [[ ! -f "$ASIO_SDK_ZIP" ]]; then
  curl -fsSL --retry 3 -o "$ASIO_SDK_ZIP" \
    https://download.steinberg.net/sdk_downloads/asiosdk_2.3.3_2019-06-14.zip || exit 1
fi
echo "$ASIO_SDK_SHA256  $ASIO_SDK_ZIP" | sha256sum -c - || exit 1

cmake -S portaudio -B portaudio-build \
  "${CMAKE_COMMON_FLAGS[@]}" \
 -DPA_USE_ASIO=ON \
 -DPA_USE_JACK=OFF \
 -DPA_DLL_LINK_WITH_STATIC_RUNTIME=Off \
 -DASIO_SDK_ZIP_PATH="$(cygpath -m "$ASIO_SDK_ZIP")" \
 -DCMAKE_INSTALL_PREFIX=$INSTALL_PREFIX_CMAKE/portaudio

cmake --build portaudio-build
cmake --build portaudio-build --target install/strip
