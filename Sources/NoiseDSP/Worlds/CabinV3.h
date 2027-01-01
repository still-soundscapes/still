#pragma once
#include "../DSPPrimitives.h"

namespace still_v3 {

// ============================================================================
// 1. CabinV3 — Wooden Cabin Rain on Shingled Roof (Light Mist <-> Heavy Downpour)
// ============================================================================
struct CabinV3 : V3SceneBase {
    struct RoofDrop {
        bool active = false;
        int age = 0, max_age = 0, atk = 48;
        double rafter_dec = 0.001, thud_dec = 0.0025, tick_dec = 0.007, amp = 0.0;
        double rafter_gain = 0.0;
        int em = 8, cav_em = 0;
        Biquad rafter_bp, thud_bp, patter_bp;
    };
    static constexpr int MAX_DROPS = 96;
    std::array<RoofDrop, MAX_DROPS> drops;
    int drop_cursor = 0;
    double next_drop_samps = 120.0;

    struct EaveDrip {
        bool active = false;
        int age = 0, max_age = 0, atk = 18;
        double dec = 0.004, amp = 0.0;
        int em = 4;
        Biquad bp;
    };
    static constexpr int MAX_DRIPS = 16;
    std::array<EaveDrip, MAX_DRIPS> drips;
    int drip_cursor = 0;
    double next_drip_samps = 6000.0;

    RNG rng;
    DualFractionalNoise cav_shared_fn;
    Biquad cav_sh_hp1, cav_sh_hp2, cav_sh_pk, cav_sh_lp;
    RNG cav_rng[4];
    DualFractionalNoise cav_fn[4];
    Biquad cav_hp1[4], cav_hp2[4], cav_pk[4], cav_lp[4];
    RNG ext_rng[4];
    DualFractionalNoise ext_fn[4];
    Biquad ext_hp[4], ext_pk[4], ext_lp[4];
    OUProcess rain_drift{0.0, 28.0, 0.35};
    double drift_tgt = 1.0, drift_env = 1.0;
    Biquad roof_lp[4];

    CabinV3(double sampleRate, uint64_t seed) : rng(seed) {
        fs = sampleRate;
        cav_shared_fn.configure(0.92, fs);
        cav_sh_hp1.set_hp(98.0, 0.85, fs);
        cav_sh_hp2.set_hp(84.0, 0.72, fs);
        cav_sh_pk.set_peak(142.0, 1.85, 6.5, fs);
        cav_sh_lp.set_lp(255.0, 0.75, fs);

        for (int i = 0; i < 4; ++i) {
            cav_rng[i].reseed(seed + 100 + i * 37);
            cav_fn[i].configure(0.92, fs);
            cav_hp1[i].set_hp(98.0 + i * 4.0, 0.85, fs);
            cav_hp2[i].set_hp(84.0, 0.72, fs);
            cav_pk[i].set_peak(138.0 + i * 5.0, 1.80, 6.0, fs);
            cav_lp[i].set_lp(265.0, 0.75, fs);

            ext_rng[i].reseed(seed + 200 + i * 53);
            ext_fn[i].configure(0.85, fs);
            ext_hp[i].set_hp(320.0 + i * 25.0, 0.72, fs);
            ext_pk[i].set_peak(740.0 + i * 55.0, 0.85, 3.2, fs);
            ext_lp[i].set_lp(1850.0, 0.70, fs);
            roof_lp[i].set_lp(3100.0, 0.65, fs);
        }
    }

