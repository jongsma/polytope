#pragma once
#include <bit>
#include <cstdint>
#include "DSPCore.h"

// The 4x waveshaper oversampler (DSP/WaveshaperOversampler.swift) line for
// line (FX to C++ item 4, ruling 13): two cascaded 2x halfband stages, each
// with an up and a down ring of 64 at its 2x clock, the 43-tap halfband for
// both, `convolve` in two contiguous runs newest to oldest with one
// accumulator in tap order, `* 2` on both interpolated phases, decimation on
// the down ring's newest position. Bit identical to the Swift original when
// ported (-ffp-contract=off; the multiply-add pairs round twice as in
// Swift); the `master-stage` fixtures pin it.
//
// Storage: the rings are per-sample state of fixed size (2 x 64 floats per
// 2x stage), inline in the oversampler, which lives inside its owner's
// heap-allocated stage (ValveStage, allocated at create). There is no
// block-sized scratch: the oversampler runs one base sample at a time, so
// any block length works without chunking.
//
// The curve is a template parameter (a lambda inlined at the call site): no
// function pointer.

namespace gdsp {

/// The 43 halfband taps as bit patterns of WaveshaperOversampler2x.taps
/// (Swift's static init: Blackman-windowed sinc with Darwin sinf / cosf,
/// normalised to unity DC). Held as bits so the C++ runs no libm to build
/// them (portable) and no literal rounding can differ; pinned by
/// MasterFixtureTests.oversamplerTapsPinned.
inline constexpr uint32_t kHalfbandTapBits[43] = {
    0xAF78577Cu, 0xAEAF116Bu, 0xB9120742u, 0x302D1251u, 0x3A313B5Eu, 0xB0C45D63u, 0xBAFB96F1u,
    0x30EBAB35u, 0x3B8F5D8Du, 0x2FA49E7Bu, 0xBC0FE7A9u, 0x327ECD6Du, 0x3C850A3Eu, 0xB2609B71u,
    0xBCEAAED4u, 0xB0784E0Cu, 0x3D4EA709u, 0xB2B203BEu, 0xBDC7FE7Du, 0x32C6F9AFu, 0x3EA17C21u,
    0x3EFFFFD5u, 0x3EA17C21u, 0x32C6F9AFu, 0xBDC7FE7Du, 0xB2B203C0u, 0x3D4EA70Bu, 0xB0784E12u,
    0xBCEAAED2u, 0xB2609B72u, 0x3C850A44u, 0x327ECD70u, 0xBC0FE7AFu, 0x2FA49E83u, 0x3B8F5D8Eu,
    0x30EBAB49u, 0xBAFB96F6u, 0xB0C45D70u, 0x3A313B70u, 0x302D1251u, 0xB912076Du, 0xAEAF1141u,
    0xAF78577Cu,
};

struct HalfbandTaps {
    float t[43];
    constexpr HalfbandTaps() : t{} {
        for (int i = 0; i < 43; ++i) { t[i] = std::bit_cast<float>(kHalfbandTapBits[i]); }
    }
};
inline constexpr HalfbandTaps kHalfbandTaps{};

/// WaveshaperOversampler2x.
struct Oversampler2x {
    static constexpr int32_t kLen = 43;
    static constexpr int32_t kCap = 64;

    float upStream[kCap] = {};
    float downStream[kCap] = {};
    int32_t upPos = 0;    // newest index in upStream (2x clock)
    int32_t downPos = 0;  // newest index in downStream (2x clock)

    /// WaveshaperOversampler2x.convolve: newest at `pos`, two runs, the
    /// first from pos down to 0, the second from cap - 1 on.
    static float convolve(const float *line, int32_t pos) GDSP_NONBLOCKING {
        const float *taps = kHalfbandTaps.t;
        float acc = 0;
        const int32_t firstRun = kLen < pos + 1 ? kLen : pos + 1;
        int32_t idx = pos;
        int32_t k = 0;
        while (k < firstRun) {
            acc += line[idx] * taps[k];
            idx -= 1;
            k += 1;
        }
        idx = kCap - 1;
        while (k < kLen) {
            acc += line[idx] * taps[k];
            idx -= 1;
            k += 1;
        }
        return acc;
    }

    /// WaveshaperOversampler2x.process: zero-stuff and interpolate both 2x
    /// phases, `f` on each (y0 then y1), decimate on the newest.
    template <class F>
    float process(float x, F &&f) GDSP_NONBLOCKING {
        upPos = (upPos + 1) % kCap;
        upStream[upPos] = x;
        const float up0 = convolve(upStream, upPos) * 2;
        upPos = (upPos + 1) % kCap;
        upStream[upPos] = 0;
        const float up1 = convolve(upStream, upPos) * 2;

        const float y0 = f(up0);
        const float y1 = f(up1);

        downPos = (downPos + 1) % kCap;
        downStream[downPos] = y0;
        downPos = (downPos + 1) % kCap;
        downStream[downPos] = y1;
        return convolve(downStream, downPos);
    }

    /// The first half of `process`: both 2x phases of `x`.
    void up(float x, float *out2) GDSP_NONBLOCKING {
        upPos = (upPos + 1) % kCap;
        upStream[upPos] = x;
        out2[0] = convolve(upStream, upPos) * 2;
        upPos = (upPos + 1) % kCap;
        upStream[upPos] = 0;
        out2[1] = convolve(upStream, upPos) * 2;
    }

    /// The second half of `process`: decimate the two shaped phases.
    float down(float y0, float y1) GDSP_NONBLOCKING {
        downPos = (downPos + 1) % kCap;
        downStream[downPos] = y0;
        downPos = (downPos + 1) % kCap;
        downStream[downPos] = y1;
        return convolve(downStream, downPos);
    }

    void reset() GDSP_NONBLOCKING {
        for (int32_t i = 0; i < kCap; ++i) { upStream[i] = 0; }
        for (int32_t i = 0; i < kCap; ++i) { downStream[i] = 0; }
        upPos = 0;
        downPos = 0;
    }
};

/// WaveshaperOversampler4x: the outer 2x stage calls the inner one for each
/// of its two phases, so `f` runs four times per base sample, in order.
struct Oversampler4x {
    /// WaveshaperOversampler4x.groupDelaySamples.
    static constexpr int32_t kGroupDelaySamples = 31;

    Oversampler2x outer;
    Oversampler2x inner;

    template <class F>
    float process(float x, F &&f) GDSP_NONBLOCKING {
        return outer.process(x, [&](float y) GDSP_NONBLOCKING { return inner.process(y, f); });
    }

    /// `process` in two halves, so a caller can shape the four 4x points
    /// of a base sample in one batch (Valve: both channels, eight points,
    /// one vectorised curve). The up lines never see the shaped values and
    /// the down lines only them, so `down4(f(up4(x)))` runs every line's
    /// operations in `process`'s order: the same bits.
    void up4(float x, float *out4) GDSP_NONBLOCKING {
        float o[2];
        outer.up(x, o);
        inner.up(o[0], out4);
        inner.up(o[1], out4 + 2);
    }

    float down4(const float *in4) GDSP_NONBLOCKING {
        const float y0 = inner.down(in4[0], in4[1]);
        const float y1 = inner.down(in4[2], in4[3]);
        return outer.down(y0, y1);
    }

    void reset() GDSP_NONBLOCKING {
        outer.reset();
        inner.reset();
    }
};

} // namespace gdsp
