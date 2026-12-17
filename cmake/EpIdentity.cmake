# deps-build/cmake/EpIdentity.cmake
#
# Pure identity/policy functions for third-party recipes. No top-level code, safe to include from
# `cmake -P` scripts and tests (include_guard(GLOBAL)).
#
# The module is part of the graph's `common_files` (ep-graph-generate.cmake): it holds the sanitizer
# flag literals of third-party builds (ep_compute_sanitizer_flags). Editing ANY function here - not
# only the flags, also ep_source_pin_status, ep_format_toolchain_id or the marker parser - changes
# the hash of every node and rebuilds every EP. New functions that do not affect EP arguments
# (dp-03/dp-04) therefore go into other modules.

include_guard(GLOBAL)

# ---------------------------------------------------------------------------
# ep_source_pin_status(<out_var> <value> <verify_sources>)
#
# Classifies a source pin (SHA256 or git commit): OK   - the pin is set and is not "TODO"; SKIP -
# the pin is "TODO" or empty and verify_sources is OFF (the caller warns and goes on); FAIL - the
# pin is "TODO" or empty and verify_sources is ON (the caller must stop).
# ---------------------------------------------------------------------------
function (ep_source_pin_status out_var value verify_sources)
    if (NOT "${value}" STREQUAL "" AND NOT "${value}" STREQUAL "TODO")
        set(_status OK)
    elseif (verify_sources)
        set(_status FAIL)
    else ()
        set(_status SKIP)
    endif ()
    set(${out_var}
        "${_status}"
        PARENT_SCOPE)
endfunction ()

# ---------------------------------------------------------------------------
# ep_compute_sanitizer_marker(<out> TSAN <bool> QT_ASAN <bool> ASAN <bool>)
#
# Pure function: sanitizer marker of the third-party tree - none, asan, tsan or asanqt. ASAN is
# optional (absent = OFF). Illegal combinations join the parts in the fixed order asan, asanqt, tsan
# (so asanqt-tsan stays as before); configure rejects them before such a value can be used.
# ---------------------------------------------------------------------------
function (ep_compute_sanitizer_marker out)
    # Empty flag values are a regular input; NEW stops cmake_parse_arguments from warning.
    cmake_policy(PUSH)
    if (POLICY CMP0174)
        cmake_policy(SET CMP0174 NEW)
    endif ()
    cmake_parse_arguments(PARSE_ARGV 1 _ep_sm "" "TSAN;QT_ASAN;ASAN" "")
    cmake_policy(POP)
    set(_parts "")
    if (_ep_sm_ASAN)
        list(APPEND _parts asan)
    endif ()
    if (_ep_sm_QT_ASAN)
        list(APPEND _parts asanqt)
    endif ()
    if (_ep_sm_TSAN)
        list(APPEND _parts tsan)
    endif ()
    if (_parts)
        list(JOIN _parts "-" _marker)
    else ()
        set(_marker none)
    endif ()
    set(${out}
        "${_marker}"
        PARENT_SCOPE)
endfunction ()

# ---------------------------------------------------------------------------
# ep_sanitizer_for_toolchain(<out> <marker>)
#
# Pure function: the sanitizer the toolchain classifier and the prefix check see. tsan and asan pass
# through; asanqt (EP_QT_ASAN, MSVC-ABI Qt only) and every mixed marker map to none.
# ---------------------------------------------------------------------------
function (ep_sanitizer_for_toolchain out marker)
    if ("${marker}" STREQUAL "tsan" OR "${marker}" STREQUAL "asan")
        set(${out}
            "${marker}"
            PARENT_SCOPE)
    else ()
        set(${out}
            none
            PARENT_SCOPE)
    endif ()
endfunction ()

