#include "GroovyDSP.h"
#include "DSPCore.h"
#include <atomic>

extern "C" int32_t gdsp_abi_version(void) { return 14; }

extern "C" float gdsp_velocity_gain(float velocity) { return gdsp::velocityGain(velocity); }

// UI <-> audio thread atomics for the Swift side (Swift's Synchronization
// Atomic needs macOS 15; the package targets 14). Acquire / release: a
// store publishes every write made before it to the thread whose load sees
// it. Lock-free for int32 on every Apple target (static_assert below).
#if defined(__cpp_lib_atomic_ref)
static_assert(std::atomic_ref<int32_t>::is_always_lock_free, "GDSPAtomic must be lock-free");
static_assert(alignof(GDSPAtomic) >= std::atomic_ref<int32_t>::required_alignment);

extern "C" int32_t gdsp_atomic_load(const GDSPAtomic *a) GDSP_NONBLOCKING {
    // atomic_ref<const T> is C++26; the load does not write.
    return std::atomic_ref<int32_t>(const_cast<GDSPAtomic *>(a)->v).load(std::memory_order_acquire);
}

extern "C" void gdsp_atomic_store(GDSPAtomic *a, int32_t value) GDSP_NONBLOCKING {
    std::atomic_ref<int32_t>(a->v).store(value, std::memory_order_release);
}

extern "C" int32_t gdsp_atomic_exchange(GDSPAtomic *a, int32_t value) GDSP_NONBLOCKING {
    return std::atomic_ref<int32_t>(a->v).exchange(value, std::memory_order_acq_rel);
}
#else
// Older libc++ (no atomic_ref): the same operations as clang builtins.
static_assert(__atomic_always_lock_free(sizeof(int32_t), 0), "GDSPAtomic must be lock-free");

extern "C" int32_t gdsp_atomic_load(const GDSPAtomic *a) GDSP_NONBLOCKING {
    return __atomic_load_n(&a->v, __ATOMIC_ACQUIRE);
}

extern "C" void gdsp_atomic_store(GDSPAtomic *a, int32_t value) GDSP_NONBLOCKING {
    __atomic_store_n(&a->v, value, __ATOMIC_RELEASE);
}

extern "C" int32_t gdsp_atomic_exchange(GDSPAtomic *a, int32_t value) GDSP_NONBLOCKING {
    return __atomic_exchange_n(&a->v, value, __ATOMIC_ACQ_REL);
}
#endif
