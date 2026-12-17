// Shim for building a TSan-instrumented Qt: CMake (LibQt.cmake, EP_TSAN) injects it via
// LD_PRELOAD into the Qt EP build command.
//
// Why: the qsb tool (qtshadertools; qsb -O calls spirv-opt via QProcess) hangs forever in read()
// after SIGCHLD in a TSan build of Qt. The SIGCHLD handler is installed with SA_RESTART, so the
// read() in forkfd is restarted by the kernel, and TSan defers signal delivery until the next
// intercepted call, which never comes.
// The shim intercepts sigaction and clears SA_RESTART for SIGCHLD: read() returns EINTR, TSan
// handles the deferred signal, forkfd continues.
//
// Risk: runtime coverage of QProcess under TSan in tests is not verified by this
// (the shim is not used while tests run).
//
// Build: CMake target ep_tsan_norestart (LibQt.cmake).
#define _GNU_SOURCE
#include <dlfcn.h>
#include <signal.h>

int sigaction(int sig, const struct sigaction *act, struct sigaction *old)
{
    static int (*real)(int, const struct sigaction *, struct sigaction *);
    if (!real) {
        real = (int (*)(int, const struct sigaction *, struct sigaction *))dlsym(RTLD_NEXT, "sigaction");
    }
    if (sig == SIGCHLD && act) {
        struct sigaction copy = *act;
        copy.sa_flags = (int)((unsigned)copy.sa_flags & ~(unsigned)SA_RESTART);
        return real(sig, &copy, old);
    }
    return real(sig, act, old);
}
