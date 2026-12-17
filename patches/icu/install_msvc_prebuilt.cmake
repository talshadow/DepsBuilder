# deps-build/patches/icu/install_msvc_prebuilt.cmake
#
# Called via ExternalProject_Add INSTALL_COMMAND with -DICU_SRC_DIR=<extracted zip root>
# -DICU_INSTALL_PREFIX=<EXTERNAL_INSTALL_PREFIX>.
#
# The official icu4c-*-Win64-MSVC2022.zip is a prebuilt distribution (include/, lib64/, bin64/) — no
# build step, just copy into our shared third-party prefix layout (lib/, bin/, matching every other
# Windows-native EP in this SuperBuild).

if (NOT DEFINED ICU_SRC_DIR)
    message(FATAL_ERROR "install_msvc_prebuilt.cmake: ICU_SRC_DIR not set")
endif ()
if (NOT DEFINED ICU_INSTALL_PREFIX)
    message(FATAL_ERROR "install_msvc_prebuilt.cmake: ICU_INSTALL_PREFIX not set")
endif ()

file(MAKE_DIRECTORY "${ICU_INSTALL_PREFIX}/include" "${ICU_INSTALL_PREFIX}/lib"
     "${ICU_INSTALL_PREFIX}/bin")

file(COPY "${ICU_SRC_DIR}/include/" DESTINATION "${ICU_INSTALL_PREFIX}/include")
file(COPY "${ICU_SRC_DIR}/lib64/" DESTINATION "${ICU_INSTALL_PREFIX}/lib")
file(COPY "${ICU_SRC_DIR}/bin64/" DESTINATION "${ICU_INSTALL_PREFIX}/bin")

message(STATUS "install_msvc_prebuilt: copied ICU include/lib64/bin64 from ${ICU_SRC_DIR}")
