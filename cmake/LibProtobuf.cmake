# deps-build/cmake/LibProtobuf.cmake
#
# Provides: protobuf::libprotobuf-lite, protobuf::protoc, protobuf_generate() Options:
# PROTOBUF_SOURCE = OFF|SYSTEM (default)|AUTO|BUILD
#
# Needed only by the Spotify Connect plugin (lite runtime). A missing protobuf is NOT an error: the
# plugin is built without Connect. SYSTEM is the default for dev builds with a system package (apt,
# brew). BUILD (ExternalProject with the Abseil submodule, static) is for packaging, the macOS leg
# (job build), Windows NSIS (via the mingw-rd preset) and Ubuntu/Windows CI.
#
# BUILD is two-pass: until the prefix is ready, the EP is only built, and the protobuf::* targets
# appear on the next configure (find_package CONFIG in the EP prefix pulls in the full set of Abseil
# dependencies).

ep_lib_source_resolve(PROTOBUF _protobuf_src DEFAULT SYSTEM)
set(_protobuf_pinned_version "${PROTOBUF_VERSION}")

if (_protobuf_src STREQUAL "OFF")
    message(STATUS "[Protobuf] PROTOBUF_SOURCE=OFF — plugin_spotify without Connect")
    return()
endif ()

macro (_protobuf_find_system)
    ep_find_system(Protobuf CONFIG QUIET)
    if (NOT Protobuf_FOUND)
        ep_find_system(Protobuf MODULE QUIET)
    endif ()
endmacro ()

macro (_protobuf_find_in_prefix)
    find_package(Protobuf CONFIG QUIET HINTS ${_EP_HINT_DIRS} NO_DEFAULT_PATH)
endmacro ()

# Cross-build: protoc from the EP prefix is a target-architecture binary and will not run on the
# host. Then protobuf::protoc is taken from the host (PATH, outside CMAKE_FIND_ROOT_PATH), and the
# EP is built without protoc.
macro (_protobuf_attach_host_protoc)
    if (CMAKE_CROSSCOMPILING
        AND TARGET protobuf::libprotobuf-lite
        AND NOT TARGET protobuf::protoc)
        find_program(_protobuf_host_protoc protoc NO_CMAKE_FIND_ROOT_PATH)
        # gencode must match the EP runtime (otherwise #error in *.pb.h): for BUILD require the same
        # version.
        if (_protobuf_host_protoc AND _protobuf_src STREQUAL "BUILD")
            execute_process(
                COMMAND "${_protobuf_host_protoc}" --version
                OUTPUT_VARIABLE _protobuf_host_ver
                OUTPUT_STRIP_TRAILING_WHITESPACE ERROR_QUIET)
            if (NOT _protobuf_host_ver STREQUAL "libprotoc ${PROTOBUF_VERSION}")
                message(
                    STATUS
                        "[Protobuf] cross-build: host protoc '${_protobuf_host_ver}' != ${PROTOBUF_VERSION} — plugin_spotify without Connect"
                )
                set(_protobuf_host_mismatch TRUE)
            endif ()
        endif ()
        if (NOT _protobuf_host_mismatch)
            if (_protobuf_host_protoc)
                add_executable(protobuf::protoc IMPORTED GLOBAL)
                set_target_properties(protobuf::protoc PROPERTIES IMPORTED_LOCATION
                                                                  "${_protobuf_host_protoc}")
                message(STATUS "[Protobuf] cross-build: host protoc ${_protobuf_host_protoc}")
            else ()
                message(
                    STATUS
                        "[Protobuf] cross-build: host protoc not found — plugin_spotify without Connect"
                )
            endif ()
        endif ()
        unset(_protobuf_host_mismatch)
    endif ()
endmacro ()

macro (_protobuf_report)
    _protobuf_attach_host_protoc()
    if (TARGET protobuf::libprotobuf-lite AND TARGET protobuf::protoc)
        message(STATUS "[Protobuf] ${_protobuf_src}: found")
    else ()
        message(STATUS "[Protobuf] not found — plugin_spotify without Connect")
    endif ()
endmacro ()

if (_protobuf_src STREQUAL "SYSTEM")
    _protobuf_find_system()
    _protobuf_report()
    return()
endif ()

ep_prefix_ready(protobuf ${_protobuf_pinned_version} _protobuf_prefix_ready)

if (_protobuf_src STREQUAL "AUTO")
    if (_protobuf_prefix_ready)
        _protobuf_find_in_prefix()
    endif ()
    if (NOT Protobuf_FOUND)
        _protobuf_find_system()
    endif ()
    _protobuf_report()
    return()
