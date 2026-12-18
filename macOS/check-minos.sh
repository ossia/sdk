#!/bin/bash
# Fails when an object in a static archive of the SDK requires a newer macOS
# than $MACOS_VERSION, the deployment target score links for.
#
# ld only warns about such an object ("was built for newer macOS version"),
# and the warning scrolls by in score's CI. The code then still runs on the
# build machine but may use APIs or instructions that older systems lack. Seen
# with the aarch64 assembly of x264 and x265, which is compiled without the
# deployment target and so took the runner's SDK version.
#
# Usage: check-minos.sh <dir> [<dir>...] (MACOS_VERSION from common.sh)
set -euo pipefail

: "${MACOS_VERSION:?source common.sh first}"

status=0
while IFS= read -r -d "" archive; do
  # otool reads archives and fat files directly and names each member as
  # "archive(member):" or "archive(member) (architecture x):".
  bad=$({ otool -l "$archive" 2>/dev/null || true; } | awk -v target="$MACOS_VERSION" '
    function newer(a, b,   x, y, i, n) {
      n = split(a, x, "."); split(b, y, ".")
      for (i = 1; i <= 3; i++) {
        if ((x[i] + 0) > (y[i] + 0)) return 1
        if ((x[i] + 0) < (y[i] + 0)) return 0
      }
      return 0
    }
    /^[^ \t].*:$/ { member = $0; platform = ""; next }
    $1 == "cmd" { cmd = $2; next }
    cmd == "LC_BUILD_VERSION" && $1 == "platform" { platform = $2; next }
    # platform 1 is macOS; iOS or simulator objects have their own minimums.
    cmd == "LC_BUILD_VERSION" && $1 == "minos" && platform == "1" && newer($2, target) {
      print "  " member " minos " $2
    }
    cmd == "LC_VERSION_MIN_MACOSX" && $1 == "version" && newer($2, target) {
      print "  " member " version " $2
    }
  ')
  if [[ -n "$bad" ]]; then
    echo "check-minos: $archive has objects for macOS newer than $MACOS_VERSION:"
    echo "$bad"
    status=1
  fi
done < <(find -L "$@" -name "*.a" -type f -print0)

exit $status
