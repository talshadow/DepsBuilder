# deps-build/cmake/LibGoogleBenchmark.cmake
#
# Provides: benchmark::benchmark (SHARED IMPORTED) Options:  BENCHMARK_SOURCE = OFF|SYSTEM|AUTO
# (default)|BUILD

if (NOT EP_BUILD_BENCHMARKS)
    return()
endif ()

ep_lib_source_resolve(BENCHMARK _bench_src DEFAULT AUTO)
set(_bench_pinned_version "${BENCHMARK_VERSION}")

if (_bench_src STREQUAL "OFF")
    return()
endif ()

set(_bench_lib "${EXTERNAL_INSTALL_PREFIX}/lib/${_EP_LIB_PREFIX}benchmark${_EP_LIB_SUFFIX}")
set(_bench_inc "${EXTERNAL_INSTALL_PREFIX}/include")

if (_bench_src STREQUAL "SYSTEM")
    find_package(benchmark REQUIRED)
    return()
endif ()

ep_prefix_ready(benchmark ${_bench_pinned_version} _bench_prefix_ready)

if (_bench_prefix_ready)
    find_package(benchmark QUIET HINTS ${_EP_HINT_DIRS} NO_DEFAULT_PATH)
    if (benchmark_FOUND)
        return()
    endif ()
    if (EXISTS "${_bench_lib}")
        ep_imported_library(benchmark::benchmark "${_bench_lib}" "${_bench_inc}")
        return()
    endif ()
endif ()

message(STATUS "[Benchmark] Building from source (${BENCHMARK_VERSION})")

ep_thirdparty_cmake_args(_bench_cmake_args -DBENCHMARK_ENABLE_TESTING=OFF
                         -DBENCHMARK_ENABLE_INSTALL=ON -DBENCHMARK_ENABLE_WERROR=OFF
                         -DBUILD_SHARED_LIBS=ON)

# Install lock.
ep_lock_command(_bench_lock_cmd "${EXTERNAL_INSTALL_PREFIX}/.superbuild.lock" benchmark_ep)
ep_mark_ready_command(_bench_ready_cmd benchmark ${_bench_pinned_version})

ExternalProject_Add(
    benchmark_ep
    GIT_REPOSITORY "https://github.com/google/benchmark.git"
    GIT_TAG "${BENCHMARK_GIT_TAG}"
    GIT_SHALLOW ON
    UPDATE_DISCONNECTED ON
    UPDATE_COMMAND ""
    SOURCE_DIR "${EP_SOURCES_DIR}/benchmark"
    CMAKE_ARGS ${_bench_cmake_args}
    INSTALL_COMMAND ${_bench_lock_cmd} ${CMAKE_COMMAND} --install <BINARY_DIR> ${_bench_ready_cmd}
    BUILD_BYPRODUCTS "${_bench_lib}"
    LOG_DOWNLOAD ON
    LOG_BUILD ON)

ep_verify_git_commit_step(benchmark_ep "${EP_SOURCES_DIR}/benchmark" BENCHMARK_GIT_COMMIT benchmark)

ep_imported_library_from_ep(benchmark::benchmark benchmark_ep "${_bench_lib}" "${_bench_inc}")
ep_prestamp_git(benchmark_ep "${EP_SOURCES_DIR}/benchmark" "${BENCHMARK_GIT_TAG}")
ep_track_cmake_file(benchmark_ep "${CMAKE_CURRENT_LIST_FILE}")

unset(_bench_lib)
unset(_bench_inc)
unset(_bench_lock_cmd)
unset(_bench_ready_cmd)
unset(_bench_prefix_ready)
unset(_bench_pinned_version)
