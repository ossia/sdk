#!/bin/bash

source ../common/versions.sh

# A branch tip may already have advanced when CI runs. Fetch the pinned
# commit directly, including in shallow builds, without resetting local work.
sdk_clone_commit() (
  local dest=$1 repo=$2 sha=$3 tmp
  if [[ -d "$dest" ]]; then
    [[ $(git -C "$dest" rev-parse HEAD) == "$sha" ]] || {
      echo "$dest is not at $sha; move the checkout aside before rebuilding" >&2
      exit 1
    }
    exit 0
  fi
  tmp=$(mktemp -d "$dest.XXXXXX") || exit 1
  trap 'rm -rf "$tmp"' EXIT
  git init -q "$tmp" || exit 1
  git -C "$tmp" remote add origin "https://github.com/$repo" || exit 1
  git -C "$tmp" fetch $SDK_CLONE_DEPTH origin "$sha" || exit 1
  git -C "$tmp" checkout -q --detach "$sha" || exit 1
  if [[ -f "$tmp/.gitmodules" ]]; then
    git -C "$tmp" submodule update --init --recursive -j12 $SDK_CLONE_DEPTH || exit 1
  fi
  mv "$tmp" "$dest"
)
