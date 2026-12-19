#!/bin/bash -eu

source ./common.sh clang
source ../common/clone-lv2.sh

(

cd lv2kit

rm -rf build
# lilv's system_allocator: the paths lilv's state features give a plug-in come
# from glibc's own malloc, and its free_path releases them there. score links
# lilv into an executable that may have its own malloc (SCORE_ALLOCATOR=snmalloc),
# which a plug-in older than state:freePath cannot free() into. With score's
# default allocator this changes nothing; under ASan such a plug-in's free()
# is reported instead.
meson setup build  --prefix=$INSTALL_PREFIX/lv2 -Ddocs=disabled -Dtests=disabled -Dtools=disabled -Ddefault_library=static --wrap-mode=forcefallback -Dlilv:system_allocator=true
meson configure build --prefix=$INSTALL_PREFIX/lv2 -Ddocs=disabled -Dtests=disabled -Dtools=disabled -Ddefault_library=static --wrap-mode=forcefallback -Dlilv:system_allocator=true
meson compile -C build
meson install -C build
)