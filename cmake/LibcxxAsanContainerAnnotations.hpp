// LibcxxAsanContainerAnnotations.hpp
//
// libc++ container-annotation mismatch between instrumented and uninstrumented code on
// llvm-mingw (Clang + libc++). An AddressSanitizer-instrumented object file that is linked with
// uninstrumented third-party code gets std::vector<T>/std::basic_string<T> instantiations with
// and without container annotations. Unlike lld-link on MSVC, which fails the link on the
// "annotate_string" /failifmismatch marker, lld for the MinGW target does not check that ABI
// marker: the linker silently picks one arbitrary copy of each symbol for the whole link, and the
// mismatch surfaces at run time as a false-positive "container-overflow" report. Background:
// https://github.com/google/sanitizers/wiki/AddressSanitizerContainerOverflow#false-positives
//
// Modern libc++ in C++23 mode has no simple macro that turns container annotations off
// (_LIBCPP_HAS_NO_ASAN exists only in the legacy __cxx03 mode). The official mechanism is a
// specialization of the __asan_annotate_container_with_allocator trait for a given allocator:
// https://libcxx.llvm.org/UsingLibcxx.html#turning-off-asan-annotation-in-containers
// It is applied here to std::allocator<T>, so instantiations in instrumented code match the
// uninstrumented ones.
//
// Force-included (-include) before any other header, both by the application's ASan targets and
// by the external-project builds under llvm-mingw: the trait specialization must be visible
// before the first std::vector<T>/std::basic_string<T> instantiation with std::allocator<T> in
// a translation unit.

// The external-project flags force-include this header into C translation units too (autotools CC,
// CMAKE_C_FLAGS, b2 cflags): it is empty outside C++.
#ifdef __cplusplus

#include <memory>
#include <type_traits>
#include <vector>

#ifdef _LIBCPP_HAS_ASAN_CONTAINER_ANNOTATIONS_FOR_ALL_ALLOCATORS
template < class T >
struct std::__asan_annotate_container_with_allocator< std::allocator< T > > : std::false_type
{};
#endif

#endif // __cplusplus