# ---------------------------------------------------------------------------
# ep_sanitizer_toolchain_kind(<out_kind> <out_error> <sanitizer> <system_name> <compiler_id>
# <frontend_variant> <abi_family> <crosscompiling>)
#
# Pure function: classifies the toolchain for the requested sanitizer (none, tsan or asan; any other
# value is a FATAL_ERROR - the caller maps markers with ep_sanitizer_for_toolchain). out_kind is one
# of none, gnu, apple-clang, clang-cl, llvm-mingw; on error it is empty and out_error holds the text.
# none returns none before any other input is looked at. tsan accepts only native Linux with GNU or
# Clang (kind gnu). asan follows the toolchain table of the sanitizer design (D1).
# ---------------------------------------------------------------------------
function (
    ep_sanitizer_toolchain_kind
    out_kind
    out_error
    sanitizer
    system_name
    compiler_id
    frontend_variant
    abi_family
    crosscompiling)
    set(${out_kind}
        ""
        PARENT_SCOPE)
    set(${out_error}
        ""
        PARENT_SCOPE)
    if (NOT "${sanitizer}" MATCHES "^(none|tsan|asan)$")
        message(
            FATAL_ERROR
                "ep_sanitizer_toolchain_kind: sanitizer='${sanitizer}' is outside none|tsan|asan")
    endif ()
    if ("${sanitizer}" STREQUAL "none")
        set(${out_kind}
            none
            PARENT_SCOPE)
        return()
    endif ()
    if ("${compiler_id}" STREQUAL "")
        string(TOUPPER "${sanitizer}" _upper)
        set(${out_error}
            "EP_${_upper}=ON: compiler_id is empty — the C++ compiler id is unknown"
            PARENT_SCOPE)
        return()
    endif ()
    set(_kind "")
    set(_error "")
    if ("${sanitizer}" STREQUAL "tsan")
        if ("${system_name}" STREQUAL "Linux"
            AND "${compiler_id}" MATCHES "^(GNU|Clang)$"
            AND NOT crosscompiling)
            set(_kind gnu)
        else ()
            set(_error "EP_TSAN=ON is supported on Linux only")
        endif ()
    elseif ("${system_name}" STREQUAL "Windows" AND "${compiler_id}" STREQUAL "MSVC")
        set(_error
            "EP_ASAN=ON needs clang-cl on the MSVC ABI: cl.exe would link its own ASan runtime, which cannot be mixed with the LLVM runtime the other EPs use — use WindowsClangCl.cmake"
        )
    elseif (
        "${system_name}" STREQUAL "Windows"
        AND "${compiler_id}" STREQUAL "GNU"
        AND "${abi_family}" STREQUAL "MINGW")
        set(_error
            "EP_ASAN=ON is not supported by MinGW GCC (no ASan runtime for Windows) — use WindowsMinGWLLVM.cmake"
        )
    elseif (crosscompiling)
        set(_error
            "EP_ASAN=ON needs a native build: instrumented build tools must run on the host (CMAKE_SYSTEM_NAME=${system_name}, compiler=${compiler_id})"
        )
    elseif ("${system_name}" STREQUAL "Linux" AND "${compiler_id}" STREQUAL "GNU")
        set(_kind gnu)
    elseif (
        "${system_name}" STREQUAL "Linux"
        AND "${compiler_id}" STREQUAL "Clang"
        AND "${frontend_variant}" STREQUAL "GNU")
        set(_kind gnu)
    elseif ("${system_name}" STREQUAL "Darwin" AND "${compiler_id}" STREQUAL "AppleClang")
        set(_kind apple-clang)
    elseif (
        "${system_name}" STREQUAL "Windows"
        AND "${compiler_id}" STREQUAL "Clang"
        AND "${frontend_variant}" STREQUAL "MSVC"
        AND "${abi_family}" STREQUAL "MSVC")
        set(_kind clang-cl)
    elseif (
        "${system_name}" STREQUAL "Windows"
        AND "${compiler_id}" STREQUAL "Clang"
        AND "${frontend_variant}" STREQUAL "GNU"
        AND "${abi_family}" STREQUAL "MINGW")
        set(_kind llvm-mingw)
    else ()
        set(_error
            "EP_ASAN=ON is supported only for Linux gcc/clang, macOS AppleClang, Windows clang-cl and llvm-mingw (CMAKE_SYSTEM_NAME=${system_name}, compiler=${compiler_id})"
        )
    endif ()
    set(${out_kind}
        "${_kind}"
        PARENT_SCOPE)
    set(${out_error}
        "${_error}"
        PARENT_SCOPE)
endfunction ()

