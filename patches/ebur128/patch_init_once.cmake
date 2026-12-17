# deps-build/patches/ebur128/patch_init_once.cmake
#
# Called via ExternalProject PATCH_COMMAND with -DEBUR128_C=<path to ebur128/ebur128.c>.
#
# libebur128 v1.2.6: ebur128_init() rewrites the static constant tables (relative_gate_factor,
# minus_twenty_decibels, histogram_energies[], histogram_energy_boundaries[]) on EVERY call while
# other threads read them during analysis - a formal data race (identical values, but TSan flags
# it). The patch moves the table fill into a function run once per process (pthread_once /
# InitOnceExecuteOnce), so every ebur128_init() returns only after the tables are complete.
# The tables are now always filled (the original skipped the histogram part without
# EBUR128_MODE_HISTOGRAM); 2000 pow() calls once per process.
#
# Idempotent: a second run on an already patched file does nothing. Must run under .sources.lock
# (read-modify-write of the SHARED EP_SOURCES_DIR/ebur128).

if (NOT DEFINED EBUR128_C)
    message(FATAL_ERROR "patch_init_once.cmake: EBUR128_C not set")
endif ()

if (NOT EXISTS "${EBUR128_C}")
    message(FATAL_ERROR "patch_init_once.cmake: ${EBUR128_C} not found")
endif ()

file(READ "${EBUR128_C}" _src)

# The helper had another prefix in an earlier revision of this patch: a shared source tree that
# an earlier build already patched must still count as patched (its original call site is gone).
if (_src MATCHES "[a-z]+_init_tables_once")
    message(STATUS "patch_init_once: ${EBUR128_C} already patched")
    return()
endif ()

set(_decl_anchor "static double histogram_energy_boundaries[1001];\n")
set(_call_old
    "  /* initialize static constants */
  relative_gate_factor = pow(10.0, relative_gate / 10.0);
  minus_twenty_decibels = pow(10.0, -20.0 / 10.0);
  histogram_energy_boundaries[0] = pow(10.0, (-70.0 + 0.691) / 10.0);
  if (st->d->use_histogram) {
    for (i = 0; i < 1000; ++i) {
      histogram_energies[i] =
          pow(10.0, ((double) i / 10.0 - 69.95 + 0.691) / 10.0);
    }
    for (i = 1; i < 1001; ++i) {
      histogram_energy_boundaries[i] =
          pow(10.0, ((double) i / 10.0 - 70.0 + 0.691) / 10.0);
    }
  }
")

string(FIND "${_src}" "${_decl_anchor}" _decl_pos)
string(FIND "${_src}" "${_call_old}" _call_pos)
if (_decl_pos EQUAL -1 OR _call_pos EQUAL -1)
    message(FATAL_ERROR "patch_init_once.cmake: expected ebur128.c layout not found in ${EBUR128_C}")
endif ()

set(_helper
    "
/* Patch: the constant tables are filled once per process (see patch_init_once.cmake). */
static void ebur_fill_tables(void) {
  int i;
  relative_gate_factor = pow(10.0, relative_gate / 10.0);
  minus_twenty_decibels = pow(10.0, -20.0 / 10.0);
  histogram_energy_boundaries[0] = pow(10.0, (-70.0 + 0.691) / 10.0);
  for (i = 0; i < 1000; ++i) {
    histogram_energies[i] = pow(10.0, ((double) i / 10.0 - 69.95 + 0.691) / 10.0);
  }
  for (i = 1; i < 1001; ++i) {
    histogram_energy_boundaries[i] =
        pow(10.0, ((double) i / 10.0 - 70.0 + 0.691) / 10.0);
  }
}

#if defined(_WIN32)
#include <windows.h>
static INIT_ONCE ebur_tables_once = INIT_ONCE_STATIC_INIT;
static BOOL CALLBACK ebur_tables_once_cb(PINIT_ONCE once, PVOID param, PVOID* ctx) {
  (void) once;
  (void) param;
  (void) ctx;
  ebur_fill_tables();
  return TRUE;
}
static void ebur_init_tables_once(void) {
  InitOnceExecuteOnce(&ebur_tables_once, ebur_tables_once_cb, NULL, NULL);
}
#else
#include <pthread.h>
static pthread_once_t ebur_tables_once = PTHREAD_ONCE_INIT;
static void ebur_init_tables_once(void) {
  pthread_once(&ebur_tables_once, ebur_fill_tables);
}
#endif
")

string(REPLACE "${_decl_anchor}" "${_decl_anchor}${_helper}" _src "${_src}")
string(REPLACE "${_call_old}" "  /* initialize static constants (once per process) */\n  ebur_init_tables_once();\n"
               _src "${_src}")

file(WRITE "${EBUR128_C}" "${_src}")
message(STATUS "patch_init_once: constant tables of ${EBUR128_C} are filled once per process")
