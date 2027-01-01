#pragma once
#include "../DSPPrimitives.h"

namespace still_v3 {

// ============================================================================
// 5. SteamV3 — Hollow Cast-Iron Radiator Pipes + Mono Boiler + Wide Airy Vapor
//    In-app polish: added slow non-repeating valve/pipe-resonance drift + wider slider travel!
// ============================================================================
struct SteamV3 : V3SceneBase {
    RNG rng;
    Biquad boil_hp, boil_lp1, boil_lp2, boil_notch83;
    Biquad pipe_60, pipe_125, pipe_155, pipe_248, pipe_298;
    Biquad boil_post1, boil_post2;

    RNG pipe_rng[2];
    HollowTubeComb tube_a[2], tube_b[2];
    Biquad hollow_hp[2], hollow_scoop[2], hollow_bp1[2], hollow_bp2[2], hollow_lp[2];

    RNG mid_rng[2];
    Biquad lmid_hp[2], lmid_lp[2], lmid_pk914[2];
    Biquad mid_hp[2], mid_lp[2], mid_pk2400[2];

    RNG jet_rng[6];
    Biquad jet_hp1[6], jet_hp2[6], jet_pk3030[6], jet_pk3560[6], jet_pk6700[6], jet_lp1[6], jet_lp2[6];

    OUProcess ou_slow{0.0, 3.2, 0.92};
    OUProcess ou_med{0.0, 1.2, 0.85};
    OUProcess ou_jet{0.0, 2.6, 0.92};
    OUProcess ou_valve{0.0, 17.0, 0.60}; // Slow macro boiler-cycle variability!
    OUProcess ou_pipe{0.0, 13.0, 0.48};  // Gentle pipe timbre wander!
    Biquad boil_agit_lp;
    double lagged_p = 0.0;
    double mod_boil = 1.0, mod_mid = 1.0, mod_jet = 1.0;

    SteamV3(double sampleRate, uint64_t seed) : rng(seed) {
        fs = sampleRate;
        boil_hp.set_hp(50.0, 0.80, fs);
        boil_lp1.set_lp(205.0, 0.85, fs);
        boil_lp2.set_lp(235.0, 0.80, fs);
        boil_notch83.set_peak(83.0, 2.8, -5.8, fs);
        pipe_60.set_bp(60.5, 2.6, fs);
        pipe_125.set_bp(125.0, 4.0, fs);
        pipe_155.set_bp(155.0, 3.6, fs);
        pipe_248.set_bp(248.0, 8.0, fs);
        pipe_298.set_bp(298.0, 11.0, fs);
        boil_post1.set_lp(275.0, 0.92, fs);
        boil_post2.set_lp(290.0, 0.88, fs);

        double d_a[2] = {1.09, 1.12};
        double d_b[2] = {3.28, 3.35};
        for (int i = 0; i < 2; ++i) {
            pipe_rng[i].reseed(seed + 111 + i * 37);
            tube_a[i].configure(d_a[i], 0.72, 0.45, fs);
            tube_b[i].configure(d_b[i], 0.68, 0.38, fs);
            hollow_hp[i].set_hp(250.0, 0.85, fs);
            hollow_scoop[i].set_peak(560.0, 1.2, -9.0, fs);
            hollow_bp1[i].set_peak(914.0, 9.0, 7.0, fs);
            hollow_bp2[i].set_peak(2396.0, 9.5, 6.0, fs);
            hollow_lp[i].set_lp(3900.0, 0.75, fs);

            mid_rng[i].reseed(seed + 222 + i * 43);
            lmid_hp[i].set_hp(440.0, 0.707, fs);
            lmid_lp[i].set_lp(1250.0, 0.707, fs);
            lmid_pk914[i].set_peak(914.0, 5.5, 3.2, fs);
            mid_hp[i].set_hp(1050.0, 0.75, fs);
            mid_lp[i].set_lp(2850.0, 0.707, fs);
            mid_pk2400[i].set_peak(2396.0, 6.0, 3.2, fs);
        }

        for (int i = 0; i < 6; ++i) {
            jet_rng[i].reseed(seed + 333 + i * 61);
            jet_hp1[i].set_hp(2200.0, 0.707, fs);
            jet_hp2[i].set_hp(1650.0, 0.707, fs);
            jet_pk3030[i].set_peak(3029.0, 6.5, 2.8, fs);
            jet_pk3560[i].set_peak(3557.0, 6.0, 3.4, fs);
            jet_pk6700[i].set_peak(6750.0, 1.35, 5.2, fs);
            jet_lp1[i].set_lp(10400.0, 0.90, fs);
            jet_lp2[i].set_lp(11400.0, 0.85, fs);
        }
        boil_agit_lp.set_lp(3.2, 0.707, fs);
    }

