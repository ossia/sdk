#!/bin/bash

source ../common/versions.sh

# Local patches applied on top of the pinned LLVM release (see common/patches/).
LLVM_PATCHES_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/patches" && pwd)"

if [[ ! -d llvm ]]; then
(
    # Shallow clones need the tag up front (-b); full clones keep the original
    # default-branch-then-checkout behaviour for local development.
    git clone $SDK_CLONE_DEPTH ${SDK_CLONE_DEPTH:+-b "$LLVM_VERSION"} https://github.com/llvm/llvm-project.git llvm
    cd llvm
    # `clone -b` already checked a shallow clone out. A second checkout races
    # git 2.55's clone-time background index maintenance on Windows ARM.
    if [[ -z "${SDK_CLONE_DEPTH:-}" ]]; then
        git checkout "$LLVM_VERSION"
    fi

    # On the windows-11-arm runners `git clone` has returned 0 while its
    # checkout was still writing files (seen at 29 %, 49 % and 89 %; the
    # progress went on after the next command started), and the patch or the
    # configure then failed on missing sources. Do not trust the clone's
    # status: a finished checkout leaves an index and no index.lock. Wait for
    # a checkout that still holds the lock, then redo whatever is missing.
    llvm_checkout_done() {
        [[ -f .git/index && ! -e .git/index.lock ]] \
          && [[ -z "$(git ls-files --deleted)" ]]
    }
    for attempt in 1 2 3; do
        llvm_checkout_done && break
        if [[ -e .git/index.lock ]]; then
            echo "llvm: waiting for the checkout to release .git/index.lock" >&2
        fi
        deadline=$((SECONDS + 1200))
        while [[ -e .git/index.lock ]] && (( SECONDS < deadline )); do
            sleep 5
        done
        llvm_checkout_done && break
        echo "llvm: checkout incomplete after clone, redoing it (attempt $attempt)" >&2
        rm -f .git/index.lock
        git reset -q --hard HEAD
    done
    llvm_checkout_done || { echo "llvm: checkout still incomplete" >&2; exit 1; }

    # Apply our LLVM patches (JITLink COFF fix for the score JIT, etc.).
    for p in "$LLVM_PATCHES_DIR"/*.patch; do
        [ -e "$p" ] || continue
        echo "Applying LLVM patch: $(basename "$p")"
        git apply -p1 "$p"
    done
)
fi