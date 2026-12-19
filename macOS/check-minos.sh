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
# Static archives are found by their content, not their name: Qt's static
# frameworks (QtCore.framework/Versions/A/QtCore) and versioned names
# (libfoo.a.1) are archives too. A fat file is a static archive when its slices
# are; each slice is checked on its own. A file named *.a that is neither is
# reported. Loose .o files and dynamic libraries are not checked.
#
# In each slice, every member listed by ar must be a Mach-O object (filetype
# MH_OBJECT) of that slice's architecture whose load commands otool decodes
# completely. Anything else is reported, not skipped:
# LLVM bitcode from -flto, other files, damaged objects, dylibs. An object
# without LC_BUILD_VERSION or LC_VERSION_MIN_* (NASM and yasm write none)
# imposes no minimum and passes; the summary counts them. Failing to run a
# tool or to list a directory is an error too.
#
# Symbolic links below the given paths are not followed: gtar stores them as
# links, and what they point to is not in the package. A given path that is a
# link is followed.
#
# Usage: check-minos.sh <path> [<path>...] (MACOS_VERSION from common.sh)
set -euo pipefail
export LC_ALL=C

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
if ! find -H "$@" -type f -print0 > "$tmp/files"; then
  echo "check-minos: could not list every directory of $*" >&2
  exit 2
fi

archive_magic=$'!<arch>\n'
gnu_thin_magic=$'!<thin>\n'
fat_magic=$'\xca\xfe\xba\xbe'
fat64_magic=$'\xca\xfe\xba\xbf'

# The first bytes of a file, up to 8 or the first NUL, without a fork per
# file: the prefix holds tens of thousands of files.
magic_of() {
  magic=""
  IFS= read -r -d '' -n 8 magic < "$1" || true
}

# Checks one thin static archive. Appends to $report; counts into $noversion.
check_slice() {  # file arch label
  local f=$1 arch=$2 label=$3 cpu line state m n
  # <mach/machine.h>. A slice of another architecture (an iOS library may
  # carry armv7 or i386) is checked the same way; an unknown one is reported.
  case "$arch" in
    x86_64|x86_64h) cpu=16777223 ;;
    arm64|arm64e) cpu=16777228 ;;
    i386) cpu=7 ;;
    armv7|armv7s|armv7k) cpu=12 ;;
    arm64_32) cpu=33554444 ;;
    *) report+="  $label: unknown architecture $arch"$'\n'; return 0 ;;
  esac

  if ! otool -hl "$f" > "$tmp/lc" 2> "$tmp/err"; then
    report+="  $label: otool failed: $(cat "$tmp/err")"$'\n'
    return 0
  fi
  if ! ar t "$f" > "$tmp/ar" 2> "$tmp/err"; then
    report+="  $label: ar failed: $(cat "$tmp/err")"$'\n'
    return 0
  fi
  # Leave out only the symbol table itself (<mach-o/ranlib.h>), not every
  # member whose name happens to start the same way.
  awk '$0 != "__.SYMDEF" && $0 != "__.SYMDEF SORTED" &&
       $0 != "__.SYMDEF_64" && $0 != "__.SYMDEF_64 SORTED"' "$tmp/ar" \
    | sort > "$tmp/all" || { report+="  $label: could not list the members"$'\n'; return 0; }

  # otool names each member "file(member):", then prints its Mach header and
  # load commands. One line per member read: "<state> <member>", state =
  # ok | none | minos=<v> | version=<v> | cputype=<n> | filetype=<n>
  # | commands=<decoded>/<ncmds>. The name is cut from the record as it is,
  # without awk field splitting, which would squeeze its spaces.
  awk -v target="$MACOS_VERSION" -v file="$f" -v cpu="$cpu" '
    function newer(a, b,   x, y, i) {
      split(a, x, "."); split(b, y, ".")
      for (i = 1; i <= 3; i++) {
        if ((x[i] + 0) > (y[i] + 0)) return 1
        if ((x[i] + 0) < (y[i] + 0)) return 0
      }
      return 0
    }
    function flush(   state) {
      if (member == "") return
      if (ncmds == "" || ncmds + 0 != decoded || broken) state = "commands=" decoded "/" ncmds
      else if (filetype != 1) state = "filetype=" filetype
      else if (cputype != cpu) state = "cputype=" cputype
      else if (bad != "") state = bad
      else state = (seen ? "ok" : "none")
      print state " " member
      member = ""
    }
    index($0, file "(") == 1 && substr($0, length($0) - 1) == "):" {
      flush()
      member = substr($0, length(file) + 2, length($0) - length(file) - 3)
      seen = 0; bad = ""; platform = ""; cmd = ""; broken = 0; decoded = 0
      cputype = ""; filetype = ""; ncmds = ""; hdr = 0
      next
    }
    member == "" { next }
    $1 == "magic" && $2 == "cputype" {
      for (i = 1; i <= NF; i++) col[$i] = i
      hdr = 1; next
    }
    hdr {
      cputype = $(col["cputype"]); filetype = $(col["filetype"]); ncmds = $(col["ncmds"])
      hdr = 0; next
    }
    /^Load command [0-9]+$/ { decoded++; cmd = ""; next }
    # Classic otool stops at a malformed load command with a message on
    # stdout and exit status 0, before the commands that follow it.
    /^load command / || /past end/ || /size zero/ { broken = 1; next }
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
  ' "$tmp/lc" > "$tmp/seen" || { report+="  $label: could not parse otool's output"$'\n'; return 0; }

  # Members ar lists that otool printed nothing for, with multiplicity.
  # Callers test this function, which turns off set -e inside it: check each
  # step. comm runs to a file, not in a process substitution whose status
  # nobody would see.
  if ! sed 's/^[^ ]* //' "$tmp/seen" | sort > "$tmp/read" ||
     ! comm -23 "$tmp/all" "$tmp/read" > "$tmp/missing"; then
    report+="  $label: could not compare the members with what otool read"$'\n'
    return 0
  fi
  while IFS= read -r m; do
    n=$(grep -cxF -- "$m" "$tmp/all" || true)
    if [[ "$n" != 1 ]]; then
      # ar p would print the first member of that name, maybe not the one
      # otool skipped.
      report+="  $m ($label): one of $n members of this name is not a readable Mach-O object"$'\n'
    elif ! ar p "$f" "$m" > "$tmp/member" 2> "$tmp/err"; then
      report+="  $m ($label): not readable: $(cat "$tmp/err")"$'\n'
    else
      magic=$(head -c 4 "$tmp/member" | od -An -tx1 | tr -d ' \n')
      case "$magic" in
        4243c0de|dec0170b) report+="  $m ($label): LLVM bitcode (-flto), minimum macOS unknown"$'\n' ;;
        *) report+="  $m ($label): not a Mach-O object (magic $magic)"$'\n' ;;
      esac
    fi
  done < "$tmp/missing"

  while IFS= read -r line; do
    state=${line%% *}
    m=${line#* }
    case "$state" in
      ok) ;;
      none) noversion=$((noversion + 1)) ;;
      cputype=*) report+="  $m ($label): Mach-O object for cputype ${state#cputype=}, not $arch"$'\n' ;;
      filetype=*) report+="  $m ($label): Mach-O filetype ${state#filetype=}, not an object file"$'\n' ;;
      commands=*) report+="  $m ($label): otool decoded ${state#commands=} load commands"$'\n' ;;
      *) report+="  $m ($label): ${state/=/ }"$'\n' ;;
    esac
  done < "$tmp/seen"
}