# ---------------------------------------------------------------------------
# ep_compute_sanitizer_flags(OUT_COMPILE <v> OUT_LINK <v> OUT_AUTOTOOLS_OK <v> SANITIZER <tsan|asan>
# KIND <kind> [ASAN_LINK_ITEMS <s>] [ANNOTATIONS_HEADER <path>])
#
# Pure function: the compile and link flags of the third-party sanitizer per toolchain kind, and
# whether autotools EPs take the compile flags through CC/CXX (OUT_AUTOTOOLS_OK, a bool). The single
# place of the sanitizer flag literals. clang-cl takes its link items (runtime and thunk, resolved by
# the caller) in ASAN_LINK_ITEMS; llvm-mingw includes ANNOTATIONS_HEADER. Anything outside the
# documented combinations is a FATAL_ERROR naming the parameter and its value.
# ---------------------------------------------------------------------------
function (ep_compute_sanitizer_flags)
    cmake_policy(PUSH)
    if (POLICY CMP0174)
        cmake_policy(SET CMP0174 NEW)
    endif ()
    cmake_parse_arguments(
        PARSE_ARGV 0 _ep_sf ""
        "OUT_COMPILE;OUT_LINK;OUT_AUTOTOOLS_OK;SANITIZER;KIND;ASAN_LINK_ITEMS;ANNOTATIONS_HEADER" "")
    cmake_policy(POP)
    if (NOT "${_ep_sf_SANITIZER}" MATCHES "^(tsan|asan)$")
        message(
            FATAL_ERROR
                "ep_compute_sanitizer_flags: SANITIZER='${_ep_sf_SANITIZER}' must be tsan or asan")
    endif ()
    if ("${_ep_sf_SANITIZER}" STREQUAL "tsan")
        if (NOT "${_ep_sf_KIND}" STREQUAL "gnu")
            message(
                FATAL_ERROR
                    "ep_compute_sanitizer_flags: SANITIZER=tsan needs KIND=gnu, got KIND='${_ep_sf_KIND}'"
            )
        endif ()
        set(_thread_flag "-fsanitize=thread")
        set(_compile "${_thread_flag}")
        set(_link "${_thread_flag}")
        set(_autotools TRUE)
    elseif ("${_ep_sf_KIND}" MATCHES "^(gnu|apple-clang|llvm-mingw)$")
        set(_compile "-fsanitize=address -fno-omit-frame-pointer")
        set(_link "-fsanitize=address")
        set(_autotools TRUE)
        if ("${_ep_sf_KIND}" STREQUAL "llvm-mingw")
            if ("${_ep_sf_ANNOTATIONS_HEADER}" STREQUAL "")
                message(
                    FATAL_ERROR
                        "ep_compute_sanitizer_flags: KIND=llvm-mingw needs ANNOTATIONS_HEADER, got an empty value"
                )
            endif ()
            string(APPEND _compile " -include ${_ep_sf_ANNOTATIONS_HEADER}")
        endif ()
    elseif ("${_ep_sf_KIND}" STREQUAL "clang-cl")
        if ("${_ep_sf_ASAN_LINK_ITEMS}" STREQUAL "")
            message(
                FATAL_ERROR
                    "ep_compute_sanitizer_flags: KIND=clang-cl needs ASAN_LINK_ITEMS, got an empty value"
            )
        endif ()
        set(_compile
            "-fsanitize=address -Oy- -D_DISABLE_STRING_ANNOTATION=1 -D_DISABLE_VECTOR_ANNOTATION=1")
        set(_link "${_ep_sf_ASAN_LINK_ITEMS}")
        set(_autotools FALSE)
    else ()
        message(
            FATAL_ERROR
                "ep_compute_sanitizer_flags: SANITIZER=asan has no flags for KIND='${_ep_sf_KIND}'")
    endif ()
    set(${_ep_sf_OUT_COMPILE}
        "${_compile}"
        PARENT_SCOPE)
    set(${_ep_sf_OUT_LINK}
        "${_link}"
        PARENT_SCOPE)
    set(${_ep_sf_OUT_AUTOTOOLS_OK}
        "${_autotools}"
        PARENT_SCOPE)
endfunction ()

# ---------------------------------------------------------------------------
# ep_join_flags(<out> <part>...)
#
# Pure function: the non-empty parts (after STRIP) joined with a single space.
# ---------------------------------------------------------------------------
function (ep_join_flags out)
    set(_kept "")
    foreach (_part IN LISTS ARGN)
        string(STRIP "${_part}" _part)
        if (NOT "${_part}" STREQUAL "")
            list(APPEND _kept "${_part}")
        endif ()
    endforeach ()
    list(JOIN _kept " " _joined)
    set(${out}
        "${_joined}"
        PARENT_SCOPE)
