#include "GroovyDSP.h"
#include <atomic>
#include <cstdlib>
#include <new>
#include <pthread.h>
#include <sched.h>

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

// Malloc counter: every malloc, free and realloc from any language on the
// counting thread. The operator new counter above cannot see Swift
// (swift_slowAlloc calls malloc directly), so this hooks libmalloc's
// `malloc_logger`, the function pointer the malloc front end calls for
// every allocation and free in every zone while it is set (it is what
// MallocStackLogging uses). Chosen over a zone wrapper because it needs no
// zone surgery and also sees the default and nano zones' fast paths.
//
// The logger runs inside malloc, so it must not allocate: no thread_local
// (a lazily created TLV allocates), only fixed slots matched by
// pthread_self(). Once installed it stays installed (debug test processes
// only); with no counting thread it returns after one relaxed load. A
// logger installed before ours (stack logging) is chained.
namespace {
typedef void(MallocLogger)(uint32_t type, uintptr_t arg1, uintptr_t arg2, uintptr_t arg3,
                           uintptr_t result, uint32_t numHotFramesToSkip);
constexpr uint32_t kLogAllocate = 2;    // MALLOC_LOG_TYPE_ALLOCATE
constexpr uint32_t kLogDeallocate = 4;  // MALLOC_LOG_TYPE_DEALLOCATE
constexpr int kMallocSlots = 16;

struct MallocSlot {
    std::atomic<pthread_t> owner{nullptr};
    std::atomic<int64_t> count{0};
};
MallocSlot gMallocSlots[kMallocSlots];
std::atomic<int> gMallocActive{0};
// Install: the first begin() claims gLoggerClaimed, stores the previous
// logger, then publishes malloc_logger, then sets gLoggerReady. A begin()
// that loses the claim waits for gLoggerReady, so no thread starts
// counting before the hook is in place.
std::atomic<bool> gLoggerClaimed{false};
std::atomic<bool> gLoggerReady{false};
// Stored (release) before malloc_logger points at countingLogger, so the
// logger never sees it unset after a chained logger was present.
std::atomic<MallocLogger *> gPreviousLogger{nullptr};

void countingLogger(uint32_t type, uintptr_t a1, uintptr_t a2, uintptr_t a3,
                    uintptr_t result, uint32_t skip) {
    if (MallocLogger *prev = gPreviousLogger.load(std::memory_order_acquire)) {
        prev(type, a1, a2, a3, result, skip + 1);
    }
    if (gMallocActive.load(std::memory_order_relaxed) == 0) { return; }
    if ((type & (kLogAllocate | kLogDeallocate)) == 0) { return; }
    pthread_t self = pthread_self();
    for (auto &slot : gMallocSlots) {
        if (slot.owner.load(std::memory_order_relaxed) == self) {
            slot.count.fetch_add(1, std::memory_order_relaxed);
            return;
        }
    }
}
}  // namespace

extern "C" MallocLogger *malloc_logger;  // libsystem_malloc

extern "C" void gdsp_malloc_counter_begin(void) {
    bool expected = false;
    if (gLoggerClaimed.compare_exchange_strong(expected, true)) {
        gPreviousLogger.store(__atomic_load_n(&malloc_logger, __ATOMIC_ACQUIRE),
                              std::memory_order_release);
        __atomic_store_n(&malloc_logger, &countingLogger, __ATOMIC_RELEASE);
        gLoggerReady.store(true, std::memory_order_release);
    } else {
        while (!gLoggerReady.load(std::memory_order_acquire)) { sched_yield(); }
    }
    pthread_t self = pthread_self();
    for (auto &slot : gMallocSlots) {
        pthread_t none = nullptr;
        if (slot.owner.compare_exchange_strong(none, self)) {
            slot.count.store(0, std::memory_order_relaxed);
            gMallocActive.fetch_add(1);
            return;
        }
    }
    // Every slot busy: end() returns -1, which no zero-count test accepts.
}

extern "C" int64_t gdsp_malloc_counter_end(void) {
    pthread_t self = pthread_self();
    for (auto &slot : gMallocSlots) {
        if (slot.owner.load(std::memory_order_relaxed) == self) {
            int64_t n = slot.count.load(std::memory_order_relaxed);
            slot.owner.store(nullptr);
            gMallocActive.fetch_sub(1);
            return n;
        }
    }
    return -1;
}
#else
extern "C" void gdsp_alloc_counter_begin(void) {}
extern "C" int64_t gdsp_alloc_counter_end(void) { return 0; }
extern "C" void gdsp_malloc_counter_begin(void) {}
extern "C" int64_t gdsp_malloc_counter_end(void) { return 0; }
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
