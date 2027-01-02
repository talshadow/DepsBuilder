# deps-build/cmake/LibQt.cmake
#
# Provides: Qt6::Core Qt6::Gui Qt6::Qml Qt6::Quick Qt6::QuickControls2 Qt6::Network Qt6::Test
# Qt6::Widgets Qt6::LinguistTools
#
# Options:  QT_SOURCE = OFF | SYSTEM | AUTO (default) | BUILD EP_TSAN (defined in Common.cmake) — Qt
# with ThreadSanitizer; requires QT_SOURCE=BUILD. EP_ASAN (Common.cmake) instruments Qt together
# with every other EP when QT_SOURCE=BUILD. EP_QT_ASAN — Qt-only AddressSanitizer (MSVC ABI).
#
# AUTO   — find_package searches CMAKE_PREFIX_PATH / Qt6_DIR / EP prefix. On Windows:
# -DQt6_DIR=C:/Qt/6.x.x/mingw_64/lib/cmake/Qt6 On macOS  : brew install qt  or
# -DQt6_DIR=/opt/homebrew/opt/qt/lib/cmake/Qt6 SYSTEM — same search but with REQUIRED; fails fast if
# not found. BUILD  — build Qt 6 from source via ExternalProject. Requires SUPERBUILD=ON. BUILD =
# declare Qt EP targets if a ready Qt (matching QT_VERSION EXACT, with the full probe component set)
# is not found under ${_EP_HINT_DIRS}; otherwise degrade to AUTO without declaring any EP target.
# Cross-compilation (QT_SOURCE=BUILD with CMAKE_CROSSCOMPILING): a separate host Qt (qtbase,
# qtshadertools, qtsvg, qtdeclarative, qttools) is built into external/host/Release and passed to
# the target Qt build and to consumers as QT_HOST_PATH. Note: EP_BUILD_GUI guard is in
# ExternalDeps.cmake.

include("${CMAKE_CURRENT_LIST_DIR}/ClangClAsanRuntime.cmake")

ep_lib_source_resolve(QT _qt_src DEFAULT AUTO)

option(
    EP_QT_ASAN
    "Qt-only EP with ASan (only with a separate -DEXTERNAL_INSTALL_PREFIX; MSVC/clang-cl only); EP_ASAN instruments Qt together with all EPs"
    OFF)
set(_qt_ep_sanitizer "")
if (EP_TSAN AND NOT _qt_src STREQUAL "OFF")
    set(_qt_ep_sanitizer "thread")
elseif (EP_ASAN AND _qt_src STREQUAL "BUILD")
    # AUTO/SYSTEM Qt is not built here, so there is nothing to instrument (EP_ASAN only).
    set(_qt_ep_sanitizer "address")
elseif (EP_QT_ASAN)
    set(_qt_ep_sanitizer "address")
endif ()
if (_qt_ep_sanitizer AND NOT _qt_src STREQUAL "BUILD")
    message(FATAL_ERROR "[Qt] EP_TSAN/EP_QT_ASAN=ON requires QT_SOURCE=BUILD (now: ${_qt_src}).")
endif ()
if (EP_QT_ASAN AND NOT _EP_ABI_FAMILY STREQUAL "MSVC")
    message(
        FATAL_ERROR
            "[Qt] EP_QT_ASAN=ON is supported only on MSVC-ABI toolchains (MSVC or clang-cl).")
endif ()

if (_qt_src STREQUAL "OFF")
    return()
endif ()

# Shared component lists (used by all branches to avoid repetition)
set(_qt_components_runtime
    Core
    Gui
    Qml
    Quick
    QuickControls2
    Network
    LinguistTools)
set(_qt_components_test Test QuickTest)