endfunction ()

# ---------------------------------------------------------------------------
# ep_compute_ep_lang_flags(<out> IS_MACOS <bool> FORWARDED <flags> INIT <flags> SANITIZER <flags>)
#
# Pure function: the value of -DCMAKE_<LANG>_FLAGS= for an EP; empty means "do not pass -D". The
# base is the forwarded CMAKE_<LANG>_FLAGS on macOS and the parent's CMAKE_<LANG>_FLAGS_INIT
# elsewhere. Without a sanitizer only macOS passes its base (as today); with one the base and the
# sanitizer compile flags are joined (empty parts skipped).
# ---------------------------------------------------------------------------
function (ep_compute_ep_lang_flags out)
    cmake_policy(PUSH)
    if (POLICY CMP0174)
        cmake_policy(SET CMP0174 NEW)
    endif ()
    cmake_parse_arguments(PARSE_ARGV 1 _ep_lf "" "IS_MACOS;FORWARDED;INIT;SANITIZER" "")
    cmake_policy(POP)
    if (_ep_lf_IS_MACOS)
        set(_base "${_ep_lf_FORWARDED}")
    else ()
        set(_base "${_ep_lf_INIT}")
    endif ()
    if ("${_ep_lf_SANITIZER}" STREQUAL "")
        if (_ep_lf_IS_MACOS)
            set(_result "${_base}")
        else ()
            set(_result "")
        endif ()
    else ()
        ep_join_flags(_result "${_base}" "${_ep_lf_SANITIZER}")
    endif ()
    set(${out}
        "${_result}"
        PARENT_SCOPE)
endfunction ()

# ---------------------------------------------------------------------------
# ep_remove_rtc_flags(<out> <flags>)
#
# Pure function: <flags> without the /RTC1 token (incompatible with ASan on the MSVC ABI).
# ---------------------------------------------------------------------------
function (ep_remove_rtc_flags out flags)
    set(_padded " ${flags} ")
    set(_previous "")
    while (NOT "${_padded}" STREQUAL "${_previous}")
        set(_previous "${_padded}")
        string(REPLACE " /RTC1 " " " _padded "${_padded}")
    endwhile ()
    string(STRIP "${_padded}" _result)
    set(${out}
        "${_result}"
        PARENT_SCOPE)
endfunction ()

# ---------------------------------------------------------------------------
# ep_check_asan_options(<out_error> <kind> <asan_options>)
#
# Pure function: for kind gnu, the error text when ASAN_OPTIONS does not switch LeakSanitizer off
# (instrumented build tools and autoconf probes would fail on leaks); empty for other kinds and for
# a value that has detect_leaks=0 or detect_leaks=false as a whole option.
# ---------------------------------------------------------------------------
function (ep_check_asan_options out_error kind asan_options)
    set(_error "")
    if ("${kind}" STREQUAL "gnu" AND NOT "${asan_options}" MATCHES "(^|:)detect_leaks=(0|false)(:|$)")
        set(_error
            "ASAN_OPTIONS='${asan_options}' does not disable LeakSanitizer: instrumented build tools and configure probes would fail on leaks - set ASAN_OPTIONS=detect_leaks=0"
        )
    endif ()
    set(${out_error}
        "${_error}"
        PARENT_SCOPE)
endfunction ()

# ---------------------------------------------------------------------------
# ep_source_auto_has_system_fallback(<out> <LIB>)
#
# Pure function: TRUE when <LIB>_SOURCE=AUTO may fall back to a system package (QT, ICU, PROTOBUF);
# FALSE when AUTO is a source build (Boost and GTest search only the EP prefix).
# ---------------------------------------------------------------------------
function (ep_source_auto_has_system_fallback out lib)
    if ("${lib}" MATCHES "^(QT|ICU|PROTOBUF)$")
        set(${out}
            TRUE
            PARENT_SCOPE)
    else ()
        set(${out}
            FALSE
            PARENT_SCOPE)
    endif ()
endfunction ()

