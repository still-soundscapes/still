#pragma once
#include "DSPPrimitives.h"
#include "Worlds/VeilV3.h"
#include "Worlds/CabinV3.h"
#include "Worlds/CanopyV3.h"
#include "Worlds/UndertowV3.h"
#include "Worlds/RainV3.h"
#include "Worlds/SteamV3.h"
#include "Worlds/DriftV3.h"
#include "Worlds/TrainV3.h"

namespace still_v3 {
// Static layout query (callable from Swift UI/config thread without instantiating audio DSP)
inline void get_scene_layout(int32_t sceneId, double p0, double p1, double p2, StillSceneLayout &out) {
    std::memset(&out, 0, sizeof(out));
    p0 = std::clamp(p0, 0.0, 1.0);
    p1 = std::clamp(p1, 0.0, 1.0);
    p2 = std::clamp(p2, 0.0, 1.0);
    switch (sceneId) {
        case STILL_SCENE_VEIL:     VeilV3::layout(p0, p1, p2, out); break;
        case STILL_SCENE_CABIN:    CabinV3::layout(p0, p1, p2, out); break;
        case STILL_SCENE_CANOPY:   CanopyV3::layout(p0, p1, p2, out); break;
        case STILL_SCENE_UNDERTOW: UndertowV3::layout(p0, p1, p2, out); break;
        case STILL_SCENE_RAIN:     RainV3::layout(p0, p1, p2, out); break;
        case STILL_SCENE_STEAM:    SteamV3::layout(p0, p1, p2, out); break;
        case STILL_SCENE_DRIFT:    DriftV3::layout(p0, p1, p2, out); break;
        case STILL_SCENE_TRAIN:    TrainV3::layout(p0, p1, p2, out); break;
        default:                   VeilV3::layout(p0, p1, p2, out); break;
    }
}

// Per-scene loudness trim (calibrated via FireLoudness so all 8 scenes sit evenly around -28 dBFS!)
inline double scene_loudness_trim(int32_t sceneId) {
    switch (sceneId) {
        case STILL_SCENE_VEIL:     return db2lin(+13.2);
        case STILL_SCENE_CABIN:    return db2lin(+9.0);
        case STILL_SCENE_CANOPY:   return db2lin(+10.2);
        case STILL_SCENE_UNDERTOW: return db2lin(+0.8);
        case STILL_SCENE_RAIN:     return db2lin(+7.9);
        case STILL_SCENE_STEAM:    return db2lin(-2.4);
        case STILL_SCENE_DRIFT:    return db2lin(+0.7);
        case STILL_SCENE_TRAIN:    return db2lin(-9.6);
        default:                   return 1.0;
    }
}

// ============================================================================
// Unified 12-Emitter Production Scene Engine Host
// ============================================================================
struct SceneEngineImpl {
    static constexpr uint32_t RING_FRAMES = 32768; // power of 2; ~170 ms @ 192 kHz, ~682 ms @ 48 kHz
    static constexpr uint32_t RING_MASK = RING_FRAMES - 1;
    static constexpr uint32_t SYNTH_CHUNK = 4096;

    double fs = 48000.0;
    std::array<std::unique_ptr<V3SceneBase>, STILL_SCENE_COUNT> scenes;

    // Lock-free SPSC control queue (64 slots)
    StillSceneControls queue[64]{};
    std::atomic<uint32_t> read_idx{0}, write_idx{0};
#ifndef NDEBUG
    std::atomic<bool> submitting{false};
    struct SubmitGuard {
        std::atomic<bool> &flag;
        explicit SubmitGuard(std::atomic<bool> &f) : flag(f) {
            const bool concurrent = flag.exchange(true, std::memory_order_acq_rel);
            assert(!concurrent && "noise_scene_submit requires a single producer thread");
            (void)concurrent;
        }
        ~SubmitGuard() { flag.store(false, std::memory_order_release); }
    };
#endif

