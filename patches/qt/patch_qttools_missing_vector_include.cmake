# deps-build/patches/qt/patch_qttools_missing_vector_include.cmake
#
# Called via ExternalProject PATCH_COMMAND with -DQTTOOLS_SRC_DIR=<path> (qttools_ep).
#
# Upstream bug in Qt 6.11.2: src/linguist/shared/releasehelper.h uses std::vector<Project> in the
# line "using Projects = std::vector<Project>;" but never includes <vector>. Under MSVC
# STL/libstdc++ this works by accident through a transitive include from another header; under
# libc++ (llvm-mingw) there is no transitive include and compilation fails: error: no template named
# 'vector' in namespace 'std'; did you mean 'QVector'?
#
# Fix: add the missing #include <vector> explicitly.

if (NOT DEFINED QTTOOLS_SRC_DIR)
    message(FATAL_ERROR "patch_qttools_missing_vector_include.cmake: QTTOOLS_SRC_DIR not set")
endif ()

set(_releasehelper "${QTTOOLS_SRC_DIR}/src/linguist/shared/releasehelper.h")

if (NOT EXISTS "${_releasehelper}")
    message(WARNING "patch_qttools_missing_vector_include: ${_releasehelper} not found — skipping")
    return()
endif ()

file(READ "${_releasehelper}" _releasehelper_content)
if (NOT _releasehelper_content MATCHES "#include <vector>")
    string(REPLACE "#include <QtCore/qstringlist.h>" "#include <QtCore/qstringlist.h>

#include <vector>" _releasehelper_content "${_releasehelper_content}")
    file(WRITE "${_releasehelper}" "${_releasehelper_content}")
    message(STATUS "patch_qttools_missing_vector_include: added missing #include <vector>")
endif ()
