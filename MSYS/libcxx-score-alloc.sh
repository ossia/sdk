#!/bin/bash -e
# Rebuild llvm-mingw's libc++.dll so that its operator new/delete are PE
# forwarders to score_alloc.dll, and install a score_alloc.dll next to it.
#
# score built with SCORE_ALLOCATOR=snmalloc deploys its own score_alloc.dll
# next to score.exe; the loader takes it from the application directory, so
# every module of score that links libc++.dll -- score.exe, add-ons, the JIT,
# libc++.dll itself -- allocates C++ objects with score's allocator. Every
# other program, the SDK's own tools included, gets the score_alloc.dll
# installed here, which is UCRT malloc/free as stock libc++abi has it.
#
# Redistribution: this libc++.dll imports score_alloc.dll. Anything that ships
# libc++.dll from this SDK must ship a score_alloc.dll beside it (this one, or
# score's). The static libc++.a is unchanged.
#
# Only libc++.dll, libc++.dll.a and score_alloc.dll change. Headers,
# libc++.a / libc++abi.a and libunwind stay stock: the rebuilt headers are
# identical, and a static libc++ without operator new/delete would break
# -static-libstdc++ users.
#
# Inputs are in score-alloc/:
#   sdk_score_alloc.cc     the SDK's score_alloc.dll
#   score_alloc.def        its exports, the same as score's score_alloc.dll
#   libcxx-forwarders.def  the 16 forwarded operator new/delete of libc++.dll
#   libcxx_nothrow_new.cc  the 4 nothrow operator new, kept in libc++.dll
source ./common.sh

if [[ "$TARGET_ARCH" != "x86_64" ]]; then
  echo "libcxx-score-alloc.sh: only validated for x86_64, skipping $TARGET_ARCH"
  exit 0
fi

# MSYS2 converts a lone POSIX path argument for native programs, not a
# ;-separated list inside -D...: native tools (clang, cmake, lld) get mixed
# C:/... paths. MSYS tools (tar, cp) keep the POSIX ones.
winpath() {
  if command -v cygpath >/dev/null 2>&1; then cygpath -m "$1"; else printf '%s\n' "$1"; fi
}

T=$INSTALL_PREFIX/llvm
SA=$PWD/score-alloc
B=$SDK_ROOT/libcxx-score-alloc
mkdir -p "$B/sa"
T_W=$(winpath "$T")
SA_W=$(winpath "$SA")
B_W=$(winpath "$B")
export PATH="$T/bin:$PATH"

