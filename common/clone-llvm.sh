#!/bin/bash

source ../common/versions.sh

# Local patches applied on top of the pinned LLVM release (see common/patches/).
LLVM_PATCHES_DIR="$(CDPATH='' cd -- "$(dirname "${BASH_SOURCE[0]}")/patches" && pwd)"

# The pinned, patched tree is prepared in a private directory and becomes llvm/
# only when it is complete, as in clone-commit.sh. An existing llvm/ (a
# developer's checkout, or an earlier run's) is used as it is: nothing here
# resets, patches or removes a tree it did not just create.
#
# On the windows-11-arm runners `git clone` has returned 0 with files missing
# from the checkout (the patch or the configure then failed; the clone's
# progress output stopped at 29 %, 49 % and 89 %). Why is not known, so the
# result is checked rather than the status trusted, and a failure prints what
# is needed to tell the causes apart. When git is gone and has left its
# index.lock, that clone cannot be finished: another one is made.
_llvm_clone() (
  # No `local`: the function is a subshell already, and bash 3.2 (macOS) runs
  # the EXIT trap after dropping a function's locals.
  status=0
  try=1
  tries=3
  private=$(mktemp -d "$PWD/llvm.XXXXXX") || exit 1
  trap 'rm -rf "$private"' EXIT

  _llvm_report() {
    echo "llvm: $1" >&2
    echo "  git: $(command -v git) ($(git --version)), clone exit status $status" >&2
    echo "  index: $(ls -l "$tmp/.git/index" 2>&1)" >&2
    echo "  index.lock: $([[ -e "$tmp/.git/index.lock" ]] && echo present || echo absent)" >&2
    if [[ -s "$trace" ]]; then
      # When the checkout ran and whether a process the clone started outlived it.
      echo "  git trace2 (GIT_TRACE2_PERF) of the clone:" >&2
      grep -E '[|] (start|child_start|child_exit|exit|atexit) |unpack_trees|do_write_index' "$trace" \
        | tail -n 60 | sed 's/^/    /' >&2 || true
    fi
  }

  # The checkout of HEAD is complete: the pinned commit, no index.lock, every
  # path of the commit in the index without skip-worktree, and the work tree
  # identical to it. Each git command must succeed: an unreadable index makes
  # ls-files print nothing and fail.
  _llvm_complete() {
    [[ ! -e "$tmp/.git/index.lock" ]] &&
      [[ "$(git -C "$tmp" rev-parse HEAD)" == "$want" ]] &&
      git -C "$tmp" ls-files -t | awk '$1 != "H" { bad = 1 } END { exit bad }' &&
      git -C "$tmp" -c core.fsmonitor=false diff --quiet HEAD --
  }

  # A git that still holds the index lock may still be writing: its lock is
  # never taken away. Wait until it is released, until nothing has been written
  # in the clone for three rounds of a minute, or for at most 20 minutes.
  _llvm_wait_for_lock() {
    deadline=$((SECONDS + 1200))
    idle=0
    while [[ -e "$tmp/.git/index.lock" ]]; do
      (( idle < 3 && SECONDS < deadline )) || return 1
      touch "$private/round"
      sleep 60
      if [[ -n "$(find "$tmp" -newer "$private/round" -print 2>/dev/null | head -n 1)" ]]; then
        idle=0
      else
        idle=$((idle + 1))
      fi
    done
  }

  while true; do
    tmp="$private/$try"
    trace="$tmp.trace2"
    # Shallow clones need the tag up front (-b); full clones keep the original
    # default-branch-then-checkout behaviour for local development.
    GIT_TRACE2_PERF="$trace" \
      git clone $SDK_CLONE_DEPTH ${SDK_CLONE_DEPTH:+-b "$LLVM_VERSION"} \
        https://github.com/llvm/llvm-project.git "$tmp" || status=$?
    if [[ $status != 0 ]]; then
      _llvm_report "git clone failed"
      exit 1
    fi

    [[ -e "$tmp/.git/index.lock" ]] || break
    _llvm_report "the clone returned while .git/index.lock exists; waiting for it"
    _llvm_wait_for_lock && break
    _llvm_report "clone $try of $tries left .git/index.lock behind"
    (( try < tries )) || exit 1
    # Room for the next one. What cannot be removed now goes at the exit.
    rm -rf "$tmp" || true
    try=$((try + 1))
  done

  # `clone -b` already checked a shallow clone out.
  if [[ -z "${SDK_CLONE_DEPTH:-}" ]]; then
    git -C "$tmp" checkout -q "$LLVM_VERSION" || exit 1
  fi
  want=$(git -C "$tmp" rev-parse --verify -q "$LLVM_VERSION^{commit}") || {
    _llvm_report "the clone has no $LLVM_VERSION"
    exit 1
  }

  if ! _llvm_complete; then
    # Only our own clone, which no git holds the lock of: a reset waits for
    # nothing and fails if another writer appears.
    _llvm_report "the checkout of $LLVM_VERSION is incomplete after the clone returned; checking it out again"
    git -C "$tmp" reset -q --hard "$want" || exit 1
    if ! _llvm_complete; then
      _llvm_report "the checkout of $LLVM_VERSION is still incomplete"
      exit 1
    fi
  fi

  # Apply our LLVM patches (JITLink COFF fix for the score JIT, etc.).
  for p in "$LLVM_PATCHES_DIR"/*.patch; do
    [ -e "$p" ] || continue
    echo "Applying LLVM patch: $(basename "$p")"
    git -C "$tmp" apply -p1 "$p" || exit 1
  done

  if [[ -e llvm ]]; then
    echo "llvm: llvm/ appeared while cloning; leaving it alone" >&2
    exit 1
  fi
  # Something that briefly holds a file open (an antivirus scanner on Windows)
  # makes the rename fail; it is retried.
  for attempt in 1 2 3 4 5 6; do
    mv "$tmp" "$PWD/llvm" && exit 0
    sleep 10
  done
  exit 1
)

if [[ ! -e llvm ]]; then
  _llvm_clone || return 1
fi
