# deps-build/toolchains/macOS.cmake
#
# macOS arm64 (Apple silicon), Apple Clang + system libc++, deployment target 14.0. Use on macOS
# hosts only (CI: macos-26 runner).

set(CMAKE_OSX_ARCHITECTURES
    "arm64"
    CACHE STRING "macOS architectures (arm64 only)")
set(CMAKE_OSX_DEPLOYMENT_TARGET
    "14.0"
    CACHE STRING "Minimum macOS deployment target")