endif ()

# BUILD
if (_protobuf_prefix_ready)
    _protobuf_find_in_prefix()
    if (Protobuf_FOUND)
        _protobuf_report()
        return()
    endif ()
endif ()

message(STATUS "[Protobuf] Building from source (${PROTOBUF_VERSION})")

if (CMAKE_CROSSCOMPILING)
    set(_protobuf_build_protoc OFF)
else ()
    set(_protobuf_build_protoc ON)
endif ()

ep_thirdparty_cmake_args(
    _protobuf_cmake_args
    -Dprotobuf_BUILD_TESTS=OFF
    -Dprotobuf_BUILD_SHARED_LIBS=OFF
    -DBUILD_SHARED_LIBS=OFF
    -Dprotobuf_ABSL_PROVIDER=module
    -DABSL_PROPAGATE_CXX_STD=ON
    -Dprotobuf_INSTALL=ON
    -Dprotobuf_BUILD_PROTOC_BINARIES=${_protobuf_build_protoc}
    -DCMAKE_POSITION_INDEPENDENT_CODE=ON
    -DCMAKE_POLICY_DEFAULT_CMP0091=NEW)

# protobuf_ep: universal arm64+x86_64 ONLY for this EP: abseil (vendored submodule) on Apple
# unconditionally adds -Xarch_x86_64 -msse4.1/-maes next to the -Xarch_arm64 flags
# (absl/copts/AbseilConfigureCopts.cmake, randen_hwaes), and this is correct only with a true
# universal compilation (both -arch at once); single-arch arm64-only (our toolchain, macOS.cmake)
# breaks on newer Xcode/clang: "unsupported option '-msse4.1' for target arm64-apple-darwin"
# (upstream abseil-cpp issue #1241/#970/#662).
#
# A "last -D wins" approach does not account for escaping inside a list: "\;" in the string below is
# consumed by the parser of THIS .cmake file BEFORE list(APPEND), so list(APPEND) saw a raw,
# unescaped ";" inside the argument value. A CMake list is just a string separated by ";", with no
# escaping of nested ";", so _protobuf_cmake_args would immediately become a list of 2 elements
# instead of 1 ("-DCMAKE_OSX_ARCHITECTURES=arm64" and a raw "x86_64" without "-D"), and these 2
# elements, when ${_protobuf_cmake_args} is expanded into CMAKE_ARGS below, reached ExternalProject
# as 2 separate ARGV tokens: "CMake Warning: Ignoring extra path from command line: .../x86_64"
# (seen in the package-macos CI log protobuf_ep-build-out.log). The canonical fix for this scenario
# (a list-valued cache variable such as CMAKE_OSX_ARCHITECTURES passed via CMAKE_ARGS) is
# LIST_SEPARATOR in ExternalProject_Add(protobuf_ep ...) below: ExternalProject replaces the given
# separator character with a real ";" ONLY inside the CMAKE_ARGS/CMAKE_CACHE_ARGS values, without
# conflicting with the separator of the outer list _protobuf_cmake_args.
if (_EP_PLATFORM_MACOS)
    list(APPEND _protobuf_cmake_args "-DCMAKE_OSX_ARCHITECTURES=arm64|x86_64")
endif ()

ep_lock_command(_protobuf_lock_cmd "${EXTERNAL_INSTALL_PREFIX}/.superbuild.lock" protobuf_ep)
ep_mark_ready_command(_protobuf_ready_cmd protobuf ${_protobuf_pinned_version})

# MinGW-w64 (headers 14): Abseil cctz pulls in windows.globalization.h -> redefinition
# IReference<unsigned char>. The patch disables this WinRT path (deps-build/patches/protobuf).
set(_protobuf_patch_cmd "")
if (WIN32 AND NOT MSVC)
    set(_protobuf_patch_cmd
        PATCH_COMMAND
        ${CMAKE_COMMAND}
        "-DCCTZ_LOOKUP=<SOURCE_DIR>/third_party/abseil-cpp/absl/time/internal/cctz/src/time_zone_lookup.cc"
        -P
        "${DEPS_BUILD_DIR}/patches/protobuf/patch_abseil_mingw_cctz.cmake")
