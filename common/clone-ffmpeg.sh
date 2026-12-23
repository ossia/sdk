#!/bin/bash

source ../common/versions.sh

FFMPEG_SRC="ffmpeg-$FFMPEG_VERSION"
# Marker inside the tree, not just "does the directory exist". Fetch and patch
# used to sit behind one directory test, so anything that interrupted the script
# between the two (a missing `patch`, a killed job) left an EXTRACTED BUT
# UNPATCHED tree that every later run then skipped -- and the failure surfaced
# far away as "Unknown option --enable-sand". The runners keep their work dir
# between runs, so that state was permanent.
FFMPEG_READY="$FFMPEG_SRC/.ossia-prepared"

if [[ ! -d "$FFMPEG_SRC" ]]; then
  # The ossia release is the primary source because the ffmpeg webserver is too
  # unreliable to gate CI on. It only carries the versions we have already
  # mirrored, so fall back to upstream (github first, ffmpeg.org last) -- that
  # keeps a version bump from being blocked on someone uploading the tarball.
  # Mirror the new tarball to the release afterwards to get the fast path back.
  fetch_ffmpeg() {
    curl -fksSLOJ "https://github.com/ossia/sdk/releases/download/sdk36/ffmpeg-$FFMPEG_VERSION.tar.bz2" \
      && tar xjf "ffmpeg-$FFMPEG_VERSION.tar.bz2" && return 0
    echo "clone-ffmpeg: not on the ossia mirror, falling back upstream" >&2
    curl -fksSL -o "ffmpeg-$FFMPEG_VERSION.tar.gz" \
      "https://github.com/FFmpeg/FFmpeg/archive/refs/tags/n$FFMPEG_VERSION.tar.gz" \
      && mkdir -p "$FFMPEG_SRC" \
      && tar xzf "ffmpeg-$FFMPEG_VERSION.tar.gz" -C "$FFMPEG_SRC" --strip-components=1 \
      && return 0
    curl -fksSLOJ "https://ffmpeg.org/releases/ffmpeg-$FFMPEG_VERSION.tar.bz2" \
      && tar xjf "ffmpeg-$FFMPEG_VERSION.tar.bz2"
  }
  fetch_ffmpeg || { echo "clone-ffmpeg: every source failed for $FFMPEG_SRC" >&2; exit 1; }
  # GitHub tag archives lack the FF_VERSION file included in release tarballs.
  if [[ ! -f "$FFMPEG_SRC/FF_VERSION" ]]; then
    echo "$FFMPEG_VERSION" > "$FFMPEG_SRC/FF_VERSION"
  fi
fi

if [[ ! -f "$FFMPEG_READY" ]]; then
  case "$OSTYPE" in
    darwin*)
      echo "Mac OS"
      # Without camera access, opening an avfoundation device otherwise never returns
      patch -F 0 -p1 -d "$FFMPEG_SRC" < ../common/patches/ffmpeg/0002-avfoundation-interruptible-first-frame.patch || exit 1
      # Unplugging a camera otherwise leaves a reader blocked in av_read_frame
      patch -F 0 -p1 -d "$FFMPEG_SRC" < ../common/patches/ffmpeg/0003-avfoundation-interruptible-read.patch || exit 1
    ;;
    win*)     echo "Windows" ;;
    msys*)    echo "MSYS / MinGW / Git Bash" ;;
    cygwin*)  echo "Cygwin" ;;
    *)
      echo "Linux or BSD"
      # `patch` is preinstalled nearly everywhere; yum only exists on the
      # almalinux build image. Do not make the whole Linux branch depend on a
      # RedHat package manager -- that makes these scripts unrunnable on any
      # other distro (caught on an Arch aarch64 box: "yum: command not found").
      if ! command -v patch >/dev/null 2>&1; then
        command -v yum >/dev/null 2>&1 && yum -y install patch
      fi
      patch -F 0 -p1 -d "$FFMPEG_SRC" < ../common/patches/ffmpeg/0001-rpi.patch || exit 1
    ;;
  esac
  # Only now is the tree usable. Written after the patch so an interrupted run
  # is retried rather than silently accepted.
  touch "$FFMPEG_READY"
fi

# Vulkan-Headers 1.4.370 dropped the portability subset name. Backport
# FFmpeg 8538c65284 for Linux and Windows, including already-prepared 9.1
# trees. Skip the patch once the source no longer uses the removed macro.
if [[ "$OSTYPE" != darwin* ]] &&
   grep -q 'VK_KHR_PORTABILITY_SUBSET_EXTENSION_NAME' "$FFMPEG_SRC/libavutil/hwcontext_vulkan.c"; then
  # MSYS has git but not necessarily patch. git apply resolves paths from
  # the repository root on Windows, but the Linux container has no .git.
  git apply --directory="$(git rev-parse --show-prefix 2>/dev/null || true)$FFMPEG_SRC" \
    < ../common/patches/ffmpeg/0004-vulkan-portability-subset.patch || exit 1
fi

# An HLS server that goes away otherwise aborts the program that reads from it.
# Backport of FFmpeg d7c5c6b82d, including for already-prepared 9.1 trees.
if grep -q 'av_assert0(v->input);' "$FFMPEG_SRC/libavformat/hls.c"; then
  git apply --directory="$(git rev-parse --show-prefix 2>/dev/null || true)$FFMPEG_SRC" \
    < ../common/patches/ffmpeg/0005-hls-reopen-after-failed-segment.patch || exit 1
fi