# Checks each slice of a fat file. Returns 1 when no slice is a static
# archive (a fat dylib or executable) and the name does not claim one.
check_fat() {  # file archs
  local f=$1 a labels=" " any=0
  rm -f "$tmp"/slice-*
  for a in $2; do
    # LLVM's lipo names a slice after its payload, Apple's after the fat
    # header: either way one architecture twice is not a usable fat file.
    if [[ "$labels" == *" $a "* ]]; then
      report+="  two slices are labelled $a"$'\n'
      continue
    fi
    labels+="$a "
    if ! lipo -thin "$a" -output "$tmp/slice-$a" "$f" 2> "$tmp/err"; then
      report+="  ($a) lipo -thin failed: $(cat "$tmp/err")"$'\n'
      continue
    fi
    magic_of "$tmp/slice-$a"
    if [[ "$magic" == "$archive_magic" ]]; then any=1; fi
  done
  if [[ $any == 0 ]]; then
    if [[ "$f" == *.a ]]; then
      report+="  fat file without a static archive slice"$'\n'
      return 0
    fi
    report=""
    return 1
  fi
  for a in $labels; do
    [[ -e "$tmp/slice-$a" ]] || continue
    magic_of "$tmp/slice-$a"
    if [[ "$magic" == "$archive_magic" ]]; then
      check_slice "$tmp/slice-$a" "$a" "$a"
    else
      report+="  ($a) slice is not a static archive, the others are"$'\n'
    fi
  done
}

status=0
count=0
noversion=0
while IFS= read -r -d "" file; do
  if [[ ! -r "$file" ]]; then
    echo "check-minos: cannot read $file"
    status=1
    continue
  fi
  magic_of "$file"
  report=""
  case "$magic" in
    "$archive_magic")
      if ! arch=$(lipo -archs "$file" 2> "$tmp/err"); then
        report="  lipo failed: $(cat "$tmp/err")"$'\n'
      elif [[ "$arch" == *" "* ]]; then
        report="  members of several architectures ($arch) in one archive"$'\n'
      else
        check_slice "$file" "$arch" "$arch"
      fi
      ;;
    "$gnu_thin_magic")
      report="  GNU thin archive: its members are files outside the package"$'\n'
      ;;
    "$fat_magic"*|"$fat64_magic"*)
      if ! archs=$(lipo -archs "$file" 2> "$tmp/err"); then
        # Java class files share the magic of a fat file.
        [[ "$file" == *.a ]] || continue
        report="  lipo failed: $(cat "$tmp/err")"$'\n'
      else
        check_fat "$file" "$archs" || continue
      fi
      ;;
    *)
      if [[ "$file" == *.a ]]; then
        report="  not a static archive (magic $(head -c 4 "$file" | od -An -tx1 | tr -d ' \n'))"$'\n'
      else
        continue
      fi
      ;;
  esac
  count=$((count + 1))

  if [[ -n "$report" ]]; then
    echo "check-minos: $file has objects not verified for macOS $MACOS_VERSION:"
    printf '%s' "$report"
    status=1
  fi
done < "$tmp/files"

echo "check-minos: $count archives in $*, $noversion objects without a minimum macOS (none imposed)"
exit $status
