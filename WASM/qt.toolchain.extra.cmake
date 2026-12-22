# Installed by ossia/sdk WASM/qt.sh next to qt.toolchain.cmake, which includes it.
# The SDK's own libraries, in sysroot/ next to this Qt, can be found when
# cross-compiling: Qt6Core needs the SDK's zstd (WrapZSTD), and a project built
# with this Qt links that same copy. Same scheme as Qt's
# QT_ADDITIONAL_PACKAGES_PREFIX_PATH: the root is the prefix, the prefix path
# its lib/cmake, so that CMake does not concatenate the two.
get_filename_component(__ossia_sdk_sysroot "${CMAKE_CURRENT_LIST_DIR}/../../../../sysroot" ABSOLUTE)
if(EXISTS "${__ossia_sdk_sysroot}/lib/cmake")
  list(PREPEND CMAKE_PREFIX_PATH "${__ossia_sdk_sysroot}/lib/cmake")
  list(PREPEND CMAKE_FIND_ROOT_PATH "${__ossia_sdk_sysroot}")
endif()
unset(__ossia_sdk_sysroot)
