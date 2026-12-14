#include "GroovyDSP.h"
#include "DSPCore.h"
#include "DelayCore.h"
#include "PortableMath.h"
#include <atomic>

extern "C" int32_t gdsp_abi_version(void) { return 20; }

// Test seam (ABI 20): the shared block ramp of the delays and reverbs
// (gdsp::delay::Ramp), driven as its callers drive it. Setup only.
extern "C" void gdsp_debug_ramp(int32_t mode, float start, float target, int32_t frames, int32_t calls,
                                float *out) {
    if (!out || calls <= 0) { return; }
    gdsp::delay::Ramp r;
    if (mode == 1) {
        // An unprimed ramp: beginBlock snaps, and its caller still calls
        // next() every sample.
        r.beginBlock(target, true, frames);
    } else {
        r.snap(start);
        r.begin(target, frames);
        if (mode == 2) {
            for (int32_t i = 0; i < frames; ++i) { r.next(); }
            r.land();
            r.snap(start);
        } else if (mode == 3) {
            // Part-way (frames / 2 calls), then reset(): next() holds the
            // value the ramp had reached.
            for (int32_t i = 0; i < frames / 2; ++i) { r.next(); }
            r.reset();
        }
    }
    for (int32_t i = 0; i < calls; ++i) { out[i] = r.next(); }
}

// Pins (ABI 20), eight: the portable sin, cos, exp2, exp, 10^x and log10
// of PortableMath.h, and the scalar (branched) sin and tanh, which
// PortableMathTests holds to the branch-free ones bit for bit.
extern "C" float gdsp_portable_sin(float x) GDSP_NONBLOCKING { return gdsp::portableSin(x); }
extern "C" float gdsp_portable_cos(float x) GDSP_NONBLOCKING { return gdsp::portableCos(x); }
extern "C" float gdsp_portable_exp2(float x) GDSP_NONBLOCKING { return gdsp::portableExp2(x); }
extern "C" float gdsp_portable_exp_wide(float x) GDSP_NONBLOCKING { return gdsp::portableExpWide(x); }
extern "C" float gdsp_portable_exp10(float x) GDSP_NONBLOCKING { return gdsp::portableExp10(x); }
extern "C" float gdsp_portable_log10(float x) GDSP_NONBLOCKING { return gdsp::portableLog10(x); }
extern "C" float gdsp_portable_sin_scalar(float x) GDSP_NONBLOCKING { return gdsp::portableSinScalar(x); }
extern "C" float gdsp_portable_tanh_scalar(float x) GDSP_NONBLOCKING { return gdsp::portableTanhScalar(x); }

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