    // Active audio-thread state
    StillSceneControls target{};
    int32_t active_scene = STILL_SCENE_VEIL;
    int32_t prev_scene = STILL_SCENE_VEIL;
    double xfade_pos = 1.0; // 0..1 crossfade from prev_scene -> active_scene
    double cur_vol = 0.0;
    double gate = 0.0;
    uint32_t timer_rev = 0;
    double remaining = -1.0, total = -1.0;

    std::atomic<uint32_t> remain_tenths{UINT32_MAX};
    std::atomic<uint32_t> finished_flag{0};
    std::atomic<uint32_t> applied_timer_rev{0};

    // Lock-free visual telemetry (relaxed atomics, read only by foreground Canvas)
    std::atomic<float> tel_low{0.0f};
    std::atomic<float> tel_mid{0.0f};
    std::atomic<float> tel_high{0.0f};
    std::atomic<float> tel_pulse{0.0f};
    std::atomic<float> tel_env{0.0f};
    double sm_low = 0.0, sm_mid = 0.0, sm_high = 0.0, sm_pulse = 0.0, sm_env = 0.0;

    std::atomic<uint32_t> pause_reset_epoch{0};
    uint32_t seen_pause_epoch = 0;
    bool pending_pause_reset = false;
    std::atomic<int32_t> active_scene_id{STILL_SCENE_VEIL};

    // Pre-allocated 12-channel ring buffer & chunk scratch buffers (zero RT allocations)
    std::atomic<bool> render_busy{false};
    struct RenderBusyGuard {
        std::atomic<bool> &flag;
        bool acquired;
        explicit RenderBusyGuard(std::atomic<bool> &f)
            : flag(f), acquired(!f.exchange(true, std::memory_order_acquire)) {}
        ~RenderBusyGuard() {
            if (acquired) flag.store(false, std::memory_order_release);
        }
    };
    uint64_t write_pos = 0;
    std::array<uint64_t, STILL_SCENE_EMITTERS> read_pos{};
    std::array<std::atomic<uint64_t>, STILL_SCENE_EMITTERS> missed_frames{};
    std::array<std::array<float, RING_FRAMES>, STILL_SCENE_EMITTERS> ring_buf{};
    std::array<std::array<float, SYNTH_CHUNK>, STILL_SCENE_EMITTERS> synth_buf{};
    std::array<std::array<float, SYNTH_CHUNK>, STILL_SCENE_EMITTERS> tmp_buf{};

    void mark_paused() {
        pause_reset_epoch.fetch_add(1, std::memory_order_release);
    }

    SceneEngineImpl(double sampleRate, uint64_t seed) : fs(sampleRate) {
        scenes[STILL_SCENE_VEIL]     = std::make_unique<VeilV3>(fs, seed + 101);
        scenes[STILL_SCENE_CABIN]    = std::make_unique<CabinV3>(fs, seed + 202);
        scenes[STILL_SCENE_CANOPY]   = std::make_unique<CanopyV3>(fs, seed + 303);
        scenes[STILL_SCENE_UNDERTOW] = std::make_unique<UndertowV3>(fs, seed + 404);
        scenes[STILL_SCENE_RAIN]     = std::make_unique<RainV3>(fs, seed + 505);
        scenes[STILL_SCENE_STEAM]    = std::make_unique<SteamV3>(fs, seed + 606);
        scenes[STILL_SCENE_DRIFT]    = std::make_unique<DriftV3>(fs, seed + 707);
        scenes[STILL_SCENE_TRAIN]    = std::make_unique<TrainV3>(fs, seed + 808);
        target.sceneId = STILL_SCENE_VEIL;
        target.volume = 0.7f;
        target.primary = target.secondary = target.tertiary = 0.5;
    }