# ---------------------------------------------------------------------------
# ep_sanitizer_source_error(<out_error> <sanitizer> <kind> <LIB> <value>)
#
# Pure function: whether <LIB>_SOURCE=<value> yields an uninstrumented from-source dependency under
# the sanitizer. Empty output - the value is allowed. TSan (kind is always gnu): OFF is allowed;
# ALSA/JACK/PIPEWIRE/AVAHI/GSTREAMER have no EP recipe - any value; OPENSSL - SYSTEM and BUILD; for
# the rest SYSTEM is forbidden and AUTO is forbidden only where it has a system fallback
# (QT/ICU/PROTOBUF). ASan is permissive: SYSTEM and OFF are always allowed, libraries without a
# recipe accept any value. OPENSSL has sanitizer plumbing on gnu, clang-cl and llvm-mingw (BUILD is
# allowed there) and none on apple-clang (BUILD is an error). AUTO of OPENSSL is an error on every
# kind and under both sanitizers: it may pick up an uninstrumented system OpenSSL.
# ---------------------------------------------------------------------------
function (ep_sanitizer_source_error out_error sanitizer kind lib value)
    set(${out_error}
        ""
        PARENT_SCOPE)
    if ("${lib}" MATCHES "^(ALSA|JACK|PIPEWIRE|AVAHI|GSTREAMER)$" OR "${value}" STREQUAL "OFF")
        return()
    endif ()
    if ("${lib}" STREQUAL "OPENSSL" AND "${value}" STREQUAL "AUTO")
        string(TOUPPER "${sanitizer}" _san_upper)
        set(${out_error}
            "EP_${_san_upper}=ON (${kind}): ${lib}_SOURCE=AUTO may pick up an uninstrumented OpenSSL — acceptable values: SYSTEM, OFF or BUILD"
            PARENT_SCOPE)
        return()
    endif ()
    if ("${sanitizer}" STREQUAL "tsan")
        if ("${lib}" STREQUAL "OPENSSL")
            return()
        endif ()
        ep_source_auto_has_system_fallback(_has_fallback "${lib}")
        if ("${value}" STREQUAL "SYSTEM" OR ("${value}" STREQUAL "AUTO" AND _has_fallback))
            set(${out_error}
                "EP_TSAN=ON: ${lib}_SOURCE=${value} may pick up a non-instrumented system library — pass -D${lib}_SOURCE=BUILD (or OFF)"
                PARENT_SCOPE)
        endif ()
    elseif ("${sanitizer}" STREQUAL "asan")
        if ("${lib}" STREQUAL "OPENSSL"
            AND "${value}" STREQUAL "BUILD"
            AND "${kind}" STREQUAL "apple-clang")
            set(${out_error}
                "EP_ASAN=ON (${kind}): ${lib}_SOURCE=${value} would build ${lib} from source without sanitizer instrumentation — acceptable values: SYSTEM or OFF"
                PARENT_SCOPE)
        endif ()
    endif ()
endfunction ()

# ---------------------------------------------------------------------------
# ep_sanitizer_cache_dir_error(<out_error> <sanitizer> <LIB> <mode> <dir_var> <dir_value>
# <allowed_prefixes>)
#
# Pure function: whether a cached <Pkg>_DIR would link a non-instrumented package next to the
# sanitizer prefix. <mode> is the resolved <LIB>_SOURCE. The check applies only for sanitizer
# tsan|asan, a non-empty <dir_value> that is not <Pkg>_DIR-NOTFOUND, and an effective BUILD mode (BUILD, or AUTO of a library
# without a system fallback); SYSTEM, OFF and AUTO with a system fallback legitimately use a system
# package. The error names the sanitizer, the variable, its value and the way out. Empty output - the
# value is allowed (inside one of <allowed_prefixes>, a list).
# ---------------------------------------------------------------------------
function (ep_sanitizer_cache_dir_error out_error sanitizer lib mode dir_var dir_value
          allowed_prefixes)
    set(${out_error}
        ""
        PARENT_SCOPE)
    # A failed find_package leaves <Pkg>_DIR=<Pkg>_DIR-NOTFOUND in the cache: nothing is linked.
    if (NOT "${sanitizer}" MATCHES "^(tsan|asan)$"
        OR "${dir_value}" STREQUAL ""
        OR "${dir_value}" MATCHES "-NOTFOUND$")
        return()
    endif ()
    ep_source_auto_has_system_fallback(_has_fallback "${lib}")
    if (NOT "${mode}" STREQUAL "BUILD" AND NOT ("${mode}" STREQUAL "AUTO" AND NOT _has_fallback))
        return()
    endif ()
    foreach (_prefix IN LISTS allowed_prefixes)
        if (NOT "${_prefix}" STREQUAL "")
            cmake_path(IS_PREFIX _prefix "${dir_value}" NORMALIZE _inside)
            if (_inside)
                return()
            endif ()
        endif ()
    endforeach ()
    string(TOUPPER "${sanitizer}" _upper)
    set(${out_error}
        "EP_${_upper}=ON: cached ${dir_var}=${dir_value} is outside the ${sanitizer} prefix and ${lib}_SOURCE=${mode} builds ${lib} from source — reconfigure with --fresh or pass -U${dir_var}"
        PARENT_SCOPE)
