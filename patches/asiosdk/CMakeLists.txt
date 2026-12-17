cmake_minimum_required(VERSION 3.16)
project(asiosdk_host LANGUAGES CXX)

# Host-role only: compiles exactly the set proven by the spike. NOT included: driver/,
# common/asio.cpp, common/asiodrvr.{h,cpp}, common/combase.*, dllentry.cpp, register.cpp.
add_library(asiosdk_host STATIC host/pc/asiolist.cpp host/asiodrivers.cpp
                                host/ASIOConvertSamples.cpp)
target_include_directories(asiosdk_host PUBLIC common host host/pc)

install(TARGETS asiosdk_host ARCHIVE DESTINATION lib)
install(
    DIRECTORY common/ host/ host/pc/
    DESTINATION include/asiosdk
    FILES_MATCHING
    PATTERN "*.h")
