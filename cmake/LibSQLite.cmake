# deps-build/cmake/LibSQLite.cmake
#
# SQLite amalgamation — CMake wrapper from deps-build/patches/sqlite/ Provides: SQLite3::SQLite3
# (SHARED IMPORTED) Options:  SQLITE_SOURCE = OFF|SYSTEM|AUTO|BUILD (default)

ep_lib_source_resolve(SQLITE _sqlite_src DEFAULT BUILD)
set(_sqlite_pinned_version "${SQLITE_VERSION}")

if (_sqlite_src STREQUAL "OFF")
    return()
endif ()

set(_sqlite_lib "${EXTERNAL_INSTALL_PREFIX}/lib/${_EP_LIB_PREFIX}sqlite3${_EP_LIB_SUFFIX}")
set(_sqlite_inc "${EXTERNAL_INSTALL_PREFIX}/include")

if (_sqlite_src STREQUAL "SYSTEM")
    find_package(SQLite3 REQUIRED)
    message(STATUS "[SQLite3] SYSTEM: ${SQLite3_VERSION}")
    # The persistence repositories share one connection across threads: only serialized mode
    # (sqlite3_threadsafe() == 1) is safe. A cross build cannot run the probe; there SqliteDatabase
    # refuses a SQLITE_THREADSAFE=0 library at open time and forces FULLMUTEX otherwise.
    if (NOT CMAKE_CROSSCOMPILING)
        include(CheckCXXSourceRuns)
        set(CMAKE_REQUIRED_INCLUDES ${SQLite3_INCLUDE_DIRS})
        set(CMAKE_REQUIRED_LIBRARIES ${SQLite3_LIBRARIES})
        check_cxx_source_runs("#include <sqlite3.h>
             int main() { return sqlite3_threadsafe() == 1 ? 0 : 1; }" EP_SQLITE3_SERIALIZED)
        unset(CMAKE_REQUIRED_INCLUDES)
        unset(CMAKE_REQUIRED_LIBRARIES)
        if (NOT EP_SQLITE3_SERIALIZED)
            message(
                FATAL_ERROR
                    "[SQLite3] SYSTEM library is not built in serialized mode "
                    "(sqlite3_threadsafe() != 1); the shared persistence connection is unsafe. "
                    "Use SQLITE_SOURCE=BUILD.")
        endif ()
    endif ()
    return()
endif ()

ep_prefix_ready(sqlite ${_sqlite_pinned_version} _sqlite_prefix_ready)

if (_sqlite_src STREQUAL "AUTO" AND _sqlite_prefix_ready)
    find_package(SQLite3 QUIET HINTS ${_EP_HINT_DIRS} NO_DEFAULT_PATH)
    if (SQLite3_FOUND)
        message(STATUS "[SQLite3] AUTO: found in EP prefix")
        return()
    endif ()
    if (EXISTS "${_sqlite_lib}")
        ep_imported_library(SQLite3::SQLite3 "${_sqlite_lib}" "${_sqlite_inc}")
        message(STATUS "[SQLite3] AUTO: found shared artifact")
        return()
    endif ()
endif ()

if (_sqlite_src STREQUAL "BUILD" AND _sqlite_prefix_ready)
    if (EXISTS "${_sqlite_lib}")
        ep_imported_library(SQLite3::SQLite3 "${_sqlite_lib}" "${_sqlite_inc}")
        message(STATUS "[SQLite3] BUILD: artifact exists in prefix")
        return()
    endif ()
endif ()

message(STATUS "[SQLite3] Building from source (${SQLITE_VERSION})")

if (NOT EXISTS "${DEPS_BUILD_DIR}/patches/sqlite/CMakeLists.txt")
    message(FATAL_ERROR "[SQLite3] ${DEPS_BUILD_DIR}/patches/sqlite/CMakeLists.txt not found")
endif ()

ep_thirdparty_cmake_args(_sqlite_cmake_args -DBUILD_SHARED_LIBS=ON)

# Install lock + sources lock — PATCH_COMMAND copies into the SHARED EP_SOURCES_DIR (not per-tree);
# a concurrent write from another tree would produce a torn file.
ep_lock_command(_sqlite_lock_cmd "${EXTERNAL_INSTALL_PREFIX}/.superbuild.lock" sqlite_ep)
ep_lock_command(_sqlite_src_lock_cmd "${EP_SOURCES_DIR}/.sources.lock" sqlite_ep-patch)
ep_mark_ready_command(_sqlite_ready_cmd sqlite ${_sqlite_pinned_version})

ep_source_hash_args(_sqlite_hash_args sqlite SQLITE_SHA256)

ExternalProject_Add(
    sqlite_ep
    # Extraction time: after a version change the installed headers are newer than their consumers.
    URL "${SQLITE_URL}" ${_sqlite_hash_args} DOWNLOAD_EXTRACT_TIMESTAMP OFF
    SOURCE_DIR "${EP_SOURCES_DIR}/sqlite"
    UPDATE_COMMAND ""
    PATCH_COMMAND ${_sqlite_src_lock_cmd} ${CMAKE_COMMAND} -E copy
                  "${DEPS_BUILD_DIR}/patches/sqlite/CMakeLists.txt" "<SOURCE_DIR>/CMakeLists.txt"
    CMAKE_ARGS ${_sqlite_cmake_args}
    INSTALL_COMMAND ${_sqlite_lock_cmd} ${CMAKE_COMMAND} --install <BINARY_DIR> ${_sqlite_ready_cmd}
    BUILD_BYPRODUCTS "${_sqlite_lib}"
    LOG_DOWNLOAD ON
    LOG_BUILD ON)

ep_imported_library_from_ep(SQLite3::SQLite3 sqlite_ep "${_sqlite_lib}" "${_sqlite_inc}")
ep_track_cmake_file(sqlite_ep "${CMAKE_CURRENT_LIST_FILE}")

unset(_sqlite_lib)
unset(_sqlite_inc)
unset(_sqlite_lock_cmd)
unset(_sqlite_src_lock_cmd)
unset(_sqlite_ready_cmd)
unset(_sqlite_hash_args)
unset(_sqlite_prefix_ready)
unset(_sqlite_pinned_version)
