# deps-build/cmake/LibTagLib.cmake
#
# Provides: TagLib::TagLib (SHARED IMPORTED) Options:  TAGLIB_SOURCE = OFF|SYSTEM|AUTO|BUILD
# (default)

ep_lib_source_resolve(TAGLIB _taglib_src DEFAULT BUILD)
set(_taglib_pinned_version "${TAGLIB_VERSION}")

if (_taglib_src STREQUAL "OFF")
    return()
endif ()

set(_taglib_lib "${EXTERNAL_INSTALL_PREFIX}/lib/${_EP_LIB_PREFIX}tag${_EP_LIB_SUFFIX}")
set(_taglib_inc "${EXTERNAL_INSTALL_PREFIX}/include/taglib")

if (_taglib_src STREQUAL "SYSTEM")
    find_package(TagLib REQUIRED)
    message(STATUS "[TagLib] SYSTEM: ${TAGLIB_VERSION}")
    return()
endif ()

ep_prefix_ready(taglib ${_taglib_pinned_version} _taglib_prefix_ready)

if (_taglib_src STREQUAL "AUTO" AND _taglib_prefix_ready)
    find_package(TagLib QUIET HINTS ${_EP_HINT_DIRS} NO_DEFAULT_PATH)
    if (TagLib_FOUND)
        message(STATUS "[TagLib] AUTO: found in EP prefix")
        return()
    endif ()
    if (EXISTS "${_taglib_lib}")
        ep_imported_library(TagLib::TagLib "${_taglib_lib}" "${_taglib_inc}")
        message(STATUS "[TagLib] AUTO: found .so artifact")
        return()
    endif ()
endif ()

if (_taglib_src STREQUAL "BUILD" AND _taglib_prefix_ready)
    if (EXISTS "${_taglib_lib}")
        ep_imported_library(TagLib::TagLib "${_taglib_lib}" "${_taglib_inc}")
        message(STATUS "[TagLib] BUILD: artifact exists in prefix")
        return()
    endif ()
endif ()

message(STATUS "[TagLib] Building from source (${TAGLIB_VERSION})")

ep_thirdparty_cmake_args(_taglib_cmake_args -DBUILD_TESTS=OFF -DBUILD_EXAMPLES=OFF
                          -DBUILD_BINDINGS=OFF)

# zlib_ep exists only when zlib is not marker-ready. taglib_ep configures after zlib_ep is
# installed: configured earlier, FindZLIB caches the non-PIC libz.a, which breaks the libtag.so link
# under LTO.
_ep_collect_deps(_taglib_deps FOR taglib zlib_ep)

# Install lock.
ep_lock_command(_taglib_lock_cmd "${EXTERNAL_INSTALL_PREFIX}/.superbuild.lock" taglib_ep)
ep_mark_ready_command(_taglib_ready_cmd taglib ${_taglib_pinned_version})

ExternalProject_Add(
    taglib_ep
    GIT_REPOSITORY "https://github.com/taglib/taglib.git"
    GIT_TAG "${TAGLIB_GIT_TAG}"
    GIT_SHALLOW ON
    UPDATE_DISCONNECTED ON
    UPDATE_COMMAND ""
    SOURCE_DIR "${EP_SOURCES_DIR}/taglib"
    DEPENDS ${_taglib_deps}
    CMAKE_ARGS ${_taglib_cmake_args}
    INSTALL_COMMAND ${_taglib_lock_cmd} ${CMAKE_COMMAND} --install <BINARY_DIR> ${_taglib_ready_cmd}
    BUILD_BYPRODUCTS "${_taglib_lib}"
    LOG_DOWNLOAD ON
    LOG_BUILD ON)

ep_verify_git_commit_step(taglib_ep "${EP_SOURCES_DIR}/taglib" TAGLIB_GIT_COMMIT taglib)

ep_imported_library_from_ep(TagLib::TagLib taglib_ep "${_taglib_lib}" "${_taglib_inc}")
ep_prestamp_git(taglib_ep "${EP_SOURCES_DIR}/taglib" "${TAGLIB_GIT_TAG}")
ep_track_cmake_file(taglib_ep "${CMAKE_CURRENT_LIST_FILE}")

unset(_taglib_lib)
unset(_taglib_inc)
unset(_taglib_lock_cmd)
unset(_taglib_ready_cmd)
unset(_taglib_prefix_ready)
unset(_taglib_pinned_version)