    void spawn_roof_drop(double intensity) {
        auto &d = drops[drop_cursor];
        drop_cursor = (drop_cursor + 1) % MAX_DROPS;
        d.active = true;
        d.age = 0;
        double atk_ms = rng.uniform(0.8, 2.0);
        d.atk = std::max(8, (int)(atk_ms * 0.001 * fs));
        double rafter_ms = rng.uniform(16.0, 38.0);
        double thud_ms   = rng.uniform(7.5, 20.0);
        double tick_ms   = rng.uniform(2.6, 8.0);
        d.rafter_dec = 1.0 / (rafter_ms * 0.001 * fs);
        d.thud_dec   = 1.0 / (thud_ms * 0.001 * fs);
        d.tick_dec   = 1.0 / (tick_ms * 0.001 * fs);
        d.max_age = d.atk + (int)(rafter_ms * 3.8 * 0.001 * fs);

        double u = rng.uniform();
        double sz = std::pow(u, 1.65);
        bool heavy = (u > 0.80);
        double close_shingle = heavy ? rng.uniform(1.65, 2.85) : 1.0;
        d.amp = (0.18 + 0.62 * sz) * close_shingle * std::clamp(intensity, 0.55, 1.55);
        d.rafter_gain = heavy ? rng.uniform(0.65, 1.25) : rng.uniform(0.18, 0.42);

        d.rafter_bp.reset(); d.rafter_bp.set_bp(std::exp(rng.uniform(std::log(115.0), std::log(245.0))), rng.uniform(2.4, 3.8), fs);
        d.thud_bp.reset();   d.thud_bp.set_bp(std::exp(rng.uniform(std::log(320.0), std::log(920.0))), rng.uniform(1.8, 3.2), fs);
        d.patter_bp.reset(); d.patter_bp.set_bp(std::exp(rng.uniform(std::log(980.0), std::log(2650.0))), rng.uniform(1.1, 1.9), fs);

        int z = (int)(rng.uniform() * 4.0) % 4;
        d.em = 8 + z;
        d.cav_em = z;
    }

    void spawn_eave_drip(double intensity) {
        auto &e = drips[drip_cursor];
        drip_cursor = (drip_cursor + 1) % MAX_DRIPS;
        e.active = true;
        e.age = 0;
        e.atk = std::max(8, (int)(rng.uniform(0.7, 1.6) * 0.001 * fs));
        double d_ms = rng.uniform(6.0, 16.0);
        e.dec = 1.0 / (d_ms * 0.001 * fs);
        e.max_age = e.atk + (int)(d_ms * 4.0 * 0.001 * fs);
        e.bp.reset();
        e.bp.set_bp(std::exp(rng.uniform(std::log(620.0), std::log(1950.0))), rng.uniform(2.2, 3.8), fs);
        e.amp = rng.uniform(0.22, 0.55) * intensity;
        e.em = 4 + ((int)(rng.uniform() * 4.0) % 4);
    }

    static void layout(double p0, double p1, double p2, StillSceneLayout &out) {
        (void)p2;
        out.reverbEnable = 1;
        out.reverbPreset = 0;
        out.reverbLevelDB = (float)lerp(-11.5, -7.5, p1);
        out.motionSpeed = (float)(0.55 + 0.55 * p0);

        double r_in   = lerp(1.65, 0.88, p1);
        double r_roof = lerp(1.38, 1.00, p1);
        float rev_in  = (float)lerp(0.10, 0.26, p1);

        for (int i = 0; i < 4; ++i) {
            cylindrical_xyz(r_in, -135.0 + i * 90.0, -0.15 + (i % 2) * 0.24, out.emitters[i]);
            set_motion(out.emitters[i], rev_in * 0.6f, STILL_MOTION_BREATHE, 23.0f + i * 4.0f, 0.08f, i * 1.4);
        }
        for (int i = 0; i < 4; ++i) {
            spherical_xyz(2.10, -110.0 + i * 90.0, 12.0 + (i % 2) * 14.0, out.emitters[4 + i]);
            set_motion(out.emitters[4 + i], rev_in * 0.8f, STILL_MOTION_ORBIT, 39.0f, 0.0f, i * 1.5);
        }
        double raz[4] = {-55.0, 55.0, -130.0, 130.0};
        double rel[4] = {42.0, 58.0, 68.0, 48.0};
        for (int i = 0; i < 4; ++i) {
            spherical_xyz(r_roof, raz[i], rel[i], out.emitters[8 + i]);
            set_motion(out.emitters[8 + i], rev_in, STILL_MOTION_WANDER, 19.0f + i * 3.0f, 0.14f, i * 1.3);
        }
    }

