# deps-build/patches/boost/patch_json_no_destroy_abi.cmake
#
# Called via ExternalProject PATCH_COMMAND with -DBOOST_SRC_DIR=<path>, only for Boost before 1.93
# (LibBoost.cmake): 1.93 renamed the macro to BOOST_JSON_ATTRIBUTE_NO_DESTROY and excludes clang-cl.
#
# `boost/json/detail/config.hpp` defines `BOOST_JSON_NO_DESTROY` as `[[clang::no_destroy]]` only
# when the compiler is clang (`__has_cpp_attribute(clang::no_destroy)`); the real MSVC `cl.exe` does
# not take that branch. Depending on whether `BOOST_JSON_NO_DESTROY` is defined,
# `boost/json/detail/default_resource.hpp` declares `instance_` with a DIFFERENT type (a `holder`
# union when it is not defined, `default_resource` when it is), i.e. with a different mangled symbol
# name. `clang-cl-rd` and `msvc-rd` share ONE third-party build tree (`_EP_TREE_ID` "msvc"):
# `boost_json.dll` is built once by the real `cl.exe` (it exports the `holder` type), while client
# code compiled by clang-cl (e.g. a JSON file store) expects the `default_resource` type, which
# gives an undefined symbol when linking the application executable (lld-link, clang-cl-rd).
# Reproduced empirically: `dumpbin /exports boost_json.dll` shows only the mangled name containing
# "Tholder", while the clang-cl object references the one containing "Vdefault_resource".
#
# Fix: rename the macro definition itself (leaving the rest of the file alone):
# `BOOST_JSON_NO_DESTROY` is NEVER defined (neither for cl.exe nor for clang-cl), so both compilers
# take the `holder` branch in `default_resource.hpp` and the ABI matches.

if (NOT DEFINED BOOST_SRC_DIR)
    message(FATAL_ERROR "patch_json_no_destroy_abi.cmake: BOOST_SRC_DIR not set")
endif ()

set(_ep_boost_json_config "${BOOST_SRC_DIR}/boost/json/detail/config.hpp")
if (NOT EXISTS "${_ep_boost_json_config}")
    message(WARNING "patch_json_no_destroy_abi: ${_ep_boost_json_config} not found — skipping")
    return()
endif ()

file(READ "${_ep_boost_json_config}" _ep_boost_json_config_content)
# Idempotent: the fragment below is shared by every marker text this patch has written, so an
# already patched config.hpp is left alone (UPDATE_DISCONNECTED / no re-download).
if (_ep_boost_json_config_content MATCHES "patch: BOOST_JSON_NO_DESTROY disabled")
    return()
endif ()

string(
    REPLACE
        "define BOOST_JSON_NO_DESTROY [[clang::no_destroy]]"
        "define BOOST_JSON_NO_DESTROY_DISABLED /* patch: BOOST_JSON_NO_DESTROY disabled for cl.exe/clang-cl ABI parity (see this file's header comment) */"
        _ep_boost_json_config_content
        "${_ep_boost_json_config_content}")

file(WRITE "${_ep_boost_json_config}" "${_ep_boost_json_config_content}")
message(
    STATUS
        "[Boost] patch_json_no_destroy_abi: BOOST_JSON_NO_DESTROY disabled (cl.exe/clang-cl ABI parity for boost::json::detail::default_resource::instance_)"
)
