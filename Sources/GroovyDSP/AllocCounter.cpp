#include "GroovyDSP.h"
#include <atomic>
#include <cstdlib>
#include <new>

// Debug-only allocation counter. Counts operator new calls made on the
// thread that called gdsp_alloc_counter_begin, until gdsp_alloc_counter_end.
// The C++ render path must never allocate; tests assert a zero count.
//
// Gated on an explicit GDSP_ALLOC_COUNTER define, set only for debug builds
// (Package.swift `.when(configuration: .debug)`, project.yml Debug config).
// NDEBUG is not a reliable gate: Xcode's Release config does not define it,
// and the shipped app must not replace the process-wide operator new/delete.
#if defined(GDSP_ALLOC_COUNTER)
namespace {
thread_local bool tCounting = false;
thread_local int64_t tCount = 0;
}

void *operator new(std::size_t n) {
    if (tCounting) { ++tCount; }
    if (void *p = std::malloc(n == 0 ? 1 : n)) { return p; }
    std::abort();
}
void *operator new[](std::size_t n) { return operator new(n); }
void operator delete(void *p) noexcept { std::free(p); }
void operator delete[](void *p) noexcept { std::free(p); }
void operator delete(void *p, std::size_t) noexcept { std::free(p); }
void operator delete[](void *p, std::size_t) noexcept { std::free(p); }

extern "C" void gdsp_alloc_counter_begin(void) { tCount = 0; tCounting = true; }
extern "C" int64_t gdsp_alloc_counter_end(void) { tCounting = false; return tCount; }
#else
extern "C" void gdsp_alloc_counter_begin(void) {}
extern "C" int64_t gdsp_alloc_counter_end(void) { return 0; }
#endif

namespace {
/// The probe's allocation escapes through this volatile sink, so the
/// optimiser cannot elide the new/delete pair (C++14 [expr.new]/10 allows
/// it for a pointer that never escapes, and clang does at -O2).
void *volatile gProbeSink = nullptr;
}

extern "C" int32_t gdsp_debug_allocate_for_test(int32_t bytes) {
    char *p = new char[bytes > 0 ? bytes : 1];
    gProbeSink = p;
    p[0] = 1;
    int32_t r = p[0];
    delete[] p;
    return r;
}