    int submit(const StillSceneControls &ctrl) {
#ifndef NDEBUG
        SubmitGuard guard(submitting);
#endif
        if (ctrl.sceneId < 0 || ctrl.sceneId >= STILL_SCENE_COUNT) return 0;
        if (!std::isfinite(ctrl.volume) || ctrl.volume < 0.0f || ctrl.volume > 1.0f) return 0;
        if (!std::isfinite(ctrl.primary) || !std::isfinite(ctrl.secondary) || !std::isfinite(ctrl.tertiary)) return 0;
        if (!std::isfinite(ctrl.timerSeconds) || ctrl.timerSeconds < 0.0 || ctrl.timerSeconds > 28800.0) return 0;
        if (!std::isfinite(ctrl.timerStartRemaining) || ctrl.timerStartRemaining < -1.0 || ctrl.timerStartRemaining > 28800.0) return 0;
        auto w = write_idx.load(std::memory_order_relaxed);
        if (w - read_idx.load(std::memory_order_acquire) >= 64) return 0;
        queue[w % 64] = ctrl;
        write_idx.store(w + 1, std::memory_order_release);
        return 1;
    }

    void render_all_12_chunk(uint32_t frames) {
        uint32_t n = std::min(frames, SYNTH_CHUNK);
        // Drain lock-free control queue
        auto rd = read_idx.load(std::memory_order_relaxed);
        auto wr = write_idx.load(std::memory_order_acquire);
        while (rd != wr) {
            target = queue[rd % 64];
            rd++;
        }
        read_idx.store(rd, std::memory_order_release);

        if (target.timerRevision != timer_rev) {
            timer_rev = target.timerRevision;
            remaining = total = (target.timerSeconds > 0.0) ? target.timerSeconds : -1.0;
            if (target.timerStartRemaining >= 0.0 && total > 0.0) {
                remaining = std::min(total, target.timerStartRemaining);
            }
            finished_flag.store(0, std::memory_order_relaxed);
        }

        if (pending_pause_reset) {
            pending_pause_reset = false;
            gate = 0.0;
            xfade_pos = 1.0;
            active_scene = prev_scene = target.sceneId;
            cur_vol = std::clamp((double)target.volume, 0.0, 1.0);
            scenes[active_scene]->snap_controls(target.primary, target.secondary, target.tertiary);
            sm_low = sm_mid = sm_high = sm_pulse = sm_env = 0.0;
        }

        if (target.sceneId != active_scene) {
            if (gate < 5e-4) {
                prev_scene = active_scene = target.sceneId;
                xfade_pos = 1.0;
                scenes[active_scene]->snap_controls(target.primary, target.secondary, target.tertiary);
            } else if (xfade_pos >= 1.0) {
                prev_scene = active_scene;
                active_scene = target.sceneId;
                xfade_pos = 0.0;
                // Snap controls immediately on the newly entering scene so no stale slider jump occurs
                scenes[active_scene]->snap_controls(target.primary, target.secondary, target.tertiary);
            } else if (target.sceneId == prev_scene) {
                // Smooth reversal: swap roles and invert crossfade angle continuously
                std::swap(active_scene, prev_scene);
                xfade_pos = 1.0 - xfade_pos;
                scenes[active_scene]->set_controls(target.primary, target.secondary, target.tertiary);
            }
            // Else: third scene requested mid-fade; keep target.sceneId latched and finish
            // the current <180 ms crossfade first so prev_scene is never abruptly cut.
        } else {
            scenes[active_scene]->set_controls(target.primary, target.secondary, target.tertiary);
        }

        float *out_ptrs[STILL_SCENE_EMITTERS];
        for (int c = 0; c < STILL_SCENE_EMITTERS; ++c) out_ptrs[c] = synth_buf[c].data();

        bool is_playing = (target.playing != 0) && (finished_flag.load(std::memory_order_relaxed) == 0);

        // If completely silent and paused, zero cleanly with minimal CPU
        if (!is_playing && gate < 5e-4) {
            gate = 0.0;
            active_scene_id.store(active_scene, std::memory_order_relaxed);
            for (int c = 0; c < STILL_SCENE_EMITTERS; ++c) std::fill_n(synth_buf[c].data(), n, 0.0f);
            remain_tenths.store(remaining < 0.0 ? UINT32_MAX : (uint32_t)std::llround(remaining * 10.0), std::memory_order_relaxed);
            applied_timer_rev.store(timer_rev, std::memory_order_release);
            tel_low.store(0.0f, std::memory_order_relaxed);
            tel_mid.store(0.0f, std::memory_order_relaxed);
            tel_high.store(0.0f, std::memory_order_relaxed);
            tel_pulse.store(0.0f, std::memory_order_relaxed);
            tel_env.store(0.0f, std::memory_order_relaxed);
            return;
        }

        scenes[active_scene]->render_12(out_ptrs, n);
        double active_trim = scene_loudness_trim(active_scene);

        bool crossfading = (xfade_pos < 1.0) && (prev_scene != active_scene);
        if (crossfading) {
            float *tmp_ptrs[STILL_SCENE_EMITTERS];
            for (int c = 0; c < STILL_SCENE_EMITTERS; ++c) tmp_ptrs[c] = tmp_buf[c].data();
            scenes[prev_scene]->render_12(tmp_ptrs, n);
        }
        double prev_trim = scene_loudness_trim(prev_scene);

        const double vol_sm = 1.0 - std::exp(-1.0 / (fs * 0.08));
        const double gate_sm = 1.0 - std::exp(-1.0 / (fs * 0.30));
        const double xfade_step = 1.0 / (fs * 0.18); // 180 ms equal-power crossfade!

        double e_low = 0.0, e_mid = 0.0, e_high = 0.0, pk_hi = 0.0;

        for (uint32_t i = 0; i < n; ++i) {
            cur_vol += (std::clamp((double)target.volume, 0.0, 1.0) - cur_vol) * vol_sm;
            bool run_play = (target.playing != 0) && (finished_flag.load(std::memory_order_relaxed) == 0);
            gate = clean(gate + ((run_play ? 1.0 : 0.0) - gate) * gate_sm);

            double tf = 1.0;
            if (remaining >= 0.0) {
                if (run_play) remaining = std::max(0.0, remaining - 1.0 / fs);
                tf = std::min(1.0, remaining / std::min(60.0, total * 0.5));
                tf = tf * tf * (3.0 - 2.0 * tf);
                if (remaining == 0.0) finished_flag.store(1, std::memory_order_relaxed);
            }

            double master = cur_vol * gate * tf;
            double w_act = active_trim, w_prv = 0.0;
            if (crossfading && xfade_pos < 1.0) {
                double ang = xfade_pos * PI * 0.5;
                w_act = std::sin(ang) * active_trim;
                w_prv = std::cos(ang) * prev_trim;
                xfade_pos = std::min(1.0, xfade_pos + xfade_step);
            }

            for (int c = 0; c < STILL_SCENE_EMITTERS; ++c) {
                double s = (double)synth_buf[c][i] * w_act + (crossfading ? (double)tmp_buf[c][i] * w_prv : 0.0);
                s = soft_clip(s * master, 0.55);
                synth_buf[c][i] = (float)s;
                double s2 = s * s;
                if (c < 4) e_low += s2;
                else if (c < 8) e_mid += s2;
                else {
                    e_high += s2;
                    pk_hi = std::max(pk_hi, std::abs(s));
                }
            }
        }

        remain_tenths.store(remaining < 0.0 ? UINT32_MAX : (uint32_t)std::llround(remaining * 10.0), std::memory_order_relaxed);
        applied_timer_rev.store(timer_rev, std::memory_order_release);
        active_scene_id.store(active_scene, std::memory_order_relaxed);

        // Update lock-free visual telemetry (normalized perceptual RMS -> [0..1])
        double inv = 1.0 / std::max(1.0, (double)(n * 4));
        double rl = std::clamp(std::sqrt(e_low * inv) * 5.2, 0.0, 1.0);
        double rm = std::clamp(std::sqrt(e_mid * inv) * 5.2, 0.0, 1.0);
        double rh = std::clamp(std::sqrt(e_high * inv) * 5.6, 0.0, 1.0);
        double rp = std::clamp(pk_hi * 2.8, 0.0, 1.0);
        double re = std::clamp((rl + rm + rh) * 0.42, 0.0, 1.0);

        double dt_blk = (double)n / fs;
        double a_slow = 1.0 - std::exp(-dt_blk / 0.14);
        double a_fast = 1.0 - std::exp(-dt_blk / 0.06);
        sm_low   += a_slow * (rl - sm_low);
        sm_mid   += a_slow * (rm - sm_mid);
        sm_high  += a_slow * (rh - sm_high);
        sm_pulse += a_fast * (rp - sm_pulse);
        sm_env   += a_slow * (re - sm_env);

        tel_low.store((float)sm_low, std::memory_order_relaxed);
        tel_mid.store((float)sm_mid, std::memory_order_relaxed);
        tel_high.store((float)sm_high, std::memory_order_relaxed);
        tel_pulse.store((float)sm_pulse, std::memory_order_relaxed);
        tel_env.store((float)sm_env, std::memory_order_relaxed);
    }

