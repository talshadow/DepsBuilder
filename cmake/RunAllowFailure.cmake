# deps-build/cmake/RunAllowFailure.cmake
#
# cmake -P build-time script: runs a command (EP_RUN_ARGS, a list) and ALWAYS exits with rc=0,
# regardless of the actual result of the command. Needed for icu_ep (LibICU.cmake): the first `make`
# pass deliberately fails at the data step (icupkg.exe does not yet see the freshly built DLLs in
# <SOURCE_DIR>/bin - they are copied by the next step, CopyIcuBuiltRuntime.cmake), but it manages to
# build common/i18n/stubdata/tools, needed for the second pass. ExternalProject_Add would treat
# BUILD_COMMAND as failed on the first non-zero exit code of COMMAND - this pass deliberately
# "swallows" the expected error.
#
# Usage: cmake "-DEP_RUN_ARGS=<arg0>;<arg1>;..." -P RunAllowFailure.cmake

if (NOT DEFINED EP_RUN_ARGS)
    message(FATAL_ERROR "[RunAllowFailure] EP_RUN_ARGS is not set")
endif ()

execute_process(COMMAND ${EP_RUN_ARGS})