elseif (MSVC)
    # protobuf's root CMakeLists.txt self-overrides CMAKE_MSVC_RUNTIME_LIBRARY (non-CACHE set(),
    # wins regardless of CMP0091) with a generator expression that, on MSVC-ABI Debug third-party
    # (-DCMAKE_BUILD_TYPE=Debug / -DEP_BUILD_TYPE=Debug), yields /MDd instead of our toolchain /MD:
    # the same class of bug already solved for opus (patch_msvc_runtime.cmake). Details are in the
    # patch script itself.
    set(_protobuf_patch_cmd
        PATCH_COMMAND ${CMAKE_COMMAND} "-DPROTOBUF_CMAKELISTS=<SOURCE_DIR>/CMakeLists.txt" -P
        "${DEPS_BUILD_DIR}/patches/protobuf/patch_msvc_runtime.cmake")
endif ()

# Other presets (SYSTEM find_package(Protobuf)) can find and reuse THIS protoc.exe from a foreign
# EXTERNAL_INSTALL_PREFIX (cross-preset discovery, intentional: do not build protoc twice). But the
# GCC/MinGW build of protoc.exe is dynamically linked against the toolchain runtime DLLs (checked
# with llvm-objdump -p: libstdc++-6.dll/libgcc_s_seh-1.dll/libwinpthread-1.dll/
# libssp-0.dll/libmcfgthread-2.dll; the last two are specific to the winlibs-mcf distribution),
# which are not on PATH in a non-mingw preset: STATUS_DLL_NOT_FOUND (0xC0000135) when running
# protoc.exe from a foreign preset. The same "chicken-and-egg" class already solved for icupkg.exe
# in LibICU.cmake/CopyIcuBuiltRuntime.cmake: copy the toolchain runtime DLLs next to protoc.exe so
# it is self-contained regardless of the caller's PATH.
set(_protobuf_toolchain_runtime_dlls "")
if (WIN32
    AND NOT MSVC
    AND _protobuf_build_protoc)
    get_filename_component(_protobuf_toolchain_bin "${CMAKE_CXX_COMPILER}" DIRECTORY)
    foreach (_protobuf_rt_dll IN ITEMS libstdc++-6.dll libgcc_s_seh-1.dll libwinpthread-1.dll
                                       libssp-0.dll libmcfgthread-2.dll)
        if (EXISTS "${_protobuf_toolchain_bin}/${_protobuf_rt_dll}")
            list(APPEND _protobuf_toolchain_runtime_dlls
                 "${_protobuf_toolchain_bin}/${_protobuf_rt_dll}")
        endif ()
    endforeach ()
    unset(_protobuf_rt_dll)
    unset(_protobuf_toolchain_bin)
endif ()
set(_protobuf_copy_runtime_cmd "")
if (_protobuf_toolchain_runtime_dlls)
    set(_protobuf_copy_runtime_cmd
        COMMAND ${CMAKE_COMMAND} -E copy_if_different ${_protobuf_toolchain_runtime_dlls}
        "${EXTERNAL_INSTALL_PREFIX}/bin")
endif ()

ExternalProject_Add(
    protobuf_ep
    GIT_REPOSITORY "https://github.com/protocolbuffers/protobuf.git"
    GIT_TAG "${PROTOBUF_GIT_TAG}"
    GIT_SHALLOW ON
    GIT_SUBMODULES_RECURSE ON
    UPDATE_DISCONNECTED ON
    UPDATE_COMMAND ""
    LIST_SEPARATOR |
    SOURCE_DIR "${EP_SOURCES_DIR}/protobuf"
    ${_protobuf_patch_cmd}
    CMAKE_ARGS ${_protobuf_cmake_args}
    INSTALL_COMMAND ${_protobuf_lock_cmd} ${CMAKE_COMMAND} --install <BINARY_DIR>
                    ${_protobuf_ready_cmd} ${_protobuf_copy_runtime_cmd}
    LOG_DOWNLOAD ON
    LOG_BUILD ON)

unset(_protobuf_toolchain_runtime_dlls)
unset(_protobuf_copy_runtime_cmd)

# The tag is movable: verify the checkout against the pinned commit before configure.
ep_verify_git_commit_step(protobuf_ep "${EP_SOURCES_DIR}/protobuf" PROTOBUF_GIT_COMMIT protobuf)

ep_prestamp_git(protobuf_ep "${EP_SOURCES_DIR}/protobuf" "${PROTOBUF_GIT_TAG}")
ep_track_cmake_file(protobuf_ep "${CMAKE_CURRENT_LIST_FILE}")
message(
    STATUS
        "[Protobuf] BUILD: protobuf::* targets appear on the next configure — plugin_spotify without Connect until then"
)

unset(_protobuf_patch_cmd)
unset(_protobuf_lock_cmd)
unset(_protobuf_ready_cmd)
unset(_protobuf_cmake_args)
unset(_protobuf_build_protoc)
unset(_protobuf_prefix_ready)
unset(_protobuf_pinned_version)
