# deps-build/toolchains/AndroidArm64.cmake
#
# Android ARM64-v8a (armv8+ only; armv7 not supported). Requires ANDROID_NDK_HOME env var or
# -DANDROID_NDK_HOME=<path>. CMake built-in Android support (no standalone toolchain file needed).

set(CMAKE_SYSTEM_NAME Android)
set(CMAKE_SYSTEM_VERSION 33)
set(CMAKE_ANDROID_ARCH_ABI arm64-v8a)
set(CMAKE_ANDROID_STL_TYPE c++_static)

if (DEFINED ENV{ANDROID_NDK_HOME})
    set(CMAKE_ANDROID_NDK "$ENV{ANDROID_NDK_HOME}")
elseif (DEFINED ANDROID_NDK_HOME)
    set(CMAKE_ANDROID_NDK "${ANDROID_NDK_HOME}")
else ()
    message(FATAL_ERROR "[AndroidArm64] Android NDK not found.\n"
                        "Set ANDROID_NDK_HOME env var or pass -DANDROID_NDK_HOME=<path>")
endif ()

# pkg-config not applicable for Android cross-builds.
set(PKG_CONFIG_EXECUTABLE
    ""
    CACHE FILEPATH "pkg-config disabled for Android cross" FORCE)

# Autotools host triple for ExternalProject autotools builds.
set(_EP_AUTOTOOLS_HOST "aarch64-linux-android")
