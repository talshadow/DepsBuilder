# deps-build/toolchains/GccLibstdcxxAtomicWord.cmake
#
# Pure function: from the `-dM` macro dump of `<bits/c++config.h>`, determines whether the
# `_S_atomic` lock policy of this GCC is consistent with the lock-free atomic word builtins. If
# libstdc++ is built with `_GLIBCXX_HAVE_ATOMIC_LOCK_POLICY` but without the matching builtins
# macro, `weak_ptr::lock()` and `shared_from_this()` (inline CAS in `_M_add_ref_lock_nothrow`)
# diverge from the mutex-based RMW in `__gnu_cxx::__exchange_and_add`/`__atomic_add`, so the
# reference count drifts under contention. Since GCC 16 the macro is named
# `_GLIBCXX_ATOMIC_WORD_BUILTINS` instead of `_GLIBCXX_ATOMIC_BUILTINS` (libstdc++ PR70560), so the
# rule boundary is `_GLIBCXX_RELEASE`. Used by the configure-time guard of mingw-rd
# (WindowsMinGWWinLibs.cmake).

function (ep_libstdcxx_refcount_consistent _out _dm_text)
    set(_result "FALSE")
    if (_dm_text MATCHES "#define _GLIBCXX_RELEASE ([0-9]+)")
        set(_release "${CMAKE_MATCH_1}")
        if (NOT _dm_text MATCHES "#define _GLIBCXX_HAVE_ATOMIC_LOCK_POLICY 1")
            set(_result "TRUE")
        elseif (_release GREATER_EQUAL 16)
            if (_dm_text MATCHES "#define _GLIBCXX_ATOMIC_WORD_BUILTINS 1")
                set(_result "TRUE")
            endif ()
        else ()
            if (_dm_text MATCHES "#define _GLIBCXX_ATOMIC_BUILTINS 1")
                set(_result "TRUE")
            endif ()
        endif ()
    endif ()
    set(${_out}
        "${_result}"
        PARENT_SCOPE)
endfunction ()