    static void layout(double p0, double p1, double p2, StillSceneLayout &out) {
        (void)p1;
        out.reverbEnable = 1;
        out.reverbPreset = 0;
        out.reverbLevelDB = (float)lerp(-13.0, -7.5, p2);
        out.motionSpeed = (float)lerp(0.65, 1.25, p0);

        double pipe_spread = lerp(10.0, 72.0, p2);
        float pipe_rev = (float)lerp(0.08, 0.28, p2);

        spherical_xyz(1.15, -8.0, -14.0, out.emitters[0]);
        spherical_xyz(1.15,  8.0, -14.0, out.emitters[1]);
        spherical_xyz(1.10, -pipe_spread * 0.65, -2.0, out.emitters[2]);
        spherical_xyz(1.10,  pipe_spread * 0.65, -2.0, out.emitters[3]);
        spherical_xyz(1.20, -pipe_spread, 8.0, out.emitters[4]);
        spherical_xyz(1.20,  pipe_spread, 8.0, out.emitters[5]);
        for (int i = 0; i < 6; ++i) {
            set_motion(out.emitters[i], (i >= 2) ? pipe_rev : 0.08f, STILL_MOTION_BREATHE, 21.0f + i * 3.0f, 0.06f, i * 1.1);
        }
        double jaz[6] = {-78.0, 78.0, -118.0, 118.0, -155.0, 155.0};
        double jel[6] = {18.0, 18.0, 34.0, 34.0, 52.0, 52.0};
        for (int i = 0; i < 6; ++i) {
            spherical_xyz(1.30, jaz[i], jel[i], out.emitters[6 + i]);
            set_motion(out.emitters[6 + i], 0.08f, (i >= 4) ? STILL_MOTION_OVERHEAD_ARC : STILL_MOTION_WANDER, (i >= 4 && i % 2 != 0 ? -1.0f : 1.0f) * (23.0f + i * 3.0f), 0.18f, i * 1.05);
        }
    }