    void render_channel(int32_t ch_idx, int64_t sampleTime, float *dst, uint32_t frames) {
        (void)sampleTime;
        if (!dst || frames == 0) return;
        if (ch_idx < 0 || ch_idx >= STILL_SCENE_EMITTERS) {
            std::fill_n(dst, frames, 0.0f);
            return;
        }
        const size_t ch = (size_t)ch_idx;
        RenderBusyGuard guard(render_busy);
        if (!guard.acquired) {
            missed_frames[ch].fetch_add(frames, std::memory_order_relaxed);
            std::fill_n(dst, frames, 0.0f);
            return;
        }
        const uint32_t pe = pause_reset_epoch.load(std::memory_order_acquire);
        if (pe != seen_pause_epoch) {
            seen_pause_epoch = pe;
            for (size_t c = 0; c < STILL_SCENE_EMITTERS; ++c) {
                read_pos[c] = write_pos;
                missed_frames[c].store(0, std::memory_order_relaxed);
            }
            pending_pause_reset = true;
        }
        const uint64_t missed = missed_frames[ch].exchange(0, std::memory_order_relaxed);
        read_pos[ch] += missed;
        uint32_t done = 0;
        while (done < frames) {
            if (write_pos > read_pos[ch] && (write_pos - read_pos[ch]) > RING_FRAMES) {
                uint64_t earliest_avail = write_pos - RING_FRAMES;
                uint64_t behind = earliest_avail - read_pos[ch];
                uint64_t rem = (uint64_t)(frames - done);
                if (behind < rem) {
                    std::fill_n(dst + done, (size_t)behind, 0.0f);
                    read_pos[ch] = earliest_avail;
                    done += (uint32_t)behind;
                } else {
                    // Entire remaining callback overwritten (including exact ring boundary):
                    // silence this callback and snap in phase with write_pos so the emitter recovers.
                    std::fill_n(dst + done, (size_t)rem, 0.0f);
                    read_pos[ch] = write_pos;
                    done = frames;
                }
                if (done >= frames) break;
            }
            uint32_t slice = std::min(frames - done, RING_FRAMES / 2);
            uint64_t needed = read_pos[ch] + slice;
            while (write_pos < needed) {
                uint32_t to_synth = (uint32_t)std::min<uint64_t>(needed - write_pos, SYNTH_CHUNK);
                render_all_12_chunk(to_synth);
                uint32_t w_off = (uint32_t)(write_pos & RING_MASK);
                uint32_t first = std::min(to_synth, RING_FRAMES - w_off);
                uint32_t second = to_synth - first;
                for (size_t c = 0; c < STILL_SCENE_EMITTERS; ++c) {
                    std::memcpy(ring_buf[c].data() + w_off, synth_buf[c].data(), first * sizeof(float));
                    if (second > 0) {
                        std::memcpy(ring_buf[c].data(), synth_buf[c].data() + first, second * sizeof(float));
                    }
                }
                write_pos += to_synth;
            }
            uint32_t r_off = (uint32_t)(read_pos[ch] & RING_MASK);
            uint32_t first = std::min(slice, RING_FRAMES - r_off);
            uint32_t second = slice - first;
            std::memcpy(dst + done, ring_buf[ch].data() + r_off, first * sizeof(float));
            if (second > 0) {
                std::memcpy(dst + done + first, ring_buf[ch].data(), second * sizeof(float));
            }
            read_pos[ch] += slice;
            done += slice;
        }
    }
};

} // namespace still_v3