# ---------------------------------------------------------------------------
# BUILD — readiness-gated: probe for an already-installed Qt under _EP_HINT_DIRS first; declare
# ExternalProject(s) (registered in _EP_BUILD_TARGETS) only when the probe fails.
# ---------------------------------------------------------------------------
if (_qt_src STREQUAL "BUILD")
    if (NOT SUPERBUILD)
        # This tree must own third-party EP targets (SUPERBUILD=ON) before Qt can be declared as an
        # ExternalProject — there is nowhere to register qtbase_ep/qtdeclarative_ep/etc. otherwise.
        message(FATAL_ERROR "[Qt] QT_SOURCE=BUILD requires SUPERBUILD=ON.\n"
                            "  Configure with: cmake -DSUPERBUILD=ON -DQT_SOURCE=BUILD ...")
    endif ()
    if (CMAKE_CROSSCOMPILING)
        # Host Qt (moc/rcc/qmlcachegen/qsb/lrelease for the build machine) lives in a separate tree
        # external/host/Release that is not part of any _EP_HINT_DIRS — the AUTO branch does not see
        # it.
        ep_compute_external_prefix(_qt_host_prefix "${BUILD_ROOT}" "${CMAKE_PROJECT_NAME}" "host"
                                   "Release")
        file(MAKE_DIRECTORY "${_qt_host_prefix}")
        if (DEFINED CACHE{QT_HOST_PATH} AND NOT "$CACHE{QT_HOST_PATH}" STREQUAL
                                            "${_qt_host_prefix}")
            message(
                WARNING
                    "[Qt] QT_SOURCE=BUILD ignores cached QT_HOST_PATH ($CACHE{QT_HOST_PATH}): host Qt is built into ${_qt_host_prefix}"
            )
            unset(QT_HOST_PATH CACHE)
        endif ()
        # Qt artifact (auto-computed value): drop a stale one without a warning.
        if (DEFINED CACHE{QT_HOST_PATH_CMAKE_DIR} AND NOT "$CACHE{QT_HOST_PATH_CMAKE_DIR}" STREQUAL
                                                      "${_qt_host_prefix}/lib/cmake")
            unset(QT_HOST_PATH_CMAKE_DIR CACHE)
        endif ()
        set(QT_HOST_PATH "${_qt_host_prefix}")

        # Tokens are spelled literally — see the comment on _qt_probe_components below. Without
        # GuiTools/WidgetsTools: the host build does not have them because Vulkan headers for qvkgen
        # are missing. QuickTools (svgtoqml) is needed by the cross build of qtdeclarative 6.12; it
        # is provided only by the host qtdeclarative with host qtsvg (quick-vectorimage), so without
        # it a prefix with Qt <= 6.11 is not considered ready.
        set(_qt_host_probe_components HostInfo CoreTools QmlTools QuickTools ShaderToolsTools
                                      LinguistTools)
        string(REPLACE ";" "|" _qt_host_probe_components_piped "${_qt_host_probe_components}")

        # Configure-time check of host Qt: briefly under .qt-host.lock (lock order: .superbuild.lock
        # -> .qt-host.lock; install steps of the host EPs hold only .qt-host.lock).
        ep_lock_command(_qt_host_check_lock "${_qt_host_prefix}/.qt-host.lock" qt_host_probe)
        execute_process(
            COMMAND
                ${_qt_host_check_lock} ${CMAKE_COMMAND} -DEP_QT_VERSION=${QT_VERSION}
                "-DEP_QT_PREFIXES=${_qt_host_prefix}"
                "-DEP_QT_COMPONENTS=${_qt_host_probe_components_piped}" -P
                "${CMAKE_CURRENT_LIST_DIR}/EpQtReadinessCheck.cmake"
            RESULT_VARIABLE _qt_host_rc
            OUTPUT_QUIET
            ERROR_VARIABLE _qt_host_err)
        if (_qt_host_rc EQUAL 0)
            set(_qt_host_ready TRUE)
        elseif (_qt_host_err MATCHES "\\[qt_host_probe\\] Failed to acquire lock")
            message(
                FATAL_ERROR "[Qt] Failed to check host Qt: ${_qt_host_prefix}/.qt-host.lock "
                            "is held by another process beyond the wait timeout.\n${_qt_host_err}")
        else ()
            set(_qt_host_ready FALSE)
            string(STRIP "${_qt_host_err}" _qt_host_err)
            if (_qt_host_err MATCHES "is not fully installed")
                message(STATUS "[Qt] host Qt not ready: ${_qt_host_err}")
            else ()
                # Not "not built yet" but a probe failure: otherwise a silent multi-hour rebuild of
                # host Qt.
                message(WARNING "[Qt] host Qt probe failed (rc=${_qt_host_rc}): ${_qt_host_err}")
            endif ()
        endif ()
        set(_qt_tools_prefix "${_qt_host_prefix}")
        set(_qt_target_host_path_args "-DQT_HOST_PATH=${_qt_host_prefix}")
    else ()
        set(_qt_host_ready TRUE)
        set(_qt_tools_prefix "${EXTERNAL_INSTALL_PREFIX}")
        set(_qt_target_host_path_args "")
    endif ()

    if (_qt_ep_sanitizer)
        set(_qt_san_prefix "${EXTERNAL_INSTALL_PREFIX}")
        if (NOT _qt_san_prefix STREQUAL "")
            string(REPLACE "\\" "/" _qt_san_prefix "${_qt_san_prefix}")
            cmake_path(NORMAL_PATH _qt_san_prefix)
        endif ()
        set(_qt_san_last "${_EP_PREFIX_LAST_AUTOGEN}")
        if (NOT _qt_san_last STREQUAL "")
            string(REPLACE "\\" "/" _qt_san_last "${_qt_san_last}")
            cmake_path(NORMAL_PATH _qt_san_last)
        endif ()
        if (EP_QT_ASAN)
            ep_check_qt_sanitizer_prefix(_qt_san_error "${_qt_ep_sanitizer}" "${_qt_san_prefix}"
                                         "${_qt_san_last}" "${_EP_TREE_ID}")
            if (NOT _qt_san_error STREQUAL "")
                message(FATAL_ERROR "[Qt] ${_qt_san_error}")
            endif ()
        endif ()
        unset(_qt_san_prefix)
        unset(_qt_san_last)
        unset(_qt_san_error)
        # The sanitizer for our own code is enabled only by the application's sanitizer helper;
        # Qt6Config.cmake would otherwise add -fsanitize=${_qt_ep_sanitizer} to the consumer's
        # global flags. The variable is not passed to EP arguments, so addon modules inherit the
        # sanitizer from qtbase themselves.
        set(QT_NO_ADD_SANITIZER_OPTIONS ON)
    endif ()

    # A stale Qt6<Module>_DIR (not only Qt6_DIR) from a previous AUTO configure of the same tree
    # would give the probe below a mixed Qt: find_package(Qt6 ... COMPONENTS ...) delegates the
    # lookup of each module to a nested find_package(Qt6<Module> ...), which first checks its own
    # cache variable Qt6<Module>_DIR — NO_DEFAULT_PATH does not cancel this. We unset ALL Qt6*_DIR
    # before probing: for QT_SOURCE=BUILD, Qt is resolved only from ${_EP_HINT_DIRS}.
    get_cmake_property(_qt_cache_vars CACHE_VARIABLES)
    set(_qt_ignored_dirs "")
    foreach (_qt_v IN LISTS _qt_cache_vars)
        if (_qt_v MATCHES "^Qt6[A-Za-z0-9_]*_DIR$")
            # value outside _EP_HINT_DIRS -> user/system input we intentionally discard
            list(APPEND _qt_ignored_dirs "${_qt_v}=${${_qt_v}}")
            unset(${_qt_v} CACHE)
        endif ()
    endforeach ()
    if (_qt_ignored_dirs)
        message(
            WARNING
                "[Qt] QT_SOURCE=BUILD ignores cached Qt6*_DIR (${_qt_ignored_dirs}): Qt is taken only from ${_EP_HINT_DIRS}"
        )
    endif ()
    unset(_qt_cache_vars)
    unset(_qt_ignored_dirs)

    # The probe component set is deliberately wider than the application needs
    # (_qt_components_runtime): it covers all five Qt EPs declared below (Core->qtbase,
    # ShaderTools->qtshadertools, Quick/Qml/QuickControls2->qtdeclarative, LinguistTools->qttools,
    # Svg->qtsvg) — otherwise a partially installed Qt (e.g. qtsvg_ep failed) would pass the probe
    # and yield a build without the runtime SVG renderer and without any build error. Tokens are
    # spelled literally (not via ${_qt_components_runtime}) — the literal is kept so the anchor
    # stays greppable.
    set(_qt_probe_components
        Core
        Gui
        Qml
        Quick
        QuickControls2
        Network
        LinguistTools
        ShaderTools
        Svg)
    if (EP_BUILD_TESTS)
        list(APPEND _qt_probe_components ${_qt_components_test})
    endif ()

    # Readiness probe: is Qt ${QT_VERSION} already installed (EXACT — otherwise bumping QT_VERSION
    # in Versions.cmake would not return the tree to bootstrap) with all components above under
    # ${_EP_HINT_DIRS}. The target-Qt probe runs only when host Qt is ready: otherwise
    # find_package(Qt6) under QT_HOST_PATH would end in FATAL on missing host packages.
    if (_qt_host_ready)
        # cmake-format: off
        # The literal "find_package(Qt6 ${QT_VERSION} EXACT" is kept so the anchor stays greppable —
        # keep the call on one line so cmake-format does not split "Qt6" onto a separate line.
        find_package(Qt6 ${QT_VERSION} EXACT QUIET CONFIG PATHS ${_EP_HINT_DIRS} NO_DEFAULT_PATH COMPONENTS ${_qt_probe_components})
        # cmake-format: on
    endif ()

    # Qt links against ICU from EXTERNAL_INSTALL_PREFIX (libicui18n.so.<N>). If the ICU of this
    # config is not built yet (icu_ep declared: missing/stale icu.stamp), a cached Qt (e.g. built
    # against a previous version/system ICU) is not ready: Qt tools (qmlimportscanner) already run
    # at configure and fail on libicui18n.so.<N>. Then Qt is rebuilt after icu_ep. The icu.stamp
    # marker in the prefix stays as a safeguard: icu_ep is declared only for a not ready stamp (a
    # ready prefix is imported for ICU_SOURCE=BUILD too), but the stamp is the direct proof that ICU
    # is built.
    ep_prefix_ready(icu ${ICU_VERSION} _qt_icu_prefix_ready)
    if (Qt6_FOUND
        AND TARGET icu_ep
        AND NOT _qt_icu_prefix_ready)
        message(STATUS "[Qt] Qt ${QT_VERSION} found at ${Qt6_DIR}, but ICU is not ready "
                       "(icu_ep pending) -- Qt is rebuilt against the ICU from this prefix")
        set(Qt6_FOUND FALSE)
    endif ()

    # Every target Qt module carries its own readiness stamp (the same identity rules as the other
    # EPs: version, graph hash, toolchain id, variant). A Qt without a valid stamp - built before
    # the stamps existed, or for another identity - is rebuilt. Host modules have no stamp and keep
    # the probe above.
    if (Qt6_FOUND)
        foreach (_qt_stamp_module IN ITEMS qtbase qtshadertools qtsvg qtdeclarative qttools)
            ep_prefix_ready(${_qt_stamp_module} ${QT_VERSION} _qt_stamp_ready REASON
                            _qt_stamp_reason)
            if (NOT _qt_stamp_ready)
                message(
                    STATUS
                        "[Qt] Qt ${QT_VERSION} found at ${Qt6_DIR}, but module stamp ${_qt_stamp_module} is not ready (${_qt_stamp_reason}) -- Qt is rebuilt"
                )
                set(Qt6_FOUND FALSE)
                break()
            endif ()
        endforeach ()
        unset(_qt_stamp_module)
        unset(_qt_stamp_ready)
        unset(_qt_stamp_reason)
    endif ()

    if (Qt6_FOUND)
        if (_qt_ep_sanitizer AND NOT "${_qt_ep_sanitizer}" IN_LIST QT_CONFIGURED_SANITIZER_OPTIONS)
            message(
                FATAL_ERROR "[Qt] EP_TSAN/EP_QT_ASAN=ON, but the prefix has a non-instrumented Qt "
                            "(${Qt6_DIR}); a separate -DEXTERNAL_INSTALL_PREFIX is required.")
        endif ()
        message(STATUS "[Qt] BUILD: Qt ${QT_VERSION} already installed at ${Qt6_DIR} -- "
                       "ExternalProject targets are not declared")
        set(_qt_ep_ready TRUE)
        set(_qt_src "AUTO")
        unset(_qt_probe_components)
        unset(_qt_host_prefix)
        unset(_qt_host_ready)
        unset(_qt_tools_prefix)
        unset(_qt_host_probe_components)
        unset(_qt_host_probe_components_piped)
        unset(_qt_host_check_lock)
        unset(_qt_host_rc)
        unset(_qt_host_err)
        unset(_qt_host_deps)
        unset(_qt_target_host_path_args)
        unset(_qt_ready_host_args)
        # Fall through into the existing AUTO branch below (no return()) — it does the regular
        # find_package (now with Qt6*_DIR cached by the probe to our prefix) and the
        # INTERFACE_SYSTEM_INCLUDE_DIRECTORIES post-processing; this code must not be duplicated
        # (DRY).
    else ()
        # Only the modules this project actually needs: qtbase (Core/Gui/Network/Test),
        # qtdeclarative (Qml/Quick/QuickControls2/QuickTest), qttools (LinguistTools) — see the
        # find_package COMPONENTS lists above — plus two modules that don't appear in that list
        # because they're pulled in as build/runtime dependencies, not linked components:
        # qtshadertools (Quick's shader-compile dependency, required to configure qtdeclarative at
        # all) and qtsvg (QML `Image{}`'s SVG rasterization plugin, imageformats/qsvg — loaded at
        # runtime by several .qml files (e.g. PlayerWindow.qml, views/AboutWindow.qml) and by
        # `QmlPathUtils::coverArtSourceUrl()` (`qrc:/icons/default_cover.svg`) — without it those
        # SVGs render as empty/broken images with no build-time error). Per-module tarballs (not the
        # ~40-module "qt-everywhere" single tarball) avoid hours of unused-module
        # download/disk/build cost. PNG/JPEG need no extra module — bundled into qtbase/QtGui by
        # default (only a risk if someone later adds `-no-feature-png`/`-no-feature-jpeg`-style
        # flags below; don't).
        message(STATUS "[Qt] Building Qt ${QT_VERSION} from source (qtbase, qtshadertools, "
                       "qtdeclarative, qttools, qtsvg): not found under ${EXTERNAL_INSTALL_PREFIX}")

        string(REGEX REPLACE "^([0-9]+\\.[0-9]+)\\..*" "\\1" _qt_minor_version "${QT_VERSION}")
        set(_qt_base_url
            "https://download.qt.io/official_releases/qt/${_qt_minor_version}/${QT_VERSION}/submodules"
        )

        # Collect existing EP deps (OpenSSL, ICU, zlib) — only qtbase needs them directly; the other
        # modules depend on qtbase_ep (below) and find Qt6 itself via CMAKE_PREFIX_PATH. qtbase
        # modules depend on qtbase_ep (below) and find Qt6 itself via CMAKE_PREFIX_PATH. qtbase is
        # configured with system_zlib=ON and ZLIB_ROOT pointing to our prefix — in a fresh prefix
        # zlib must be installed earlier.
        _ep_collect_deps(_qt_base_deps FOR qtbase openssl_ep icu_ep zlib_ep)
        # Without the shim, qsb (QProcess) hangs in TSan Qt during the build
        # (tsan-shims/norestart.c). The shim lives in the build tree; addon modules get the
        # dependency transitively via qtbase_ep.
        if (_qt_ep_sanitizer STREQUAL "thread")
            add_library(ep_tsan_norestart MODULE "${CMAKE_CURRENT_LIST_DIR}/tsan-shims/norestart.c")
            target_link_libraries(ep_tsan_norestart PRIVATE ${CMAKE_DL_LIBS})
            set_target_properties(
                ep_tsan_norestart
                PROPERTIES PREFIX ""
                           OUTPUT_NAME norestart
                           LIBRARY_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/tsan-shims")
            list(APPEND _qt_base_deps ep_tsan_norestart)
        endif ()

        # Shared BUILD_COMMAND for all Qt EP targets (qtbase_ep below + every _qt_addon_module_ep):
        # during its own build Qt compiles and immediately RUNS its freshly built build-time tools
        # (rcc.exe, moc.exe, qmltyperegistrar — e.g. "Running rcc for resource gui_shaders",
        # "Generating jsroot.qmltypes"). These tools are dynamically linked against the freshly
        # built Qt6Core (in its own bin/), which in turn links against icuin/icuuc from
        # ${EXTERNAL_INSTALL_PREFIX}/bin; this directory is NOT in the PATH of the default build
        # command of ExternalProject_Add (it inherits the parent process PATH unmodified) -> rcc.exe
        # fails with STATUS_DLL_NOT_FOUND (0xC0000135) on Windows, and the ninja build of the module
        # breaks (reproduced on qtbase_ep). On Linux the equivalent failure: without LD_LIBRARY_PATH
        # the dynamic linker resolves the SONAME libQt6Core.so.6 through system paths (ldconfig
        # cache) and picks up the apt-installed system Qt (lower version, same SONAME) instead of
        # the freshly built one from ${EXTERNAL_INSTALL_PREFIX}/lib -> qmltyperegistrar fails with
        # "version 'Qt_6.11' not found" (reproduced on qtdeclarative_ep, jsroot.qmltypes). The fix
        # for both is the same `cmake -E env --modify` already used for boost_ep/icu_ep earlier in
        # this SuperBuild (LibBoost.cmake, LibICU.cmake) — a manual "PATH=X;$ENV{PATH}" string does
        # not work: ExternalProject_Add splits the COMMAND list on `;` before generating the build
        # script (documented there). The generator on Windows is single-config Ninja
        # (CMakePresets.json windows-base), so the default build call has no --config:
        # `${CMAKE_COMMAND} --build <BINARY_DIR>`.
        #
        # Note: the PATH fix above (tools_prefix/bin) covers only Qt's own dependencies
        # (ICU/EXTERNAL_INSTALL_PREFIX). It does NOT add the bin directory of the MinGW toolchain
        # itself (libstdc++-6.dll/libgcc_s_seh-1.dll/libwinpthread-1.dll), which the freshly built
        # rcc.exe/moc.exe need for their own runtime — without it the same STATUS_DLL_NOT_FOUND
        # recurs even with tools_prefix/bin on PATH. It is taken from CMAKE_CXX_COMPILER (not
        # hardcoded), because the toolchain path is user/CI-specific.
        #
        # tools_prefix — the prefix whose bin/lib are needed by the freshly built tools: in a cross
        # build it is the host prefix (target tools are .exe/PE and do not run on the build machine,
        # and without host lib the dynamic linker would pick up the system libQt6Core.so.6 — the
        # same failure as described above); otherwise EXTERNAL_INSTALL_PREFIX. The library path
        # variable is determined by the host platform (CMAKE_HOST_*), not the target.
        function (_qt_ep_build_command out_var tools_prefix)
            # `cmake -E env --modify` needs its OWN --modify flag per variable — a single --modify
            # followed by two NAME=VALUE entries would silently misparse the second entry as the
            # command to execute (real risk, not just style — verified against CMake's --modify
            # syntax before shipping this).
            set(_qt_ep_build_env_args --modify "PATH=path_list_prepend:${tools_prefix}/bin")
            if (CMAKE_CXX_COMPILER)
                get_filename_component(_qt_toolchain_bin_dir "${CMAKE_CXX_COMPILER}" DIRECTORY)
                list(APPEND _qt_ep_build_env_args --modify
                     "PATH=path_list_prepend:${_qt_toolchain_bin_dir}")
            endif ()
            if (CMAKE_HOST_APPLE)
                list(APPEND _qt_ep_build_env_args --modify
                     "DYLD_LIBRARY_PATH=path_list_prepend:${tools_prefix}/lib")
            elseif (CMAKE_HOST_UNIX)
                list(APPEND _qt_ep_build_env_args --modify
                     "LD_LIBRARY_PATH=path_list_prepend:${tools_prefix}/lib")
            endif ()
            if (_qt_ep_sanitizer STREQUAL "thread")
                list(APPEND _qt_ep_build_env_args --modify
                     "LD_PRELOAD=path_list_prepend:${CMAKE_BINARY_DIR}/tsan-shims/norestart.so")
            endif ()
            set(${out_var}
                ${CMAKE_COMMAND}
                -E
                env
                ${_qt_ep_build_env_args}
                ${CMAKE_COMMAND}
                --build
                <BINARY_DIR>
                PARENT_SCOPE)
        endfunction ()

        # ---------------------------------------------------------------------------
        # Host Qt (cross only): a minimal set of modules with build tools (moc/rcc/
        # qmlcachegen/qsb/lrelease) for the build machine. No toolchain file, no
        # EXTERNAL_INSTALL_PREFIX and no sanitizers — it is a plain native build into
        # ${_qt_host_prefix}. Separate -host sources avoid a race with the target EP over
        # SOURCE_DIR.
        # ---------------------------------------------------------------------------
        function (_qt_host_module_ep module_name)
            cmake_parse_arguments(_qhm "" "" "DEPENDS;EXTRA_ARGS" ${ARGN})
            set(_qhm_cmake_args
                -DCMAKE_BUILD_TYPE=Release
                "-DCMAKE_INSTALL_PREFIX=${_qt_host_prefix}"
                "-DCMAKE_PREFIX_PATH=${_qt_host_prefix}"
                -DCMAKE_INTERPROCEDURAL_OPTIMIZATION=OFF
                -DQT_BUILD_TESTS=OFF
                -DQT_BUILD_EXAMPLES=OFF
                -DQT_BUILD_TOOLS_BY_DEFAULT=ON
                -DQT_ALLOW_SYMLINK_IN_PATHS=ON
                ${_qhm_EXTRA_ARGS})
            if (CMAKE_GENERATOR)
                list(APPEND _qhm_cmake_args "-DCMAKE_GENERATOR=${CMAKE_GENERATOR}")
            endif ()
            ep_lock_command(_qhm_lock_cmd "${_qt_host_prefix}/.qt-host.lock" ${module_name}_host_ep)
            _qt_ep_build_command(_qhm_build_cmd "${_qt_host_prefix}")
            string(TOUPPER "${module_name}" _qhm_upper)
            ep_source_hash_args(_qhm_hash_args ${module_name}_host QT_${_qhm_upper}_SHA256)
            ExternalProject_Add(
                ${module_name}_host_ep
                URL "${_qt_base_url}/${module_name}-everywhere-src-${QT_VERSION}.tar.xz"
                    ${_qhm_hash_args} DOWNLOAD_EXTRACT_TIMESTAMP ON
                SOURCE_DIR "${EP_SOURCES_DIR}/${module_name}-${QT_VERSION}-host"
                UPDATE_COMMAND ""
                CMAKE_ARGS ${_qhm_cmake_args}
                DEPENDS ${_qhm_DEPENDS}
                BUILD_COMMAND ${_qhm_build_cmd}
                INSTALL_COMMAND ${_qhm_lock_cmd} ${CMAKE_COMMAND} --install <BINARY_DIR>
                LOG_DOWNLOAD ON
                LOG_CONFIGURE ON
                LOG_BUILD ON
                LOG_INSTALL ON)
            set_property(GLOBAL APPEND PROPERTY _EP_BUILD_TARGETS ${module_name}_host_ep)
            ep_track_cmake_file(${module_name}_host_ep "${CMAKE_CURRENT_LIST_FILE}")
        endfunction ()

        if (CMAKE_CROSSCOMPILING AND NOT _qt_host_ready)
            # Host qtbase does not link against system .so of a rolling distribution (ICU/OpenSSL/
            # zlib/freetype/harfbuzz/md4c disabled), so the tools do not depend on host versions. A
            # linear DEPENDS chain gives a deterministic order and a lower peak RAM.
            _qt_host_module_ep(
                qtbase
                EXTRA_ARGS
                -DFEATURE_icu=OFF
                -DFEATURE_openssl=OFF
                -DFEATURE_system_zlib=OFF
                -DFEATURE_system_freetype=OFF
                -DFEATURE_system_harfbuzz=OFF
                -DFEATURE_system_textmarkdownreader=OFF)
            _qt_host_module_ep(qtshadertools DEPENDS qtbase_host_ep)
            # qtsvg is needed by the quick-vectorimage feature in qtdeclarative (svgtoqml,
            # Qt6QuickTools).
            _qt_host_module_ep(qtsvg DEPENDS qtshadertools_host_ep)
            _qt_host_module_ep(qtdeclarative DEPENDS qtshadertools_host_ep qtsvg_host_ep)
            # The host needs only lrelease/lupdate — without a dependency on LLVM/clang.
            _qt_host_module_ep(qttools DEPENDS qtdeclarative_host_ep EXTRA_ARGS -DFEATURE_clang=OFF)
            message(STATUS "[Qt] Building host Qt ${QT_VERSION} into ${_qt_host_prefix} "
                           "(cross: QT_HOST_PATH)")
        endif ()

        # ---------------------------------------------------------------------------
        # qtbase — Core, Gui, Network, Test, Widgets, moc/rcc/qmake etc.
        # ---------------------------------------------------------------------------
        ep_thirdparty_cmake_args(
            _qtbase_cmake_args
            # Override LTO — Common.cmake adds CMAKE_INTERPROCEDURAL_OPTIMIZATION=ON WHEN EP_LTO is
            # enabled (the default is derived from EP_ENABLE_LTO, not an unconditional ON); Qt has
            # its own QT_FEATURE_ltcg and mixing them causes linker failures with mismatched LTO
            # bytecode.
            -DCMAKE_INTERPROCEDURAL_OPTIMIZATION=OFF
            # Help Qt's configure find our EP artifacts. ep_thirdparty_cmake_args sets
            # CMAKE_FIND_ROOT_PATH via -C initial-cache, but Qt's configure also needs
            # CMAKE_PREFIX_PATH for *Config.cmake package lookups.
            "-DCMAKE_PREFIX_PATH=${EXTERNAL_INSTALL_PREFIX}"
            # Isolate Qt's dependency search to our EP prefix — prevents accidentally picking up
            # system OpenSSL/ICU when BOTH are built from source.
            -DCMAKE_FIND_USE_SYSTEM_ENVIRONMENT_PATH=OFF
            -DQT_BUILD_TESTS=OFF
            -DQT_BUILD_EXAMPLES=OFF
            -DQT_BUILD_BENCHMARKS=OFF
            # QtSql is not used. Without this, Qt picks up database clients installed on the system
            # (PostgreSQL on windows-2022: windres breaks on the space in "C:/Program Files").
            -DFEATURE_sql=OFF
            # Build moc/rcc/qmake etc.
            -DQT_BUILD_TOOLS_BY_DEFAULT=ON
            # OpenSSL: dynamically loaded at runtime (LGPL-compliant)
            -DQT_FEATURE_openssl=ON
            -DQT_FEATURE_openssl_linked=OFF
            -DINPUT_openssl=runtime
            # ICU for Unicode / string operations
            -DQT_FEATURE_icu=ON
            # zlib: use our own EP build (system_zlib=ON) instead of Qt's bundled copy — Qt's
            # bundled zlib is compiled privately into QtCore (symbols not exported), which breaks
            # linking of separately-configured addon modules that call zlib directly (qtsvg — see
            # the ZLIB hint block below). freetype/harfbuzz stay bundled; only qtbase itself uses
            # them, so no cross-module symbol-visibility problem there.
            -DQT_FEATURE_system_zlib=ON
            -DQT_FEATURE_system_freetype=OFF
            -DQT_FEATURE_system_harfbuzz=OFF
            # The build tree is reachable through a deliberate NTFS junction (C:\Users\<user>\build
            # -> D:\build); Qt's own check qt_internal_check_if_path_has_symlinks (at the start of
            # each Qt module's CMakeLists.txt) would otherwise abort configure with FATAL_ERROR,
            # treating the NTFS mount point as a symlink. The official upstream bypass is documented
            # in qtbase's cmake/QtBaseHelpers.cmake — with ON the check only prints a WARNING.
            -DQT_ALLOW_SYMLINK_IN_PATHS=ON)
        if (_qt_ep_sanitizer)
            # Qt itself is built with -fsanitize=${_qt_ep_sanitizer}; addon modules inherit it via
            # Qt6Config.
            list(APPEND _qtbase_cmake_args -DFEATURE_sanitize_${_qt_ep_sanitizer}=ON)
        endif ()
        if (_qt_ep_sanitizer AND _EP_SANITIZER_KIND STREQUAL "gnu")
            # Bundled md4c: instrumented together with Qt, whereas the newer system one (0.6) fails
            # the static_assert in qtextmarkdownimporter.cpp.
            list(APPEND _qtbase_cmake_args -DFEATURE_system_textmarkdownreader=OFF)
        endif ()
        if (_qt_ep_sanitizer STREQUAL "thread")
            # Without this, a consumer under LTO gets a copy relocation on QCoreApplication::self
            # (Qt with reduce_relocations) and crashes in the QGuiApplication constructor.
            list(APPEND _qtbase_cmake_args -DFEATURE_no_direct_extern_access=ON)
        endif ()
        list(APPEND _qtbase_cmake_args ${_qt_target_host_path_args})
        if (CMAKE_GENERATOR)
            list(APPEND _qtbase_cmake_args "-DCMAKE_GENERATOR=${CMAKE_GENERATOR}")
        endif ()
        if (CMAKE_MT)
            # CMAKE_FIND_USE_SYSTEM_ENVIRONMENT_PATH=OFF above isolates the lookup of Qt
            # DEPENDENCIES (OpenSSL/ICU) from the system PATH, but also disables CMake's internal
            # find_program(CMAKE_MT) lookup — mt.exe lives in Windows Kits, not next to cl.exe, so
            # we pass the path already resolved by the parent configure explicitly.
            list(APPEND _qtbase_cmake_args "-DCMAKE_MT=${CMAKE_MT}")
        endif ()
        if (CMAKE_HOST_APPLE)
            # The same fix as for CMAKE_MT above (Windows) —
            # CMAKE_FIND_USE_SYSTEM_ENVIRONMENT_PATH=OFF above also breaks Qt's internal
            # find_program(QT_XCRUN xcrun) in _qt_internal_execute_xcrun
            # (QtPublicAppleHelpers.cmake) — confirmed by a real CI log: "CMake Error ... Can't find
            # xcrun in PATH". find_program() does not overwrite an already set cache variable — we
            # pass the ready value directly, without widening the search to all of /usr/bin.
            list(APPEND _qtbase_cmake_args -DQT_XCRUN=/usr/bin/xcrun)
        endif ()
        if (EP_QT_ASAN)
            # MSVC STL container-annotation ABI marker ("annotate_string"/"annotate_vector") — the
            # same fix as CompilerSettings.cmake:261-262 does for the project's own code (the
            # application's sanitizer helper), applied symmetrically here to the Qt EP itself.
            # Without this the Qt EP is compiled WITH container annotations enabled, while the
            # application code is compiled WITHOUT them (CompilerSettings.cmake) -> an ABI mismatch
            # of the redzone conventions of std::string/std::vector at the Qt<->application boundary
            # (e.g. QString::toStdString() -> domain::FilePath). It shows up first as an ASan
            # container-overflow in Qt code (qstring.cpp), and with the check disabled
            # (ASAN_OPTIONS=detect_container_overflow=0) as a "cascading" double-free in completely
            # innocent, unrelated code (desynchronized shadow-memory poison bytes leak onto adjacent
            # allocations).
            list(APPEND _qtbase_cmake_args
                 "-DCMAKE_CXX_FLAGS=-D_DISABLE_STRING_ANNOTATION=1 -D_DISABLE_VECTOR_ANNOTATION=1")
            ep_clang_asan_link_flags(_qt_asan_link)
            if (MSVC)
                # /RTC1 (default of CMAKE_*_FLAGS_DEBUG) is incompatible with /fsanitize=address —
                # the same fix as CompilerSettings.cmake does for the project's own code.
                ep_remove_rtc_flags(_qt_ep_c_flags_debug "${CMAKE_C_FLAGS_DEBUG}")
                ep_remove_rtc_flags(_qt_ep_cxx_flags_debug "${CMAKE_CXX_FLAGS_DEBUG}")
                list(APPEND _qtbase_cmake_args "-DCMAKE_C_FLAGS_DEBUG=${_qt_ep_c_flags_debug}"
                     "-DCMAKE_CXX_FLAGS_DEBUG=${_qt_ep_cxx_flags_debug}")
                unset(_qt_ep_c_flags_debug)
                unset(_qt_ep_cxx_flags_debug)
            endif ()
            # The ASan runtime (clang_rt.asan_dynamic*.lib) must be linked into both the regular
            # qtbase targets and the Qt feature-detection check_cxx_source_compiles() probes without
            # PROJECT_PATH (e.g. TEST_atomicfptr) — these probes are compiled with
            # -fsanitize=address but linked directly via lld-link.exe (without the clang-cl driver,
            # which would otherwise pick up the runtime itself), so without an explicit link
            # lld-link fails with "undefined symbol: __asan_shadow_memory_dynamic_address"
            # (confirmed by CMakeConfigureLog.yaml). CMAKE_PROJECT_INCLUDE_BEFORE and
            # CMAKE_REQUIRED_LIBRARIES are NOT working channels: the first does not touch the
            # detached scratch cache of try_compile(), and Qt explicitly overwrites the second
            # (qtbase/cmake/QtFeature.cmake: qt_run_config_compile_test,
            # set(CMAKE_REQUIRED_LIBRARIES "${arg_LIBRARIES}")). CMAKE_SHARED_LINKER_FLAGS/
            # CMAKE_EXE_LINKER_FLAGS are the only pair confirmed (same log) to reach both places:
            # Common.cmake already added the parent project's ${CMAKE_SHARED_LINKER_FLAGS}/
            # ${CMAKE_EXE_LINKER_FLAGS} together with /LIBPATH: above in _qtbase_cmake_args — the
            # last -D with the same name in CMAKE_ARGS wins, so we redefine both, keeping the same
            # /LIBPATH: and adding the ASan lib + /wholearchive: thunk.
            if (_EP_ABI_FAMILY STREQUAL "MSVC")
                set(_qt_ep_asan_libpath "/LIBPATH:${EXTERNAL_INSTALL_PREFIX}/lib")
            else ()
                set(_qt_ep_asan_libpath "-L${EXTERNAL_INSTALL_PREFIX}/lib")
            endif ()
            # LINKER_FLAGS is a string tokenized on whitespace when build.ninja is generated: the
            # LLVM path on this machine contains a space ("C:/Program Files/LLVM/..."). Quoting does
            # NOT work — ExternalProject_Add passes CMAKE_ARGS on through -D on the child cmake
            # command line, and nested " inside an already quoted -D argument break it prematurely
            # (confirmed: CMake warned "Ignoring extra path from command line" on the fragments
            # "C:/Program" and "Files/LLVM/.../clang_rt..."lib""" — they split off as separate argv
            # tokens instead of staying part of the flag value). The fix is the same one
            # Common.cmake already applies to bash.exe (_EP_WINDOWS_BASH) and LibFfmpeg.cmake to
            # CC/CXX: an 8.3 short name without spaces (ep_windows_short_path, applied inside
            # ep_clang_asan_link_flags), not quotes. CMAKE_MODULE_LINKER_FLAGS is a variable
            # separate from SHARED/EXE, used by CMake to link MODULE libraries (Qt plugins:
            # sqldrivers/platforms/imageformats etc. — all via qt_internal_add_plugin());
            # reproduced: without it the plugins stayed without the instrumented runtime and failed
            # with the same undefined symbol: __asan_*. Common.cmake sets this variable only from
            # the sanitizer link flags (EP_ASAN/EP_TSAN) and never with the Qt-only ASan lib/thunk —
            # we redefine it next to SHARED/EXE.
            list(
                APPEND
                _qtbase_cmake_args
                "-DCMAKE_SHARED_LINKER_FLAGS=${_qt_ep_asan_libpath} ${CMAKE_SHARED_LINKER_FLAGS} ${_qt_asan_link}"
                "-DCMAKE_EXE_LINKER_FLAGS=${_qt_ep_asan_libpath} ${CMAKE_EXE_LINKER_FLAGS} ${_qt_asan_link}"
                "-DCMAKE_MODULE_LINKER_FLAGS=${_qt_ep_asan_libpath} ${CMAKE_MODULE_LINKER_FLAGS} ${_qt_asan_link}"
            )
            unset(_qt_ep_asan_libpath)
            unset(_qt_asan_link)
        endif ()
        if (CMAKE_LINKER)
            get_filename_component(_qt_ep_msvc_tools_dir "${CMAKE_LINKER}" DIRECTORY)
            if (EXISTS "${_qt_ep_msvc_tools_dir}/dumpbin.exe")
                # WINDOWS_EXPORT_ALL_SYMBOLS (used by Qt6QmlCompiler) needs CMAKE_NM to generate the
                # .def file via `cmake -E __create_def`. On an MSVC toolchain the equivalent is
                # dumpbin.exe (the same directory as cl.exe/link.exe/lib.exe);
                # CMAKE_FIND_USE_SYSTEM_ENVIRONMENT_PATH=OFF above likewise blocks CMake's internal
                # lookup for this tool, and the parent process does not cache it at all
                # (WINDOWS_EXPORT_ALL_SYMBOLS is not used anywhere there) — so we compute the path
                # explicitly from CMAKE_LINKER instead of passing a ready value from the parent
                # cache.
                list(APPEND _qtbase_cmake_args "-DCMAKE_NM=${_qt_ep_msvc_tools_dir}/dumpbin.exe")
            elseif (WIN32 AND CMAKE_CXX_COMPILER_FRONTEND_VARIANT STREQUAL "MSVC")
                # MSVC-ABI toolchain (MSVC or clang-cl), but dumpbin.exe was not found next to
                # CMAKE_LINKER — on clang-cl-rd/clang-cl-asan CMAKE_LINKER resolves to lld-link.exe
                # from the LLVM distribution (not VC Tools link.exe), where dumpbin.exe is absent
                # (verified empirically). CMAKE_NM stays unpassed for the EP —
                # WINDOWS_EXPORT_ALL_SYMBOLS targets (Qt6QmlCompiler) may fail with
                # CMAKE_NM-NOTFOUND; a log diagnostic instead of trying to guess the path to
                # llvm-nm.exe/llvm-dlltool.
                message(
                    STATUS
                        "[Qt] CMAKE_NM: dumpbin.exe not found next to CMAKE_LINKER (${CMAKE_LINKER}) — WINDOWS_EXPORT_ALL_SYMBOLS targets (Qt6QmlCompiler) may fail with CMAKE_NM-NOTFOUND on this toolchain"
                )
            endif ()
            unset(_qt_ep_msvc_tools_dir)
        endif ()
        # Always pass explicit EP library roots so Qt's find modules don't pick up system versions
        # and so FindWrapOpenSSLHeaders.cmake can set OPENSSL_INCLUDE_DIR. TARGET openssl_ep /
        # icu_ep is false in AUTO mode (found in EP prefix, no EP target registered), but we still
        # need the paths since our EP prefix is the source.
        if (TARGET OpenSSL::SSL OR TARGET openssl_ep)
            list(APPEND _qtbase_cmake_args "-DOPENSSL_ROOT_DIR=${EXTERNAL_INSTALL_PREFIX}"
                 "-DOPENSSL_INCLUDE_DIR=${EXTERNAL_INSTALL_PREFIX}/include")
        endif ()
        if (TARGET ICU::uc OR TARGET icu_ep)
            list(APPEND _qtbase_cmake_args "-DICU_ROOT=${EXTERNAL_INSTALL_PREFIX}"
                 "-DICU_INCLUDE_DIR=${EXTERNAL_INSTALL_PREFIX}/include")
            # Windows MinGW ICU uses short library names (icuin, icudt) instead of the standard
            # names (icui18n, icudata) that FindICU searches for first. Pre-populate the RELEASE
            # cache variables so FindICU uses them directly instead of failing to find the libs and
            # leaving ICU::i18n target undefined.
            if (_EP_PLATFORM_WINDOWS)
                list(
                    APPEND
                    _qtbase_cmake_args
                    "-DICU_I18N_LIBRARY_RELEASE=${EXTERNAL_INSTALL_PREFIX}/lib/${_EP_LIB_PREFIX}icuin${_EP_LIB_SUFFIX}"
                    "-DICU_UC_LIBRARY_RELEASE=${EXTERNAL_INSTALL_PREFIX}/lib/${_EP_LIB_PREFIX}icuuc${_EP_LIB_SUFFIX}"
                    "-DICU_DATA_LIBRARY_RELEASE=${EXTERNAL_INSTALL_PREFIX}/lib/${_EP_LIB_PREFIX}icudt${_EP_LIB_SUFFIX}"
                )
            endif ()
        endif ()
        # ZLIB: same pattern as OPENSSL_ROOT_DIR/ICU_ROOT above. Needed on qtbase_ep (system_zlib=ON
        # feature above) AND repeated as EXTRA_ARGS on the qtsvg addon module below — qtsvg calls
        # zlib's inflate()/deflate() directly and is configured as its own standalone CMake project
        # (see _qt_addon_module_ep), so it cannot see qtbase's private feature resolution and must
        # find ZLIB itself.
        set(_qt_zlib_hint_args "")
        if (TARGET Zlib::zlib OR TARGET zlib_ep)
            set(_qt_zlib_hint_args "-DZLIB_ROOT=${EXTERNAL_INSTALL_PREFIX}"
                                   "-DZLIB_INCLUDE_DIR=${EXTERNAL_INSTALL_PREFIX}/include")
            list(APPEND _qtbase_cmake_args ${_qt_zlib_hint_args})
        endif ()

        _ep_collect_deps(
            _qt_host_deps
            FOR
            qtbase
            qtbase_host_ep
            qtshadertools_host_ep
            qtsvg_host_ep
            qtdeclarative_host_ep
            qttools_host_ep)
        list(APPEND _qt_base_deps ${_qt_host_deps})
        ep_lock_command(_qtbase_lock_cmd "${EXTERNAL_INSTALL_PREFIX}/.superbuild.lock" qtbase_ep)
        _qt_ep_build_command(_qtbase_build_cmd "${_qt_tools_prefix}")
        set(_qtbase_install_cmd ${_qtbase_lock_cmd} ${CMAKE_COMMAND} --install <BINARY_DIR>)
        if (EP_HARDEN_ASAN_DLLS
            AND _EP_WINDOWS_NATIVE
            AND _EP_ABI_FAMILY STREQUAL "MSVC")
            # The same ASLR/ASan address-space collision as for icudt*.dll applies to any large
            # Qt6*d.dll in this same EXTERNAL_INSTALL_PREFIX/bin. ep_lock_command (inside
            # ep_harden_asan_dynamicbase_command) locks only THIS command — it is added as the
            # SECOND COMMAND in the same INSTALL_COMMAND list (the first, --install above, is
            # already locked separately via _qtbase_lock_cmd), because it too reads/writes the same
            # EXTERNAL_INSTALL_PREFIX/bin in parallel with other EPs (ffmpeg_ep, openssl_ep, other
            # addon modules).
            ep_harden_asan_dynamicbase_command(_qtbase_harden_cmd qtbase_ep-harden)
            list(APPEND _qtbase_install_cmd COMMAND ${_qtbase_harden_cmd})
        endif ()
        # The readiness stamp of qtbase: the last install command, under the same lock.
        ep_mark_ready_command(_qtbase_mark_cmd qtbase ${QT_VERSION})
        list(POP_FRONT _qtbase_mark_cmd)
        list(APPEND _qtbase_install_cmd COMMAND ${_qtbase_lock_cmd} ${_qtbase_mark_cmd})
        unset(_qtbase_mark_cmd)
        ep_source_hash_args(_qtbase_hash_args qtbase QT_QTBASE_SHA256)
        ExternalProject_Add(
            qtbase_ep
            URL "${_qt_base_url}/qtbase-everywhere-src-${QT_VERSION}.tar.xz" ${_qtbase_hash_args}
                DOWNLOAD_EXTRACT_TIMESTAMP ON
            SOURCE_DIR "${EP_SOURCES_DIR}/qtbase-${QT_VERSION}"
            UPDATE_COMMAND ""
            CMAKE_ARGS ${_qtbase_cmake_args}
            DEPENDS ${_qt_base_deps}
            BUILD_COMMAND ${_qtbase_build_cmd}
            INSTALL_COMMAND ${_qtbase_install_cmd}
            BUILD_BYPRODUCTS "${EXTERNAL_INSTALL_PREFIX}/lib/cmake/Qt6/Qt6Config.cmake"
            LOG_DOWNLOAD ON
            LOG_CONFIGURE ON
            LOG_BUILD ON
            LOG_INSTALL ON)
        unset(_qtbase_install_cmd)
        set_property(GLOBAL APPEND PROPERTY _EP_BUILD_TARGETS qtbase_ep)
        ep_track_cmake_file(
            qtbase_ep
            "${CMAKE_CURRENT_LIST_FILE};${CMAKE_CURRENT_LIST_DIR}/ClangClAsanRuntime.cmake;${CMAKE_CURRENT_LIST_DIR}/EpWindowsPath.cmake"
        )

        # ---------------------------------------------------------------------------
        # Remaining modules — each is a standalone Qt "addon" build against the qtbase_ep install
        # above (found via CMAKE_PREFIX_PATH), same shared EXTERNAL_INSTALL_PREFIX.
        # ---------------------------------------------------------------------------
        function (_qt_addon_module_ep module_name)
            cmake_parse_arguments(_qam "" "" "DEPENDS;EXTRA_ARGS;PATCH_COMMAND" ${ARGN})
            ep_thirdparty_cmake_args(
                _qam_cmake_args
                -DCMAKE_INTERPROCEDURAL_OPTIMIZATION=OFF
                "-DCMAKE_PREFIX_PATH=${EXTERNAL_INSTALL_PREFIX}"
                -DCMAKE_FIND_USE_SYSTEM_ENVIRONMENT_PATH=OFF
                -DQT_BUILD_TESTS=OFF
                -DQT_BUILD_EXAMPLES=OFF
                # The same fix as for qtbase_ep above: the build tree is reachable through a
                # deliberate NTFS junction (C:\Users\<user>\build -> D:\build);
                # qt_internal_check_if_path_has_symlinks at the start of the CMakeLists.txt of EVERY
                # addon module would otherwise abort configure with FATAL_ERROR. The official
                # upstream bypass is qtbase's cmake/QtBaseHelpers.cmake.
                -DQT_ALLOW_SYMLINK_IN_PATHS=ON
                ${_qam_EXTRA_ARGS})
            list(APPEND _qam_cmake_args ${_qt_target_host_path_args})
            if (CMAKE_HOST_APPLE)
                # The tools of an addon module (qmltyperegistrar, qsb, ...) are linked against the
                # qtbase frameworks and run during the build through /bin/sh, which drops
                # DYLD_LIBRARY_PATH (SIP) and does not use it for frameworks anyway: without an
                # rpath to the prefix they abort with "Library not loaded: @rpath/QtCore.framework".
                # Qt computes the rpath of its own targets (qt_apply_rpaths) from QT_EXTRA_RPATHS
                # and ignores CMAKE_BUILD_RPATH, so the tools of the build tree use the install
                # rpath, which then holds the prefix.
                list(APPEND _qam_cmake_args "-DQT_EXTRA_RPATHS=${EXTERNAL_INSTALL_PREFIX}/lib"
                     -DCMAKE_BUILD_WITH_INSTALL_RPATH=ON)
            endif ()
            if (CMAKE_CROSSCOMPILING)
                # The toolchain overrides CMAKE_FIND_ROOT_PATH from the -C initial-cache, so
                # find_package(Qt6) does not see the target prefix; qt.toolchain.cmake (chainload)
                # adds it itself.
                list(
                    APPEND
                    _qam_cmake_args
                    "-DCMAKE_TOOLCHAIN_FILE=${EXTERNAL_INSTALL_PREFIX}/lib/cmake/Qt6/qt.toolchain.cmake"
                )
            endif ()
            if (module_name STREQUAL "qtdeclarative" AND MSVC)
                # Workaround (MSVC only; every other toolchain builds qtdeclarative with PCH, which is
                # much faster; do not touch qtshadertools/qtsvg/qttools — they already build fine
                # with PCH): MSVC+dumpbin `cmake -E __create_def` (the .def generator for
                # WINDOWS_EXPORT_ALL_SYMBOLS, needed via CMAKE_NM above for Qt6QmlCompiler) cannot
                # unambiguously resolve the identical mangled PCH marker _PchSym_... that occurs in
                # TWO different .obj files (QmlToolingSettingsPrivate and QmlCompiler, both linked
                # into Qt6QmlCompiler.dll) — it writes a corrupt `__` entry into the .def and
                # linking fails with LNK2001/LNK1120; PCH is disabled only for qtdeclarative until
                # further investigation or a newer CMake version.
                list(APPEND _qam_cmake_args "-DBUILD_WITH_PCH=OFF")
            endif ()
            set(_qam_extra_ep_args)
            if ((module_name STREQUAL "qtdeclarative" OR module_name STREQUAL "qttools") AND WIN32)
                # Windows MAX_PATH (260) workaround, only for qtdeclarative_ep/qttools_ep: AUTOMOC
                # puts the per-TU .moc into "<BINARY_DIR>/src/quickcontrols/<style>/impl/
                # qtquickcontrols2<style>styleimplplugin_autogen/include/
                # qtquickcontrols2<style>styleimplplugin_QtQuickControls2<Style>StyleImplPlugin.moc"
                # (qtdeclarative) — the same class of bug reproduces for qttools_ep (Designer
                # target: AUTOGEN hash subdirectory + a relative include to shared/qtgradienteditor
                # through a long "../../.." chain -> "path too long" on clang-cl-asan because of the
                # extra prefix length qttools_ep-prefix/src/qttools_ep-build). BINARY_DIR always
                # keeps the plain, readable preset name (no hashes or abbreviations). The system
                # HKLM FileSystem\LongPathsEnabled=1 empirically does NOT help by itself: the build
                # tree is reachable through an NTFS junction ($env:USERPROFILE\build), and the Long
                # Path API treats junctions inconsistently. So the junction is resolved to the real
                # physical path (file(REAL_PATH), CMake >= 3.19; the project requires 3.28) and
                # BINARY_DIR is built from it: the physical path removes the unpredictable Long Path
                # API behavior with junctions without losing the readability of the preset name. If
                # there is no junction (the path is already physical) this is a no-op, the value
                # equals CMAKE_BINARY_DIR. If the length is still right at 260, this is an accepted
                # risk, with no FATAL_ERROR and no blocking of configure. The subdirectory name is
                # short — NOT the full ${module_name}: measured with PowerShell, the deepest path of
                # the fluentwinui3 style with "_ep_qtd_build" on the clang-cl ASan preset was
                # EXACTLY 260 characters — right at MAX_PATH; with a preset name 5 characters
                # shorter ("-asan") only 255. That difference consumed the margin, so the shortened
                # length is itself part of the fix, not just readability — hence the
                # single-character abbreviation (10+ characters of margin) instead of "qtd"/"qtt".
                if (module_name STREQUAL "qtdeclarative")
                    set(_qt_qtd_short_name "d")
                else ()
                    set(_qt_qtd_short_name "t")
                endif ()
                file(REAL_PATH "${CMAKE_BINARY_DIR}" _qt_qtd_real_binary_dir)
                if (NOT _qt_qtd_real_binary_dir STREQUAL CMAKE_BINARY_DIR)
                    message(
                        STATUS
                            "[Qt] ${module_name}_ep: resolved junction ${CMAKE_BINARY_DIR} -> ${_qt_qtd_real_binary_dir}"
                    )
                endif ()
                list(APPEND _qam_extra_ep_args BINARY_DIR
                     "${_qt_qtd_real_binary_dir}/_ep_${_qt_qtd_short_name}_build")
                unset(_qt_qtd_real_binary_dir)
                unset(_qt_qtd_short_name)
            endif ()
            if (CMAKE_GENERATOR)
                list(APPEND _qam_cmake_args "-DCMAKE_GENERATOR=${CMAKE_GENERATOR}")
            endif ()
            if (CMAKE_MT)
                # The same fix as for qtbase_ep above: CMAKE_FIND_USE_SYSTEM_ENVIRONMENT_PATH=OFF
                # also disables the internal find_program(CMAKE_MT) lookup, pass it explicitly.
                list(APPEND _qam_cmake_args "-DCMAKE_MT=${CMAKE_MT}")
            endif ()
            if (EP_QT_ASAN)
                ep_clang_asan_link_flags(_qt_asan_link)
                if (MSVC)
                    # The same fix as for qtbase_ep above.
                    ep_remove_rtc_flags(_qt_ep_c_flags_debug "${CMAKE_C_FLAGS_DEBUG}")
                    ep_remove_rtc_flags(_qt_ep_cxx_flags_debug "${CMAKE_CXX_FLAGS_DEBUG}")
                    list(APPEND _qam_cmake_args "-DCMAKE_C_FLAGS_DEBUG=${_qt_ep_c_flags_debug}"
                         "-DCMAKE_CXX_FLAGS_DEBUG=${_qt_ep_cxx_flags_debug}")
                    unset(_qt_ep_c_flags_debug)
                    unset(_qt_ep_cxx_flags_debug)
                endif ()
                # The same fix as for qtbase_ep above (the full explanation of why
                # CMAKE_SHARED_LINKER_FLAGS/CMAKE_EXE_LINKER_FLAGS and not
                # CMAKE_PROJECT_INCLUDE_BEFORE or CMAKE_REQUIRED_LIBRARIES is there): each addon Qt
                # EP also has its own check_cxx_source_compiles() probes without a nested project().
                if (_EP_ABI_FAMILY STREQUAL "MSVC")
                    set(_qt_ep_asan_libpath "/LIBPATH:${EXTERNAL_INSTALL_PREFIX}/lib")
                else ()
                    set(_qt_ep_asan_libpath "-L${EXTERNAL_INSTALL_PREFIX}/lib")
                endif ()
                # CMAKE_MODULE_LINKER_FLAGS — the same fix as for qtbase_ep above (the full
                # explanation is there): addon modules (qtdeclarative/qttools/qtsvg) also have their
                # own MODULE plugins (QML plugins, image format plugins).
                list(
                    APPEND
                    _qam_cmake_args
                    "-DCMAKE_SHARED_LINKER_FLAGS=${_qt_ep_asan_libpath} ${CMAKE_SHARED_LINKER_FLAGS} ${_qt_asan_link}"
                    "-DCMAKE_EXE_LINKER_FLAGS=${_qt_ep_asan_libpath} ${CMAKE_EXE_LINKER_FLAGS} ${_qt_asan_link}"
                    "-DCMAKE_MODULE_LINKER_FLAGS=${_qt_ep_asan_libpath} ${CMAKE_MODULE_LINKER_FLAGS} ${_qt_asan_link}"
                )
                unset(_qt_ep_asan_libpath)
                unset(_qt_asan_link)
            endif ()
            if (CMAKE_LINKER)
                get_filename_component(_qt_ep_msvc_tools_dir "${CMAKE_LINKER}" DIRECTORY)
                if (EXISTS "${_qt_ep_msvc_tools_dir}/dumpbin.exe")
                    # The same fix as for qtbase_ep above: WINDOWS_EXPORT_ALL_SYMBOLS
                    # (Qt6QmlCompiler in qtdeclarative_ep) needs CMAKE_NM for `cmake -E
                    # __create_def`; on an MSVC toolchain the equivalent is dumpbin.exe next to
                    # link.exe/lib.exe. The parent cache does not contain CMAKE_NM
                    # (WINDOWS_EXPORT_ALL_SYMBOLS is not used there), so we compute it from
                    # CMAKE_LINKER.
                    list(APPEND _qam_cmake_args "-DCMAKE_NM=${_qt_ep_msvc_tools_dir}/dumpbin.exe")
                elseif (WIN32 AND CMAKE_CXX_COMPILER_FRONTEND_VARIANT STREQUAL "MSVC")
                    # The same fix as for qtbase_ep above: on clang-cl-rd/clang-cl-asan CMAKE_LINKER
                    # resolves to lld-link.exe (LLVM), where dumpbin.exe is absent (verified
                    # empirically) — a log diagnostic instead of a silent CMAKE_NM-NOTFOUND.
                    message(
                        STATUS
                            "[Qt] CMAKE_NM: dumpbin.exe not found next to CMAKE_LINKER (${CMAKE_LINKER}) — WINDOWS_EXPORT_ALL_SYMBOLS targets (Qt6QmlCompiler) may fail with CMAKE_NM-NOTFOUND on this toolchain"
                    )
                endif ()
                unset(_qt_ep_msvc_tools_dir)
            endif ()
            ep_lock_command(_qam_lock_cmd "${EXTERNAL_INSTALL_PREFIX}/.superbuild.lock"
                            ${module_name}_ep)
            _qt_ep_build_command(_qam_build_cmd "${_qt_tools_prefix}")
            set(_qam_patch_ep_args)
            if (_qam_PATCH_COMMAND)
                list(APPEND _qam_patch_ep_args PATCH_COMMAND ${_qam_PATCH_COMMAND})
            endif ()
            set(_qam_install_cmd ${_qam_lock_cmd} ${CMAKE_COMMAND} --install <BINARY_DIR>)
            if (EP_HARDEN_ASAN_DLLS
                AND _EP_WINDOWS_NATIVE
                AND _EP_ABI_FAMILY STREQUAL "MSVC")
                # The same ASLR/ASan collision as in qtbase_ep above; each addon module adds its own
                # Qt6*d.dll to the same EXTERNAL_INSTALL_PREFIX/bin (the same risk as in qtbase_ep
                # above — the second COMMAND in the same INSTALL_COMMAND needs its own lock prefix).
                ep_harden_asan_dynamicbase_command(_qam_harden_cmd ${module_name}_ep-harden)
                list(APPEND _qam_install_cmd COMMAND ${_qam_harden_cmd})
            endif ()
            # The readiness stamp of the module: the last install command, under the same lock.
            ep_mark_ready_command(_qam_mark_cmd ${module_name} ${QT_VERSION})
            list(POP_FRONT _qam_mark_cmd)
            list(APPEND _qam_install_cmd COMMAND ${_qam_lock_cmd} ${_qam_mark_cmd})
            string(TOUPPER "${module_name}" _qam_upper)
            ep_source_hash_args(_qam_hash_args ${module_name} QT_${_qam_upper}_SHA256)
            ExternalProject_Add(
                ${module_name}_ep
                URL "${_qt_base_url}/${module_name}-everywhere-src-${QT_VERSION}.tar.xz"
                    ${_qam_hash_args} DOWNLOAD_EXTRACT_TIMESTAMP ON
                SOURCE_DIR "${EP_SOURCES_DIR}/${module_name}-${QT_VERSION}"
                UPDATE_COMMAND "" ${_qam_extra_ep_args} ${_qam_patch_ep_args}
                CMAKE_ARGS ${_qam_cmake_args}
                DEPENDS qtbase_ep ${_qam_DEPENDS}
                BUILD_COMMAND ${_qam_build_cmd}
                INSTALL_COMMAND ${_qam_install_cmd}
                LOG_DOWNLOAD ON
                LOG_CONFIGURE ON
                LOG_BUILD ON
                LOG_INSTALL ON)
            set_property(GLOBAL APPEND PROPERTY _EP_BUILD_TARGETS ${module_name}_ep)
            ep_track_cmake_file(
                ${module_name}_ep
                "${CMAKE_CURRENT_LIST_FILE};${CMAKE_CURRENT_LIST_DIR}/ClangClAsanRuntime.cmake;${CMAKE_CURRENT_LIST_DIR}/EpWindowsPath.cmake"
            )
        endfunction ()

        _qt_addon_module_ep(qtshadertools)
        # The application forces the Basic Quick Controls style, so the other styles (and
        # Particles, which no QML imports) are not built.
        _qt_addon_module_ep(
            qtdeclarative
            DEPENDS
            qtshadertools_ep
            EXTRA_ARGS
            -DQT_BUILD_TOOLS_BY_DEFAULT=ON
            -DFEATURE_quickcontrols2_fusion=OFF
            -DFEATURE_quickcontrols2_imagine=OFF
            -DFEATURE_quickcontrols2_material=OFF
            -DFEATURE_quickcontrols2_universal=OFF
            -DFEATURE_quickcontrols2_stylekit=OFF
            -DFEATURE_quickcontrols2_ios=OFF
            -DFEATURE_quick_particles=OFF)
        # PATCH_COMMAND mutates the SHARED EP_SOURCES_DIR/qttools-${QT_VERSION} (the same class of
        # race as for ffmpeg_ep/sqlite_ep/lame_ep above) — fixes an upstream bug in Qt 6.11.2:
        # src/linguist/shared/releasehelper.h uses std::vector without #include <vector>, fails only
        # under libc++ (llvm-mingw), details in patch_qttools_missing_vector_include.cmake. The
        # second COMMAND — the same class of bug in Qt 6.12.0: bundled qlitehtml
        # (src/assistant/qlitehtml) calls atoi/atof/strtol without #include <cstdlib>, details in
        # patch_qlitehtml_missing_cstdlib_include.cmake.
        ep_lock_command(_qttools_src_lock_cmd "${EP_SOURCES_DIR}/.sources.lock" qttools_ep-patch)
        ep_lock_command(_qttools_src_lock_cmd2 "${EP_SOURCES_DIR}/.sources.lock" qttools_ep-patch2)
        ep_lock_command(_qttools_src_lock_cmd3 "${EP_SOURCES_DIR}/.sources.lock" qttools_ep-patch3)
        set(_qttools_extra_args -DQT_BUILD_TOOLS_BY_DEFAULT=ON)
        if (_EP_ABI_FAMILY STREQUAL "MSVC")
            # Designer (src/designer/src/components/lib) reproduced on msvc-rd: cl.exe "fatal error
            # C1076: compiler limit: internal heap limit reached" with PCH enabled — the standard
            # MSVC fix for this error code (documented by Microsoft) is to raise the PCH memory
            # limit via /Zm (default 100 MB units). Adding /EHsc to this same -DCMAKE_CXX_FLAGS does
            # not reach the bundled litehtml target (root cause unknown — somewhere between
            # ExternalProject CMAKE_ARGS and the actual CMakeCache.txt the token "/EHsc" is lost,
            # only "/Zm200" remains); the exceptions fix is a separate patch of litehtml's own
            # CMakeLists.txt below (patch_qlitehtml_missing_exceptions_flag.cmake). The shared EP
            # flags (sanitizer flags under EP_ASAN, empty otherwise, incl. EP_QT_ASAN) are merged in
            # front of /Zm200 so this -D does not drop them.
            ep_ep_lang_flags(_qttools_cxx_base CXX)
            ep_join_flags(_qttools_cxx_flags "${_qttools_cxx_base}" "/Zm200")
            list(APPEND _qttools_extra_args "-DCMAKE_CXX_FLAGS=${_qttools_cxx_flags}")
            unset(_qttools_cxx_base)
            unset(_qttools_cxx_flags)
        endif ()
        # From Qt Tools the project needs only LinguistTools (lrelease/lupdate, required by
        # find_package and the readiness check); windeployqt/macdeployqt come from qtbase. The GUI
        # tools (Designer, Assistant, pixeltool) and the font/keymap generators are not used, and
        # Designer is the heaviest part of the module. FEATURE_linguist also builds the Qt Linguist
        # application (Widgets and Quick are present): it has no separate switch.
        # qtdeclarative comes first: without Qt6 QmlPrivate lupdate is built unable to read .qml.
        list(
            APPEND
            _qttools_extra_args
            -DFEATURE_designer=OFF
            -DFEATURE_assistant=OFF
            -DFEATURE_linguist=ON
            -DFEATURE_pixeltool=OFF
            -DFEATURE_distancefieldgenerator=OFF
            -DFEATURE_kmap2qmap=OFF)
        _qt_addon_module_ep(
            qttools
            DEPENDS
            qtdeclarative_ep
            EXTRA_ARGS
            ${_qttools_extra_args}
            PATCH_COMMAND
            ${_qttools_src_lock_cmd}
            ${CMAKE_COMMAND}
            -DQTTOOLS_SRC_DIR=<SOURCE_DIR>
            -P
            "${DEPS_BUILD_DIR}/patches/qt/patch_qttools_missing_vector_include.cmake"
            COMMAND
            ${_qttools_src_lock_cmd2}
            ${CMAKE_COMMAND}
            -DQTTOOLS_SRC_DIR=<SOURCE_DIR>
            -P
            "${DEPS_BUILD_DIR}/patches/qt/patch_qlitehtml_missing_cstdlib_include.cmake"
            COMMAND
            ${_qttools_src_lock_cmd3}
            ${CMAKE_COMMAND}
            -DQTTOOLS_SRC_DIR=<SOURCE_DIR>
            -P
            "${DEPS_BUILD_DIR}/patches/qt/patch_qlitehtml_missing_exceptions_flag.cmake")
        unset(_qttools_src_lock_cmd3)
        unset(_qttools_src_lock_cmd)
        unset(_qttools_src_lock_cmd2)
        unset(_qttools_extra_args)
        _qt_addon_module_ep(qtsvg EXTRA_ARGS -DQT_FEATURE_system_zlib=ON ${_qt_zlib_hint_args})

        set(EP_THIRDPARTY_BOOTSTRAP_REASON
            "Qt ${QT_VERSION} (QT_SOURCE=BUILD) not yet installed under ${EXTERNAL_INSTALL_PREFIX}")
        string(REPLACE ";" "|" _qt_hint_dirs_piped "${_EP_HINT_DIRS}")
        set(_qt_ready_host_args "")
        if (CMAKE_CROSSCOMPILING)
            # The host pair checks LinguistTools (lrelease), so it is removed from the target set.
            list(REMOVE_ITEM _qt_probe_components LinguistTools)
            set(_qt_ready_host_args "-DEP_QT_HOST_PREFIX=${_qt_host_prefix}"
                                    "-DEP_QT_HOST_COMPONENTS=${_qt_host_probe_components_piped}")
            string(APPEND EP_THIRDPARTY_BOOTSTRAP_REASON " (host Qt: ${_qt_host_prefix})")
        endif ()
        string(REPLACE ";" "|" _qt_probe_components_piped "${_qt_probe_components}")
        set(EP_THIRDPARTY_READY_CHECK_COMMAND
            ${CMAKE_COMMAND} -DEP_QT_VERSION=${QT_VERSION}
            "-DEP_QT_PREFIXES=${_qt_hint_dirs_piped}"
            "-DEP_QT_COMPONENTS=${_qt_probe_components_piped}" ${_qt_ready_host_args} -P
            "${CMAKE_CURRENT_LIST_DIR}/EpQtReadinessCheck.cmake")
        unset(_qt_hint_dirs_piped)
        unset(_qt_probe_components_piped)

        unset(_qt_minor_version)
        unset(_qt_base_url)
        unset(_qt_base_deps)
        unset(_qtbase_cmake_args)
        unset(_qt_zlib_hint_args)
        unset(_qtbase_lock_cmd)
        unset(_qtbase_harden_cmd)
        unset(_qtbase_build_cmd)
        unset(_qt_probe_components)
        unset(_qt_host_prefix)
        unset(_qt_host_ready)
        unset(_qt_tools_prefix)
        unset(_qt_host_probe_components)
        unset(_qt_host_probe_components_piped)
        unset(_qt_host_check_lock)
        unset(_qt_host_rc)
        unset(_qt_host_err)
        unset(_qt_host_deps)
        unset(_qt_target_host_path_args)
        unset(_qt_ready_host_args)
        unset(_qt_components_runtime)
        unset(_qt_components_test)
        unset(_qt_src)
        return()
    endif ()
endif ()

# ---------------------------------------------------------------------------
# Windows: auto-detection of an installed Qt (Qt Online Installer layout) — complements the standard
# find_package search (CMAKE_PREFIX_PATH/registry/PATH) with a candidate from
# QT_WINDOWS_SEARCH_ROOT, does not replace it. _qt_extra_hints stays empty outside Windows —
# SYSTEM/AUTO behavior on Linux/macOS is unchanged. AND NOT _qt_ep_ready — on a tree that came from
# the BUILD branch above with Qt already ready (the readiness probe found it under _EP_HINT_DIRS),
# the system kit from C:/Qt must neither affect resolution (it loses to the cached Qt6_DIR anyway)
# nor print a misleading "[Qt] Windows auto-search: ..." for a tree that is already resolved.
# ---------------------------------------------------------------------------
set(QT_WINDOWS_SEARCH_ROOT
    "C:/Qt"
    CACHE PATH "Root for searching installed Qt versions on Windows (Qt Online Installer layout)")
set(_qt_extra_hints "")
if (_EP_WINDOWS_NATIVE AND NOT _qt_ep_ready)
    include("${CMAKE_CURRENT_LIST_DIR}/EpQtWindowsSearch.cmake")
    ep_windows_qt_kit_for_abi(_qt_windows_kit "${_EP_ABI_FAMILY}" "${CMAKE_CXX_COMPILER_ID}")
    ep_find_windows_qt_prefix(_qt_windows_prefix _qt_windows_version "${QT_WINDOWS_SEARCH_ROOT}"
                              "${_qt_windows_kit}")
    if (_qt_windows_prefix)
        set(_qt_extra_hints "${_qt_windows_prefix}")
        message(STATUS "[Qt] Windows auto-search: Qt ${_qt_windows_version} (${_qt_windows_kit}) "
                       "found in ${QT_WINDOWS_SEARCH_ROOT}")
    endif ()
    unset(_qt_windows_kit)
    unset(_qt_windows_prefix)
    unset(_qt_windows_version)
endif ()

# The official Qt Debug binaries (Qt6Cored.dll etc. — the Qt CMake config automatically selects them
# on MSVC-ABI Debug third-party, -DCMAKE_BUILD_TYPE=Debug) are built by the Qt team against
# ucrtbased.dll/MSVCP140D.dll (/MDd) — incompatible with CMAKE_MSVC_RUNTIME_LIBRARY=MultiThreadedDLL
# (/MD, WindowsClangCl.cmake/WindowsMSVC.cmake), which applies to ALL our code regardless of
# CMAKE_BUILD_TYPE. Mixing /MD and /MDd in one process is undefined behavior (separate CRT heaps);
# reproduced: "AddressSanitizer: attempting free on address which was not malloc()-ed" in
# gui_tests.exe/audio_pipeline_tests.exe/theme_tests.exe (all link Qt6Core), the stack leads through
# ucrtbased.dll before main(). The fix is CMAKE_MAP_IMPORTED_CONFIG_DEBUG, NARROWED to the duration
# of the REAL consuming find_package below (SYSTEM/AUTO) — NOT to the readiness probe at the start
# of the file: the probe only checks the presence/version of Qt and links nothing itself, but it
# recursively pulls in dependencies (e.g. Qt6CoreTools -> Qt6::windeployqt), and if the mapping is
# active during the probe, it gets baked into the properties of these imported targets forever —
# reproduced: "IMPORTED_LOCATION not set for imported target Qt6::windeployqt" in the Generate phase
# when qtbase is already installed but the other Qt modules are not yet. A global application
# (deps-build/toolchains/*.cmake) is not suitable either: it breaks our OWN SuperBuild IMPORTED
# targets (ICU::uc, mp3lame::mp3lame, Opus::opus, Vorbis::vorbis — they have no per-config _RELEASE
# properties, only the plain IMPORTED_LOCATION/IMPORTED_IMPLIB, so a global Debug->Release mapping
# broke exactly them with "IMPORTED_IMPLIB not set for imported target ... configuration Debug" —
# reproduced).
#
# MSVC / non-MSVC branching: inside this same window find_package(Qt6) transitively pulls in
# FindWrapOpenGL.cmake -> FindOpenGL.cmake, which creates OpenGL::OpenGL/OpenGL::GLX as UNKNOWN
# IMPORTED WITHOUT per-config properties — only a suffix-less IMPORTED_LOCATION. A bare "Release"
# makes CMake look for IMPORTED_LOCATION_RELEASE on these targets, not find it and consider them not
# found (documented semantics of CMAKE_MAP_IMPORTED_CONFIG_<CONFIG> since CMake 3.8: an empty list
# element means fallback to the config-independent IMPORTED_LOCATION). On the MSVC ABI (MSVC,
# clang-cl) we keep the bare "Release" — it is a deliberate loud guard against mixing /MD and /MDd
# runtimes (see the comment above); on the other toolchains there is no separate Debug CRT, so there
# is nothing to guard and the fallback is safe.
if (MSVC)
    set(CMAKE_MAP_IMPORTED_CONFIG_DEBUG "Release")
else ()
    set(CMAKE_MAP_IMPORTED_CONFIG_DEBUG "Release;")
endif ()

# ---------------------------------------------------------------------------
# SYSTEM — find system Qt, fail immediately if not present
# ---------------------------------------------------------------------------
if (_qt_src STREQUAL "SYSTEM")
    find_package(Qt6 ${QT_MIN_VERSION} REQUIRED HINTS ${_qt_extra_hints}
                 COMPONENTS ${_qt_components_runtime})
    if (EP_BUILD_TESTS)
        find_package(Qt6 ${QT_MIN_VERSION} REQUIRED HINTS ${_qt_extra_hints}
                     COMPONENTS ${_qt_components_test})
    endif ()
    message(STATUS "[Qt] SYSTEM: ${Qt6_VERSION} (${Qt6Core_DIR})")

    # ---------------------------------------------------------------------------
    # AUTO — search EP prefix first, then system paths; human-readable error on miss
    # ---------------------------------------------------------------------------
else ()
    find_package(
        Qt6
        ${QT_MIN_VERSION}
        QUIET
        CONFIG
        HINTS
        ${_EP_HINT_DIRS}
        ${_qt_extra_hints}
        COMPONENTS ${_qt_components_runtime})
    if (NOT Qt6_FOUND)
        message(
            FATAL_ERROR
                "[Qt] Qt6 >= ${QT_MIN_VERSION} not found.\n"
                "  On Linux  : sudo apt install qt6-base-dev qt6-declarative-dev "
                "qt6-tools-dev qt6-tools-dev-tools\n"
                "  On Windows: -DQt6_DIR=C:/Qt/6.x.x/mingw_64/lib/cmake/Qt6 "
                "(or -DQT_WINDOWS_SEARCH_ROOT=<root> for auto-search)\n"
                "  On macOS  : brew install qt  or"
                "  -DQt6_DIR=/opt/homebrew/opt/qt/lib/cmake/Qt6\n"
                "  To build  : cmake -DSUPERBUILD=ON -DQT_SOURCE=BUILD\n"
                "  To skip   : -DQT_SOURCE=OFF  (disables GUI)")
    endif ()
    if (EP_BUILD_TESTS)
        find_package(
            Qt6
            ${QT_MIN_VERSION}
            QUIET
            CONFIG
            HINTS
            ${_EP_HINT_DIRS}
            ${_qt_extra_hints}
            COMPONENTS ${_qt_components_test})
    endif ()
    message(STATUS "[Qt] AUTO: ${Qt6_VERSION} (${Qt6Core_DIR})")
endif ()
unset(_qt_extra_hints)
unset(CMAKE_MAP_IMPORTED_CONFIG_DEBUG)

# ---------------------------------------------------------------------------
# Post-processing: mark Qt headers as SYSTEM so clang-tidy skips them. (zero-warning policy — Qt
# headers generate many warnings we cannot fix) Sets INTERFACE_SYSTEM_INCLUDE_DIRECTORIES alongside
# INTERFACE_INCLUDE_DIRECTORIES; both properties are kept so the normal compiler -I path is also
# preserved.
# ---------------------------------------------------------------------------
if (Qt6_FOUND)
    set(_qt_all_components ${_qt_components_runtime} ${_qt_components_test})
    foreach (_qt_comp IN LISTS _qt_all_components)
        if (TARGET Qt6::${_qt_comp})
            get_target_property(_qt_inc Qt6::${_qt_comp} INTERFACE_INCLUDE_DIRECTORIES)
            if (_qt_inc)
                set_target_properties(Qt6::${_qt_comp}
                                      PROPERTIES INTERFACE_SYSTEM_INCLUDE_DIRECTORIES "${_qt_inc}")
            endif ()
        endif ()
    endforeach ()
    unset(_qt_all_components)
    unset(_qt_comp)
    unset(_qt_inc)
endif ()

unset(_qt_components_runtime)
unset(_qt_components_test)
unset(_qt_src)
