#include "NoiseDSP.h"
#include <algorithm>
#include <atomic>
#include <cmath>
#include <new>

static_assert(std::atomic<uint32_t>::is_always_lock_free, "Lock-free queue required");

static uint64_t rotl(uint64_t x, int k) {
    return (x << k) | (x >> (64 - k));
}

uint64_t noise_rng_next(uint64_t s[4]) {
    uint64_t r = rotl(s[0] + s[3], 23) + s[0];
    uint64_t t = s[1] << 17;
    s[2] ^= s[0];
    s[3] ^= s[1];
    s[1] ^= s[2];
    s[0] ^= s[3];
    s[2] ^= t;
    s[3] = rotl(s[3], 45);
    return r;
}

void noise_seed(uint64_t s[4], uint64_t seed) {
    for (int i = 0; i < 4; i++) {
        uint64_t z = (seed += 0x9e3779b97f4a7c15ULL);
        z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
        z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
        s[i] = z ^ (z >> 31);
    }
}

// ============================================================================
// Still v3 12-Emitter Production Scene Engine Bridge
// ============================================================================
#include "SceneEngineHost.h"

struct NoiseSceneEngine {
    still_v3::SceneEngineImpl impl;
    NoiseSceneEngine(double sampleRate, uint64_t seed) : impl(sampleRate, seed) {}
};

extern "C" {

NoiseSceneEngine *noise_scene_create(double sampleRate, uint64_t seed) {
    if (!std::isfinite(sampleRate) || sampleRate < 8000.0 || sampleRate > 384000.0) return nullptr;
    try {
        return new NoiseSceneEngine(sampleRate, seed);
    } catch (const std::bad_alloc &) {
        return nullptr;
    }
}

void noise_scene_destroy(NoiseSceneEngine *engine) {
    delete engine;
}

int noise_scene_submit(NoiseSceneEngine *engine, StillSceneControls controls) {
    if (!engine) return 0;
    return engine->impl.submit(controls);
}

void noise_scene_mark_paused(NoiseSceneEngine *engine) {
    if (!engine) return;
    engine->impl.mark_paused();
}

void noise_scene_layout(int32_t sceneId, double primary, double secondary, double tertiary, StillSceneLayout *outLayout) {
    if (!outLayout) return;
    still_v3::get_scene_layout(sceneId, primary, secondary, tertiary, *outLayout);
}

void noise_scene_render_channel(
    NoiseSceneEngine *engine,
    int32_t channelIndex,
    int64_t sampleTime,
    float *outBuffer,
    uint32_t frames) {
    if (!outBuffer || frames == 0) return;
    if (!engine) {
        std::fill_n(outBuffer, frames, 0.0f);
        return;
    }
    engine->impl.render_channel(channelIndex, sampleTime, outBuffer, frames);
}

double noise_scene_remaining(NoiseSceneEngine *engine) {
    if (!engine) return -1.0;
    auto r = engine->impl.remain_tenths.load(std::memory_order_relaxed);
    return r == UINT32_MAX ? -1.0 : double(r) / 10.0;
}

uint32_t noise_scene_timer_revision(NoiseSceneEngine *engine) {
    if (!engine) return 0;
    return engine->impl.applied_timer_rev.load(std::memory_order_acquire);
}

int noise_scene_finished(NoiseSceneEngine *engine) {
    if (!engine) return 0;
    return engine->impl.finished_flag.load(std::memory_order_relaxed) != 0 ? 1 : 0;
}

int32_t noise_scene_active_id(NoiseSceneEngine *engine) {
    if (!engine) return -1;
    return engine->impl.active_scene_id.load(std::memory_order_relaxed);
}

NoiseVisualTelemetry noise_scene_telemetry(NoiseSceneEngine *engine) {
    NoiseVisualTelemetry t{};
    if (!engine) return t;
    t.lowEnergy      = engine->impl.tel_low.load(std::memory_order_relaxed);
    t.midEnergy      = engine->impl.tel_mid.load(std::memory_order_relaxed);
    t.highEnergy     = engine->impl.tel_high.load(std::memory_order_relaxed);
    t.transientPulse = engine->impl.tel_pulse.load(std::memory_order_relaxed);
    t.envelopeDepth  = engine->impl.tel_env.load(std::memory_order_relaxed);
    return t;
}

} // extern "C"
