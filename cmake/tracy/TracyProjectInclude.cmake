# Injected into the Tracy ExternalProject via -DCMAKE_PROJECT_Tracy_INCLUDE. Tracy's CMake has no
# option for TRACY_DELAYED_INIT, but StartupProfiler/ShutdownProfiler exist only under
# TRACY_DELAYED_INIT && TRACY_MANUAL_LIFETIME, so the macro is injected globally here.
add_compile_definitions(TRACY_DELAYED_INIT)
