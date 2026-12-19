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
# Every slice of a fat archive is checked, and every member must be a Mach-O
# object of that slice's architecture: a member otool cannot read (LLVM
# bitcode from -flto, anything else) is reported, not skipped. An object
# without LC_BUILD_VERSION or LC_VERSION_MIN_* (NASM and yasm write none)
# imposes no minimum and passes; the summary counts them. Failing to run
# otool or to list a directory is an error too.
#
# Symbolic links below the given paths are not followed: gtar stores them as
# links, and what they point to is not in the package. A given path that is a
# link is followed.
#
# Usage: check-minos.sh <path> [<path>...] (MACOS_VERSION from common.sh)
set -euo pipefail

: "${MACOS_VERSION:?source common.sh first}"
if [[ $# -eq 0 ]]; then
  echo "usage: check-minos.sh <path> [<path>...]" >&2
  exit 2
fi
for t in otool lipo ar; do
  command -v "$t" >/dev/null || { echo "check-minos: $t not found" >&2; exit 2; }
done

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

for p in "$@"; do
  if [[ ! -e "$p" && ! -L "$p" ]]; then
    echo "check-minos: $p does not exist" >&2
    exit 2
  fi
done
if ! find -H "$@" -name "*.a" -type f -print0 > "$tmp/archives"; then
  echo "check-minos: could not list every directory of $*" >&2
  exit 2
fi

# Members of a thin archive, without the symbol table.
members_of() {
  ar t "$1" | grep -v '^__\.SYMDEF' | LC_ALL=C sort
}

# "bitcode" or "not Mach-O" for a member otool printed nothing for.
kind_of() {  # thin-archive member
  local magic
  magic=$(ar p "$1" "$2" 2>/dev/null | head -c 4 | od -An -tx1 | tr -d ' \n')
  case "$magic" in
    4243c0de|dec0170b) echo "LLVM bitcode (-flto)" ;;
    *) echo "not a Mach-O object (magic $magic)" ;;
  esac
}

status=0
count=0
noversion=0
while IFS= read -r -d "" archive; do
  count=$((count + 1))
  if ! otool -arch all -hl "$archive" > "$tmp/lc" 2> "$tmp/err"; then
    echo "check-minos: otool failed on $archive:"
    sed 's/^/  /' "$tmp/err"
    status=1
    continue
  fi
  if ! archs=$(lipo -archs "$archive" 2> "$tmp/err"); then
    echo "check-minos: lipo failed on $archive:"
    sed 's/^/  /' "$tmp/err"
    status=1
    continue
  fi
  nslices=$(echo "$archs" | wc -w | tr -d ' ')

  # otool names each member "archive(member):", or
  # "archive(member) (architecture x):" for a fat file. One line per member:
  #   <arch> <state> <member>, state = ok | none | minos=<v> | version=<v>
  #   | cputype=<n> (not the slice's architecture)
  awk -v target="$MACOS_VERSION" -v archive="$archive" -v single="$archs" -v nslices="$nslices" '
    function newer(a, b,   x, y, i) {
      split(a, x, "."); split(b, y, ".")
      for (i = 1; i <= 3; i++) {
        if ((x[i] + 0) > (y[i] + 0)) return 1
        if ((x[i] + 0) < (y[i] + 0)) return 0
      }
      return 0
    }
    function flush() {
      if (member != "") {
        if (bad == "" && (arch in cpu) && cputype != cpu[arch]) bad = "cputype=" cputype
        print arch, (bad != "" ? bad : (seen ? "ok" : "none")), member
      }
      member = ""
    }
    BEGIN {
      cpu["x86_64"] = cpu["x86_64h"] = 16777223
      cpu["arm64"] = cpu["arm64e"] = 16777228
    }
    /^[^ \t].*:$/ && index($0, archive "(") == 1 {
      flush()
      h = substr($0, 1, length($0) - 1)
      arch = (nslices == 1 ? single : "?")
      if (match(h, / \(architecture [^)]*\)$/)) {
        arch = substr(h, RSTART + 15, RLENGTH - 16)
        h = substr(h, 1, RSTART - 1)
      }
      member = substr(h, length(archive) + 2, length(h) - length(archive) - 2)
      seen = 0; bad = ""; platform = ""; cmd = ""; cputype = ""; hdr = 0
      next
    }
    $1 == "magic" && $2 == "cputype" { hdr = 1; next }
    hdr { cputype = $2; hdr = 0; next }
    $1 == "cmd" { cmd = $2; next }
    cmd == "LC_BUILD_VERSION" && $1 == "platform" { platform = $2; next }
    # platform 1 is macOS; iOS or simulator objects have their own minimums.
    cmd == "LC_BUILD_VERSION" && $1 == "minos" {
      if (platform == "1") { seen = 1; if (newer($2, target)) bad = "minos=" $2 }
      else if (platform != "") seen = 1
      next
    }
    cmd ~ /^LC_VERSION_MIN_/ && $1 == "version" {
      seen = 1
      if (cmd == "LC_VERSION_MIN_MACOSX" && newer($2, target)) bad = "version=" $2
      next
    }
    END { flush() }
  ' "$tmp/lc" > "$tmp/seen"

  report=""
  noversion=$((noversion + $(awk '$2 == "none"' "$tmp/seen" | wc -l)))
  for a in $archs; do
    if [[ "$nslices" == 1 ]]; then
      cp "$archive" "$tmp/thin.a"
    elif ! lipo -thin "$a" -output "$tmp/thin.a" "$archive" 2> "$tmp/err"; then
      report+="  ($a) lipo -thin failed: $(cat "$tmp/err")"$'\n'
      continue
    fi
    members_of "$tmp/thin.a" > "$tmp/all"
    awk -v a="$a" '$1 == a { $1 = ""; $2 = ""; sub(/^  /, ""); print }' "$tmp/seen" | LC_ALL=C sort > "$tmp/read"
    while IFS= read -r m; do
      report+="  $m ($a): $(kind_of "$tmp/thin.a" "$m"), minimum macOS unknown"$'\n'
    done < <(LC_ALL=C comm -23 "$tmp/all" "$tmp/read")
  done
  while read -r a state m; do
    case "$state" in
      ok|none) ;;
      cputype=*) report+="  $m ($a): Mach-O object for cputype ${state#cputype=}, not $a"$'\n' ;;
      *) report+="  $m ($a): ${state/=/ }"$'\n' ;;
    esac
  done < "$tmp/seen"

  if [[ -n "$report" ]]; then
    echo "check-minos: $archive has objects not verified for macOS $MACOS_VERSION:"
    printf '%s' "$report"
    status=1
  fi
done < "$tmp/archives"

echo "check-minos: $count archives in $*, $noversion objects without a minimum macOS (none imposed)"
exit $status