LLVM_SRC_VER=${LLVM_VERSION#llvmorg-}
LLVM_SRC=$B/llvm-project-$LLVM_SRC_VER.src

# Must be the exact LLVM of the llvm-mingw release: LLVM_VERSION and
# LLVM_MINGW_VERSION are bumped separately.
if ! "$MINGW_TRIPLE-clang" --version | grep -q "clang version $LLVM_SRC_VER "; then
  echo "libcxx-score-alloc.sh: llvm-mingw $LLVM_MINGW_VERSION is not LLVM $LLVM_SRC_VER:" >&2
  "$MINGW_TRIPLE-clang" --version | head -1 >&2
  exit 1
fi

FWD_NAMES=$(awk '/=score_alloc\./{split($1, a, "="); print a[1]}' "$SA/libcxx-forwarders.def" | sort)
NOTHROW_NAMES=$(printf '%s\n' _ZnwyRKSt9nothrow_t _ZnayRKSt9nothrow_t \
  _ZnwySt11align_val_tRKSt9nothrow_t _ZnaySt11align_val_tRKSt9nothrow_t | sort)

# "name forwarded-to" for each export of a DLL ("-" if not forwarded).
exports_of() {
  llvm-readobj --coff-exports "$1" | awk '
    /Name:/ { if (n != "") print n, f; n = $2; f = "-" }
    /ForwardedTo:/ { f = $2 }
    END { if (n != "") print n, f }' | sort
}

# The inputs of this script, to skip a retained prefix that already has them.
STAMP_FILE=$T/$MINGW_TRIPLE/bin/score_alloc.stamp
STAMP=$( { cat "$0" "$SA"/*; echo "$LLVM_VERSION $LLVM_MINGW_VERSION"; } | sha256sum | cut -c1-64)
if [[ -f "$STAMP_FILE" && "$(cat "$STAMP_FILE")" == "$STAMP" ]]; then
  echo "libcxx-score-alloc.sh: $T already has this libc++.dll and score_alloc.dll"
  exit 0
fi
# The export check below compares with the stock libc++.dll.
if exports_of "$T/$MINGW_TRIPLE/bin/libc++.dll" | grep -q ' score_alloc\.'; then
  echo "libcxx-score-alloc.sh: $T has the libc++.dll of another revision of this script;" >&2
  echo "reinstall llvm-mingw (remove $T and run llvm-deps.sh)." >&2
  exit 1
fi

if [[ ! -d "$LLVM_SRC" ]]; then
  (cd "$B" && curl -fsSL -o llvm.tar.xz \
    "https://github.com/llvm/llvm-project/releases/download/$LLVM_VERSION/llvm-project-$LLVM_SRC_VER.src.tar.xz")
  echo "$LLVM_PROJECT_SRC_SHA256  $B/llvm.tar.xz" | sha256sum -c -
  # Into a scratch directory first: a failed extraction must not leave a tree
  # that the next run takes as complete. mlgo-utils holds symbolic links to
  # files extracted later, which MSYS2 tar cannot create; nothing here uses it.
  rm -rf "$B/src.tmp"
  mkdir -p "$B/src.tmp"
  tar -xf "$B/llvm.tar.xz" -C "$B/src.tmp" \
    --exclude="llvm-project-$LLVM_SRC_VER.src/llvm/utils/mlgo-utils" \
    "llvm-project-$LLVM_SRC_VER.src/"{runtimes,libcxx,libcxxabi,libunwind,libc,cmake,llvm/cmake,llvm/utils,third-party}
  mv "$B/src.tmp/llvm-project-$LLVM_SRC_VER.src" "$LLVM_SRC"
  rm -rf "$B/src.tmp" "$B/llvm.tar.xz"
fi

# 1. The SDK's score_alloc.dll. It must not import libc++.dll.
$MINGW_TRIPLE-clang++ -O2 -std=c++20 -DNDEBUG -mguard=cf \
  -D_WIN32_WINNT=0x0A00 -DWINVER=0x0A00 -DNOMINMAX -DWIN32_LEAN_AND_MEAN \
  -fno-exceptions -funwind-tables -fno-threadsafe-statics -fno-rtti \
  -c "$SA_W/sdk_score_alloc.cc" -o "$B_W/sa/score_alloc.o"
$MINGW_TRIPLE-clang++ -shared -nostdlib++ -mguard=cf "$B_W/sa/score_alloc.o" "$SA_W/score_alloc.def" \
  -o "$B_W/sa/score_alloc.dll" -Wl,--out-implib,"$B_W/sa/libscore_alloc.dll.a" -lkernel32
if llvm-readobj --coff-imports "$B/sa/score_alloc.dll" | grep -qi 'Name: libc++'; then
  echo "score_alloc.dll must not import libc++.dll" >&2
  exit 1
fi
diff <(awk '/^EXPORTS/{e=1; next} e && $1 !~ /^;/ && NF {print $1, "-"}' "$SA/score_alloc.def" | sort) \
     <(exports_of "$B/sa/score_alloc.dll")

# 2. libc++.dll's nothrow operator new, with exceptions, against the stock
#    headers of the same LLVM.
$MINGW_TRIPLE-clang++ -O2 -std=c++20 -DNDEBUG -mguard=cf -D__USE_MINGW_ANSI_STDIO=1 \
  -c "$SA_W/libcxx_nothrow_new.cc" -o "$B_W/sa/libcxx_nothrow_new.o"

# 3. The runtimes, with llvm-mingw's build-libcxx.sh options (20261215), plus
#    the last three: no new/delete in libc++abi/libc++, forwarders and the
#    nothrow operator new instead.
rm -rf "$B/rt" "$B/install"
cmake -G Ninja -S "$(winpath "$LLVM_SRC")/runtimes" -B "$B_W/rt" \
  -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$B_W/install" \
  -DCMAKE_C_COMPILER=$MINGW_TRIPLE-clang -DCMAKE_CXX_COMPILER=$MINGW_TRIPLE-clang++ \
  -DCMAKE_CXX_COMPILER_TARGET=x86_64-w64-windows-gnu -DCMAKE_SYSTEM_NAME=Windows \
  -DCMAKE_C_COMPILER_WORKS=TRUE -DCMAKE_CXX_COMPILER_WORKS=TRUE \
  -DCMAKE_AR="$T_W/bin/llvm-ar.exe" -DCMAKE_RANLIB="$T_W/bin/llvm-ranlib.exe" \
  -DLLVM_ENABLE_RUNTIMES="libunwind;libcxxabi;libcxx" \
  -DLIBUNWIND_USE_COMPILER_RT=TRUE -DLIBUNWIND_ENABLE_SHARED=ON -DLIBUNWIND_ENABLE_STATIC=ON \
  -DLIBCXX_USE_COMPILER_RT=ON -DLIBCXX_ENABLE_SHARED=ON -DLIBCXX_ENABLE_STATIC=ON \
  -DLIBCXX_ENABLE_STATIC_ABI_LIBRARY=TRUE -DLIBCXX_CXX_ABI=libcxxabi -DLIBCXX_LIBDIR_SUFFIX="" \
  -DLIBCXX_INCLUDE_TESTS=FALSE -DLIBCXX_INSTALL_MODULES=ON \
  -DLIBCXX_INSTALL_MODULES_DIR="$B_W/install/share/libc++/v1" -DLIBCXX_ENABLE_ABI_LINKER_SCRIPT=FALSE \
  -DLIBCXXABI_USE_COMPILER_RT=ON -DLIBCXXABI_USE_LLVM_UNWINDER=ON -DLIBCXXABI_ENABLE_SHARED=OFF \
  -DLIBCXXABI_LIBDIR_SUFFIX="" \
  -DCMAKE_C_FLAGS_INIT="-mguard=cf -D__USE_MINGW_ANSI_STDIO=1" \
  -DCMAKE_CXX_FLAGS_INIT="-mguard=cf -D__USE_MINGW_ANSI_STDIO=1" \
  -DCMAKE_ASM_FLAGS_INIT="-D__USE_MINGW_ANSI_STDIO=1" -DCMAKE_SHARED_LINKER_FLAGS="" \
  -DLIBCXXABI_ENABLE_NEW_DELETE_DEFINITIONS=OFF \
  -DLIBCXX_ENABLE_NEW_DELETE_DEFINITIONS=OFF \
  -DLIBCXX_ADDITIONAL_LIBRARIES="$B_W/sa/libcxx_nothrow_new.o;$B_W/sa/libscore_alloc.dll.a;$SA_W/libcxx-forwarders.def"
cmake --build "$B_W/rt"
cmake --install "$B_W/rt"

# 4. Same export names as the shipped libc++.dll. Each forwarder goes to the
#    operator of the same name in score_alloc.dll, the nothrow operator new
#    are libc++.dll's own, nothing else is forwarded.
NEW_DLL=$B/install/bin/libc++.dll
diff <(exports_of "$T/$MINGW_TRIPLE/bin/libc++.dll" | awk '{print $1}') \
     <(exports_of "$NEW_DLL" | awk '{print $1}')
diff <(printf '%s\n' $FWD_NAMES | awk '{print $1, "score_alloc." $1}' | sort) \
     <(exports_of "$NEW_DLL" | awk '$2 != "-"')
test "$(printf '%s\n' $FWD_NAMES | wc -l)" = 16
diff <(printf '%s\n' $NOTHROW_NAMES | awk '{print $1, "-"}' | sort) \
     <(exports_of "$NEW_DLL" | grep -E '^_Zn[wa]y[^ ]*RKSt9nothrow_t ')
# libc++.dll calls the throwing operator new of score_alloc.dll.
llvm-readobj --coff-imports "$NEW_DLL" | grep -q 'Name: score_alloc.dll'

# 5. Install. score_alloc.dll goes next to both libc++.dll copies: a program
#    that loads one without the other fails with STATUS_DLL_NOT_FOUND.
for d in "$T/bin" "$T/$MINGW_TRIPLE/bin"; do
  cp "$NEW_DLL" "$B/sa/score_alloc.dll" "$d/"
done
cp "$B/install/lib/libc++.dll.a" "$T/$MINGW_TRIPLE/lib/"
echo "$STAMP" > "$STAMP_FILE"