    void render_12(float *const *ch, uint32_t frames) override {
        smooth_controls(frames);
        uint32_t CTRL = std::max(64u, (uint32_t)std::round(fs / 100.0));
        double dt_ctrl = (double)CTRL / fs;
        double sm = 1.0 - std::exp(-1.0 / (0.120 * fs));

        double p0_sq    = p0 * p0;
        double g_cav    = db2lin(lerp(-1.5, 3.5, p1)) * db2lin(lerp(-3.5, 3.5, p0)) * 0.056;
        double g_ext    = db2lin(lerp(-5.5, 5.5, p0)) * db2lin(lerp(2.0, -3.0, p1)) * 0.16;
        double g_drop   = db2lin(lerp(-12.5, 2.5, p0)) * db2lin(lerp(-6.5, 4.5, p2)) * 0.68;
        double g_rafter = db2lin(lerp(-9.0, 2.5, p0)) * db2lin(lerp(-2.5, 3.5, p1)) * 0.56;
        double base_rate = 14.0 * std::pow(33.0, p0) * lerp(0.70, 1.35, p2);
        double drip_rate = lerp(0.8, 6.5, p0) * lerp(1.15, 0.70, p1);
        double lp_roof  = lerp(1250.0, 3400.0, p2) * lerp(0.72, 1.15, p0);
        double lp_ext   = lerp(1100.0, 2450.0, p0_sq) * lerp(0.85, 1.15, p2) * lerp(1.10, 0.84, p1);

        for (uint32_t n = 0; n < frames; ++n) {
            if ((sample_idx % CTRL) == 0) {
                double dr = rain_drift.step(rng, dt_ctrl);
                drift_tgt = db2lin(std::clamp(dr * 1.1, -1.3, 1.3));
                for (int i = 0; i < 4; ++i) {
                    ext_lp[i].set_lp(lp_ext, 0.68, fs);
                    roof_lp[i].set_lp(lp_roof, 0.65, fs);
                }
            }
            ++sample_idx;

            drift_env += sm * (drift_tgt - drift_env);

            next_drop_samps -= 1.0;
            if (next_drop_samps <= 0.0) {
                double rate = std::max(6.0, base_rate * drift_env);
                spawn_roof_drop(drift_env * lerp(0.55, 1.15, p0));
                double wait = rng.exp_wait(rate);
                if (rng.uniform() < lerp(0.10, 0.30, p0)) wait *= 0.24;
                next_drop_samps = std::max(5.0, wait * fs);
            }

            next_drip_samps -= 1.0;
            if (next_drip_samps <= 0.0) {
                spawn_eave_drip(drift_env);
                next_drip_samps = std::max(120.0, rng.exp_wait(std::max(0.5, drip_rate)) * fs);
            }

            double d_roof[4]{}, d_raft[4]{};
            for (auto &d : drops) {
                if (!d.active) continue;
                double e_raft = soft_atk_dec(d.age, d.atk * 2, d.rafter_dec);
                double e_thud = soft_atk_dec(d.age, d.atk, d.thud_dec);
                double e_tick = soft_atk_dec(d.age, std::max(10, d.atk / 2), d.tick_dec);
                double exc = rng.normal();
                d_roof[d.em - 8] += (d.thud_bp.process(exc * e_thud) * 0.78 +
                                     d.patter_bp.process(exc * e_tick) * 0.56) * d.amp;
                d_raft[d.cav_em] += d.rafter_bp.process(exc * e_raft) * d.amp * d.rafter_gain;
                if (++d.age >= d.max_age) d.active = false;
            }

            double d_eave[4]{};
            for (auto &e : drips) {
                if (!e.active) continue;
                double env = soft_atk_dec(e.age, e.atk, e.dec);
                d_eave[e.em - 4] += e.bp.process(rng.normal() * env) * e.amp;
                if (++e.age >= e.max_age) e.active = false;
            }

            double c_sh = cav_sh_lp.process(cav_sh_pk.process(cav_sh_hp2.process(cav_sh_hp1.process(
                          cav_shared_fn.process(rng.normal())))));

            for (int i = 0; i < 4; ++i) {
                double ci = cav_lp[i].process(cav_pk[i].process(cav_hp2[i].process(cav_hp1[i].process(
                            cav_fn[i].process(cav_rng[i].normal())))));
                double cav_bed = (0.65 * c_sh + 0.76 * ci) * g_cav;
                ch[i][n] = (float)soft_clip(cav_bed + d_raft[i] * g_rafter, 0.92);

                double ex = ext_lp[i].process(ext_pk[i].process(ext_hp[i].process(ext_fn[i].process(ext_rng[i].normal()))));
                ch[4 + i][n] = (float)soft_clip(ex * drift_env * g_ext + d_eave[i] * g_drop * 0.45, 0.92);

                double rd = roof_lp[i].process(d_roof[i]) * g_drop;
                ch[8 + i][n] = (float)soft_clip(rd, 0.92);
            }
        }
    }
};

} // namespace still_v3