endfunction ()

# ---------------------------------------------------------------------------
# ep_parse_sanitizer_marker(<out_sanitizer> <out_error> <file_name> <content>)
#
# Pure function: reads the content of a prefix marker file (.ep-tsan, .ep-asan, or a pre-rename
# marker named .<prefix>ep-tsan). New content is "ep-sanitizer-marker 1" and "sanitizer=<tsan|asan>"
# lines; the legacy content "EP_TSAN" in a tsan marker file reads as tsan. The content is untrusted:
# an unknown header number, malformed content, a sanitizer outside tsan|asan, or a sanitizer that is
# not the one the file name says is an error (out_sanitizer is then empty).
# ---------------------------------------------------------------------------
function (ep_parse_sanitizer_marker out_sanitizer out_error file_name content)
    set(_sanitizer "")
    set(_error "")
    string(REPLACE "\r" "" _text "${content}")
    string(STRIP "${_text}" _text)
    if ("${file_name}" MATCHES "(^|.*/)\\..*ep-(tsan|asan)$")
        set(_named "${CMAKE_MATCH_2}")
    else ()
        set(_named "")
        set(_error "'${file_name}' is not a sanitizer marker file name")
    endif ()
    if ("${_error}" STREQUAL "")
        if ("${_text}" STREQUAL "EP_TSAN")
            if ("${_named}" STREQUAL "tsan")
                set(_sanitizer tsan)
            else ()
                set(_error "'${file_name}' holds the legacy EP_TSAN content")
            endif ()
        elseif ("${_text}" MATCHES "^ep-sanitizer-marker ([^\n]*)\n")
            if (NOT "${CMAKE_MATCH_1}" STREQUAL "1")
                set(_error "'${file_name}' has an unknown marker header number '${CMAKE_MATCH_1}'")
            elseif ("${_text}" MATCHES "^ep-sanitizer-marker 1\nsanitizer=([^\n]*)$")
                set(_found "${CMAKE_MATCH_1}")
                string(STRIP "${_found}" _found)
                if (NOT "${_found}" MATCHES "^(tsan|asan)$")
                    set(_error "'${file_name}' names sanitizer '${_found}' outside tsan|asan")
                elseif (NOT "${_found}" STREQUAL "${_named}")
                    set(_error "'${file_name}' holds sanitizer=${_found}, the file name says ${_named}")
                else ()
                    set(_sanitizer "${_found}")
                endif ()
            else ()
                set(_error "'${file_name}' has malformed marker content")
            endif ()
        else ()
            set(_error "'${file_name}' has malformed marker content")
        endif ()
    endif ()
    set(${out_sanitizer}
        "${_sanitizer}"
        PARENT_SCOPE)
    set(${out_error}
        "${_error}"
        PARENT_SCOPE)
endfunction ()

# ---------------------------------------------------------------------------
# ep_compute_variant(<out> <build_type> <sanitizer>)
#
# Pure function: lower(build_type), plus -<sanitizer> when the sanitizer is not none.
# ---------------------------------------------------------------------------
function (ep_compute_variant out build_type sanitizer)
    string(TOLOWER "${build_type}" _variant)
    if (NOT "${sanitizer}" STREQUAL "none" AND NOT "${sanitizer}" STREQUAL "")
        string(APPEND _variant "-${sanitizer}")
    endif ()
    set(${out}
        "${_variant}"
        PARENT_SCOPE)
