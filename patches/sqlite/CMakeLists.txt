# CMakeLists.txt — CMake build for SQLite amalgamation (patch overlay)
cmake_minimum_required(VERSION 3.20)
project(sqlite3 C)

include(GNUInstallDirs)

add_library(sqlite3 sqlite3.c)
# SQLITE_OMIT_DEPRECATED — reduces the exported API surface; our code (src/adapters/persistence/)
# doesn't call any deprecated SQLite function (sqlite3_aggregate_count/expired/transfer_bindings/
# global_recover/thread_cleanup/memory_alarm — verified via grep, none used). SQLITE_THREADSAFE=1
# (serialized) is the amalgamation default; it is pinned explicitly because the persistence
# repositories share one connection across threads (SqliteOfflineTrackRepository & co.) and are safe
# only in serialized mode.
target_compile_definitions(sqlite3 PRIVATE SQLITE_ENABLE_FTS5 SQLITE_ENABLE_JSON1
                                           SQLITE_OMIT_DEPRECATED SQLITE_THREADSAFE=1)
if (WIN32)
    # sqlite3.h's SQLITE_API macro is empty by default (no dllexport/dllimport) — sqlite.org's own
    # documented Windows-DLL convention is to override it via -DSQLITE_API. Without this, MinGW's
    # auto-import "pseudo relocation" mechanism has to patch every cross-DLL reference into
    # sqlite3's exported symbols at load time using a 32-bit displacement, which fails ("out of
    # range") once ASLR places sqlite3.dll and the consuming .exe more than ~2GB apart (verified on
    # WinLibs GCC 16). Proper dllexport makes these clean IAT-based imports instead, which tolerate
    # any 64-bit displacement.
    target_compile_definitions(sqlite3 PRIVATE "SQLITE_API=__declspec(dllexport)")
endif ()
target_include_directories(sqlite3 PUBLIC $<BUILD_INTERFACE:${CMAKE_CURRENT_SOURCE_DIR}>
                                          $<INSTALL_INTERFACE:${CMAKE_INSTALL_INCLUDEDIR}>)
set_target_properties(sqlite3 PROPERTIES C_STANDARD 11 POSITION_INDEPENDENT_CODE ON)

install(
    TARGETS sqlite3
    LIBRARY DESTINATION ${CMAKE_INSTALL_LIBDIR}
    ARCHIVE DESTINATION ${CMAKE_INSTALL_LIBDIR}
    RUNTIME DESTINATION ${CMAKE_INSTALL_BINDIR})
install(FILES sqlite3.h sqlite3ext.h DESTINATION ${CMAKE_INSTALL_INCLUDEDIR})