    void render_12(float *const *ch, uint32_t frames) override {
        smooth_controls(frames);
        uint32_t CTRL = std::max(32u, (uint32_t)std::round(fs / 750.0));
        double dt_ctrl = (double)CTRL / fs;
        double lag_a = 1.0 - std::exp(-dt_ctrl / 0.35);

        double g_boil   = db2lin(lerp(-5.5, 4.5, p0)) * 0.62;
        double g_hollow = db2lin(lerp(-4.5, 4.5, p0)) * lerp(0.75, 1.45, p2) * 0.054;
        double g_mid    = db2lin(lerp(-5.0, 3.5, p0)) * 0.055;
        double g_jet    = db2lin(lerp(-9.5, 4.5, p1)) * 0.095;
        double jet_lp_base = lerp(4800.0, 12600.0, p1);
        double sw_scale = lerp(0.65, 1.35, p0);

        for (uint32_t n = 0; n < frames; ++n) {
            if ((sample_idx % CTRL) == 0) {
                double ps = ou_slow.step(rng, dt_ctrl) * sw_scale;
                double pm = ou_med.step(rng, dt_ctrl) * sw_scale;
                double jd = ou_jet.step(rng, dt_ctrl);
                double vd = ou_valve.step(rng, dt_ctrl);
                double pd = ou_pipe.step(rng, dt_ctrl);
                lagged_p += lag_a * (ps - lagged_p);
                mod_boil = db2lin(std::clamp(ps * 1.8 + pm * 0.90 + vd * 1.6, -5.8, 5.8));
                mod_mid  = db2lin(std::clamp(lagged_p * 1.5 + pm * 0.75 + vd * 1.2, -5.0, 5.0));
                mod_jet  = db2lin(std::clamp(lagged_p * 1.65 + jd * 0.95 + vd * 1.8, -5.5, 5.5));
                double jet_lp_hz = std::clamp(jet_lp_base * std::exp2(pd * 0.25), 3200.0, fs * 0.42);
                for (int i = 0; i < 6; ++i) {
                    jet_lp1[i].set_lp(jet_lp_hz, 0.88, fs);
                    jet_lp2[i].set_lp(std::min(jet_lp_hz * 1.08, fs * 0.43), 0.85, fs);
                }
                for (int i = 0; i < 2; ++i) {
                    tube_a[i].fb = std::clamp(0.72 + 0.06 * pd, 0.62, 0.82);
                    tube_b[i].fb = std::clamp(0.68 - 0.05 * pd, 0.58, 0.78);
                }
            }
            ++sample_idx;

            double agit = 1.0 + std::clamp(boil_agit_lp.process(rng.normal()) * 2.6, -0.26, 0.26);
            double bn = rng.normal();
            double base_b = boil_notch83.process(boil_lp2.process(boil_lp1.process(boil_hp.process(bn))));
            double pipes = pipe_60.process(bn) * 0.85 + pipe_125.process(bn) * 1.18 +
                           pipe_155.process(bn) * 0.44 + pipe_248.process(bn) * 0.74 +
                           pipe_298.process(bn) * 0.34;
            double boil_mono = boil_post2.process(boil_post1.process(base_b * 0.48 + pipes)) * mod_boil * agit * g_boil;
            ch[0][n] = (float)soft_clip(boil_mono, 1.0);
            ch[1][n] = (float)soft_clip(boil_mono, 1.0);

            for (int i = 0; i < 2; ++i) {
                double pn = pipe_rng[i].normal();
                double excited = hollow_hp[i].process(pn);
                double hw = 0.55 * tube_a[i].process(excited) + 0.45 * tube_b[i].process(excited);
                hw = hollow_lp[i].process(hollow_bp2[i].process(hollow_bp1[i].process(hollow_scoop[i].process(hw))));
                ch[2 + i][n] = (float)soft_clip(hw * mod_mid * g_hollow, 1.0);

                double mn = mid_rng[i].normal();
                double lm = lmid_pk914[i].process(lmid_lp[i].process(lmid_hp[i].process(mn))) * 0.45;
                double md = mid_pk2400[i].process(mid_lp[i].process(mid_hp[i].process(mid_rng[i].normal())));
                ch[4 + i][n] = (float)soft_clip((lm + md) * mod_mid * g_mid, 1.0);
            }

            for (int p = 0; p < 3; ++p) {
                int iL = 2 * p, iR = 2 * p + 1;
                double j1 = jet_lp2[iL].process(jet_lp1[iL].process(
                            jet_pk6700[iL].process(jet_pk3560[iL].process(jet_pk3030[iL].process(
                            jet_hp2[iL].process(jet_hp1[iL].process(jet_rng[iL].normal())))))));
                double j2 = jet_lp2[iR].process(jet_lp1[iR].process(
                            jet_pk6700[iR].process(jet_pk3560[iR].process(jet_pk3030[iR].process(
                            jet_hp2[iR].process(jet_hp1[iR].process(jet_rng[iR].normal())))))));
                ch[6 + iL][n] = (float)soft_clip(j1 * mod_jet * g_jet, 1.0);
                ch[6 + iR][n] = (float)soft_clip((-0.62 * j1 + 0.78 * j2) * mod_jet * g_jet, 1.0);
            }
        }
    }
};

} // namespace still_v3