endfunction ()

# ---------------------------------------------------------------------------
# ep_variant_sanitizer(<out> <variant>)
#
# Pure function: the part of the variant after the first '-', or none.
# ---------------------------------------------------------------------------
function (ep_variant_sanitizer out variant)
    if ("${variant}" MATCHES "^[^-]*-(.+)$")
        set(${out}
            "${CMAKE_MATCH_1}"
            PARENT_SCOPE)
    else ()
        set(${out}
            none
            PARENT_SCOPE)
    endif ()
endfunction ()

# ---------------------------------------------------------------------------
# ep_format_toolchain_id(<out> <compiler_id> <version> [DIST <d>] [SDK <v>] [DEPLOYMENT_TARGET <v>])
#
# Pure function: lower(compiler_id)-version, then +<dist>, +sdk<v> and +mt<v> in this fixed order;
# an empty or absent optional part adds no token. There is no package revision in the id.
# ---------------------------------------------------------------------------
function (ep_format_toolchain_id out compiler_id version)
    cmake_policy(PUSH)
    if (POLICY CMP0174)
        cmake_policy(SET CMP0174 NEW)
    endif ()
    cmake_parse_arguments(PARSE_ARGV 3 _ti "" "DIST;SDK;DEPLOYMENT_TARGET" "")
    cmake_policy(POP)
    string(TOLOWER "${compiler_id}" _id)
    set(_result "${_id}-${version}")
    if (NOT "${_ti_DIST}" STREQUAL "")
        string(APPEND _result "+${_ti_DIST}")
    endif ()
    if (NOT "${_ti_SDK}" STREQUAL "")
        string(APPEND _result "+sdk${_ti_SDK}")
    endif ()
    if (NOT "${_ti_DEPLOYMENT_TARGET}" STREQUAL "")
        string(APPEND _result "+mt${_ti_DEPLOYMENT_TARGET}")
    endif ()
    set(${out}
        "${_result}"
        PARENT_SCOPE)
endfunction ()

# ---------------------------------------------------------------------------
# ep_pick_macos_sdk_version(<out_version> <out_error> <sysroot> <sdk_settings_version> <xcrun_rc>
# <xcrun_output> <deployment_target>)
#
# Pure function: chooses the macOS SDK version from the inputs the caller collected. With a sysroot
# the `Version` of its SDKSettings.json wins and `xcrun --sdk <sysroot> --show-sdk-version` is the
# fallback; with an empty sysroot only the plain `xcrun --show-sdk-version` is used. An empty
# deployment target is an error too. out_error is empty on success; otherwise out_version is empty.
# ---------------------------------------------------------------------------
function (
    ep_pick_macos_sdk_version
    out_version
    out_error
    sysroot
    sdk_settings_version
    xcrun_rc
    xcrun_output
    deployment_target)
    set(_version "")
    set(_error "")
    string(STRIP "${xcrun_output}" _xcrun_version)
    if (NOT "${sysroot}" STREQUAL "" AND NOT "${sdk_settings_version}" STREQUAL "")
        set(_version "${sdk_settings_version}")
    elseif ("${xcrun_rc}" STREQUAL "0" AND NOT "${_xcrun_version}" STREQUAL "")
        set(_version "${_xcrun_version}")
    elseif ("${sysroot}" STREQUAL "")
        set(_error
            "macOS SDK version unavailable: xcrun failed (rc=${xcrun_rc}) and the sysroot is empty")
    else ()
        set(_error
            "macOS SDK version unavailable: no Version in ${sysroot}/SDKSettings.json and xcrun failed (rc=${xcrun_rc})"
        )
    endif ()
    if (NOT "${_version}" STREQUAL "" AND NOT "${_version}" MATCHES "^[0-9]+(\\.[0-9]+)*$")
        set(_error "macOS SDK version '${_version}' is not a dotted number")
        set(_version "")
    endif ()
    if ("${_error}" STREQUAL "" AND "${deployment_target}" STREQUAL "")
        set(_error "CMAKE_OSX_DEPLOYMENT_TARGET is empty")
        set(_version "")
    endif ()
    set(${out_version}
        "${_version}"
        PARENT_SCOPE)
    set(${out_error}
        "${_error}"
        PARENT_SCOPE)
endfunction ()
