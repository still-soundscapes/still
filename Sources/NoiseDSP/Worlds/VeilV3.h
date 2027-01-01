#pragma once
#include "../DSPPrimitives.h"

namespace still_v3 {

// ============================================================================
// 0. VeilV3 — 12-Emitter Spectral-Decoupled Drifting Noise (Brown <-> Pink <-> White)
// ============================================================================
struct VeilV3 : V3SceneBase {
    struct EmitterState {
        RNG rng;
        DualFractionalNoise brown, pink;
        Biquad hp, lp;
        OUProcess drift_ou;
        double base_lo = 30.0, base_hi = 1000.0;
    };
    std::array<EmitterState, 12> em;
    RNG shared_bass_rng;
    DualFractionalNoise shared_bass_fn;
    Biquad shared_bass_hp, shared_bass_lp;

    VeilV3(double sampleRate, uint64_t seed) : shared_bass_rng(seed + 999) {
        fs = sampleRate;
        shared_bass_fn.configure(1.95, fs);
        shared_bass_hp.set_hp(28.0, 0.72, fs);
        shared_bass_lp.set_lp(240.0, 0.72, fs);

        for (int i = 0; i < 12; ++i) {
            em[i].rng.reseed(seed + (uint64_t)i * 7919ULL + 17ULL);
            em[i].brown.configure(1.95, fs);
            em[i].pink.configure(1.02, fs);
            em[i].drift_ou = {0.0, 5.5 + 0.7 * (i % 4), 0.30};
            if (i < 4) {
                em[i].base_lo = 28.0; em[i].base_hi = 460.0;
            } else if (i < 8) {
                em[i].base_lo = 170.0; em[i].base_hi = 4200.0;
            } else {
                em[i].base_lo = 1150.0; em[i].base_hi = 14500.0;
            }
            em[i].hp.set_hp(em[i].base_lo, 0.707, fs);
            em[i].lp.set_lp(em[i].base_hi, 0.707, fs);
        }
    }

    static void layout(double p0, double p1, double p2, StillSceneLayout &out) {
        (void)p0;
        out.reverbEnable = 1;
        out.reverbPreset = 0;
        out.reverbLevelDB = -20.0f;
        out.motionSpeed = (float)(p1 <= 0.01 ? 0.0 : lerp(0.25, 1.45, p1));

        double r_deep = lerp(0.85, 1.85, p2);
        double r_hor  = lerp(0.80, 1.95, p2);
        double r_can  = lerp(0.85, 2.10, p2);
        double el_can_lo = lerp(16.0, 30.0, p2);
        double el_can_hi = lerp(44.0, 76.0, p2);

        for (int i = 0; i < 4; ++i) {
            spherical_xyz(r_deep, -135.0 + i * 90.0, -24.0 + (i % 2) * 14.0, out.emitters[i]);
            set_motion(out.emitters[i], 0.02f, STILL_MOTION_BREATHE, 29.0f, (float)lerp(0.10, 0.36, p2), i * PI * 0.5);
        }
        for (int i = 0; i < 4; ++i) {
            cylindrical_xyz(r_hor, -105.0 + i * 90.0, -0.10 + (i % 2) * 0.28, out.emitters[4 + i]);
            set_motion(out.emitters[4 + i], 0.03f, STILL_MOTION_ORBIT, 37.0f, 0.0f, i * 0.8);
        }
        for (int i = 0; i < 4; ++i) {
            spherical_xyz(r_can, -75.0 + i * 90.0, lerp(el_can_lo, el_can_hi, (double)i / 3.0), out.emitters[8 + i]);
            set_motion(out.emitters[8 + i], 0.04f, STILL_MOTION_OVERHEAD_ARC, -23.0f, 0.0f, i * PI * 0.25);
        }
    }

    void render_12(float *const *ch, uint32_t frames) override {
        smooth_controls(frames);
        uint32_t CTRL = std::max(64u, (uint32_t)std::round(fs / 375.0));
        double dt_ctrl = (double)CTRL / fs;

        double w_brown = std::max(0.0, 1.0 - 2.0 * p0);
        double w_white = std::max(0.0, 2.0 * p0 - 1.0);
        double w_pink  = 1.0 - w_brown - w_white;

        constexpr double kBrownNorm = 0.145;
        constexpr double kPinkNorm  = 0.34;
        constexpr double kWhiteNorm = 0.22;

        double shade_comp = db2lin(lerp(4.5, -5.5, p0));
        double g_deep = db2lin(lerp(5.5, -15.5, p0)) * 0.14 * shade_comp;
        double g_hor  = db2lin(lerp(-8.0, 1.5, p0))  * 0.25 * shade_comp;
        double g_can  = db2lin(lerp(-24.0, 4.5, p0)) * 0.23 * shade_comp;
        double drift_depth = lerp(0.04, 0.45, p1);

        for (uint32_t n = 0; n < frames; ++n) {
            if ((sample_idx % CTRL) == 0) {
                for (int i = 0; i < 12; ++i) {
                    double d = em[i].drift_ou.step(em[i].rng, dt_ctrl) * drift_depth;
                    double lo = std::clamp(em[i].base_lo * std::exp2(d * 0.5), 22.0, em[i].base_hi * 0.5);
                    double hi = std::clamp(em[i].base_hi * std::exp2(d), lo * 1.6, fs * 0.42);
                    em[i].hp.set_hp(lo, 0.707, fs);
                    em[i].lp.set_lp(hi, 0.707, fs);
                }
            }
            ++sample_idx;

            double sb = shared_bass_lp.process(shared_bass_hp.process(shared_bass_fn.process(shared_bass_rng.normal()))) * kBrownNorm;
            for (int i = 0; i < 12; ++i) {
                double x = em[i].rng.normal();
                double colored = 0.0;
                if (w_brown > 1e-4) colored += w_brown * em[i].brown.process(x) * kBrownNorm;
                if (w_pink  > 1e-4) colored += w_pink  * em[i].pink.process(x) * kPinkNorm;
                if (w_white > 1e-4) colored += w_white * x * kWhiteNorm;

                double y = em[i].lp.process(em[i].hp.process(colored));
                if (i < 4) {
                    double coh = lerp(0.42, 0.20, p0);
                    y = (coh * sb + std::sqrt(1.0 - coh * coh) * y) * g_deep;
                } else if (i < 8) {
                    y *= g_hor;
                } else {
                    y *= g_can;
                }
                ch[i][n] = (float)soft_clip(y, 0.85);
            }
        }
    }
};

} // namespace still_v3
