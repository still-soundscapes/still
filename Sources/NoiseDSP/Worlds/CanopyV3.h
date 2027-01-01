#pragma once
#include "../DSPPrimitives.h"

namespace still_v3 {

// ============================================================================
// 2. CanopyV3 — Woodland Breezes Sweeping Through Overhead Rustling Tree Crowns
// ============================================================================
struct CanopyV3 : V3SceneBase {
    struct LeafCrinkle {
        bool active = false;
        int age = 0, max_age = 0, atk = 24;
        double dec = 0.005, amp = 0.0;
        int em = 8;
        Biquad bp;
    };
    static constexpr int MAX_CRINKLES = 40;
    std::array<LeafCrinkle, MAX_CRINKLES> crinkles;
    int cr_cursor = 0;
    double next_cr_samps = 600.0;

    RNG rng;
    GustWave gust;
    double zone_tgt[4]{0.2, 0.2, 0.2, 0.2}, zone_env[4]{0.2, 0.2, 0.2, 0.2};

    RNG bough_rng[4];
    DualFractionalNoise bough_fn[4];
    Biquad bough_hp[4], bough_pk[4], bough_lp[4];

    RNG mid_rng[4];
    DualFractionalNoise mid_fn[4];
    Biquad mid_hp[4], mid_lp[4], mid_flut_bp[4];

    RNG leaf_rng[4];
    Biquad leaf_hp[4], leaf_pk[4], leaf_lp[4], leaf_flut_bp[4];


    CanopyV3(double sampleRate, uint64_t seed) : rng(seed) {
        fs = sampleRate;
        gust.init(seed + 19);
        for (int i = 0; i < 4; ++i) {
            bough_rng[i].reseed(seed + 100 + i * 37);
            bough_fn[i].configure(1.25, fs);
            bough_hp[i].set_hp(140.0 + i * 15.0, 0.75, fs);
            bough_pk[i].set_peak(290.0 + i * 35.0, 1.3, 3.5, fs);
            bough_lp[i].set_lp(720.0 + i * 50.0, 0.70, fs);

            mid_rng[i].reseed(seed + 200 + i * 53);
            mid_fn[i].configure(0.85, fs);
            mid_hp[i].set_hp(480.0 + i * 40.0, 0.72, fs);
            mid_lp[i].set_lp(2850.0 + i * 160.0, 0.68, fs);
            mid_flut_bp[i].set_bp(5.5 + i * 1.4, 0.9, fs);

            leaf_rng[i].reseed(seed + 300 + i * 71);
            leaf_hp[i].set_hp(1450.0 + i * 120.0, 0.75, fs);
            leaf_pk[i].set_peak(3200.0 + i * 260.0, 1.1, 3.2, fs);
            leaf_lp[i].set_lp(7200.0, 0.65, fs);
            leaf_flut_bp[i].set_bp(10.5 + i * 2.1, 0.85, fs);
        }
    }

    void spawn_crinkle(int zone, double inten) {
        auto &c = crinkles[cr_cursor];
        cr_cursor = (cr_cursor + 1) % MAX_CRINKLES;
        c.active = true;
        c.age = 0;
        double atk_ms = rng.uniform(1.8, 4.5);
        double dec_ms = rng.uniform(5.0, 15.0);
        c.atk = std::max(12, (int)(atk_ms * 0.001 * fs));
        c.dec = 1.0 / (dec_ms * 0.001 * fs);
        c.max_age = c.atk + (int)(dec_ms * 4.0 * 0.001 * fs);
        c.bp.reset();
        c.bp.set_bp(std::exp(rng.uniform(std::log(1600.0), std::log(5800.0))), rng.uniform(1.1, 2.0), fs);
        c.amp = rng.uniform(0.08, 0.24) * std::clamp(inten, 0.15, 1.6);
        c.em = 8 + zone;
    }

    static void layout(double p0, double p1, double p2, StillSceneLayout &out) {
        (void)p1;
        out.reverbEnable = 1;
        out.reverbPreset = 3;
        out.reverbLevelDB = -12.5f;
        out.motionSpeed = (float)lerp(0.60, 1.30, p0);

        double r_tree = lerp(1.05, 2.25, p2);
        double el_lo  = lerp(24.0, 36.0, p2);
        double el_hi  = lerp(54.0, 76.0, p2);
        double zaz[4] = {-115.0, -38.0, 38.0, 115.0};

        for (int i = 0; i < 4; ++i) {
            cylindrical_xyz(r_tree * 1.08, zaz[i], 0.10, out.emitters[i]);
            set_motion(out.emitters[i], 0.14f, STILL_MOTION_WANDER, 29.0f + i * 4.0f, 0.18f, i * 1.4);

            spherical_xyz(r_tree, zaz[i] * 0.92, el_lo + (i % 2) * 10.0, out.emitters[4 + i]);
            set_motion(out.emitters[4 + i], 0.16f, STILL_MOTION_WANDER, 23.0f + i * 3.0f, 0.22f, i * 1.1);

            spherical_xyz(r_tree * 0.95, zaz[i] * 0.85, lerp(el_lo + 14.0, el_hi, (double)i / 3.0), out.emitters[8 + i]);
            set_motion(out.emitters[8 + i], 0.18f, STILL_MOTION_OVERHEAD_ARC, -27.0f - i * 2.0f, 0.0f, i * 1.6);
        }
    }

    void render_12(float *const *ch, uint32_t frames) override {
        smooth_controls(frames);
        uint32_t CTRL = std::max(64u, (uint32_t)std::round(fs / 200.0));
        double dt_ctrl = (double)CTRL / fs;
        double sm = 1.0 - std::exp(-1.0 / (0.040 * fs));

        double g_bough = db2lin(lerp(-3.0, 3.0, p0)) * 0.22;
        double g_mid   = db2lin(lerp(-4.0, 3.5, p0)) * db2lin(lerp(-3.0, 2.5, p1)) * 0.24;
        double g_leaf  = db2lin(lerp(-8.5, 4.5, p1)) * 0.20;
        double cr_rate_base = lerp(18.0, 75.0, p1) * lerp(0.55, 1.45, p0);

        for (uint32_t n = 0; n < frames; ++n) {
            if ((sample_idx % CTRL) == 0) {
                gust.step(dt_ctrl, p0, zone_tgt);
            }
            ++sample_idx;

            double mean_z = 0.0;
            for (int i = 0; i < 4; ++i) {
                zone_env[i] += sm * (zone_tgt[i] - zone_env[i]);
                mean_z += zone_env[i];
            }
            mean_z *= 0.25;

            next_cr_samps -= 1.0;
            if (next_cr_samps <= 0.0) {
                int z = (int)(rng.uniform() * 4.0) % 4;
                double ze = zone_env[z];
                if (ze > 0.14) spawn_crinkle(z, ze * ze);
                double rate = std::max(4.0, cr_rate_base * std::clamp(mean_z * 1.4, 0.25, 2.2));
                double wait = rng.exp_wait(rate);
                if (rng.uniform() < 0.32) wait *= 0.25;
                next_cr_samps = std::max(12.0, wait * fs);
            }

            double cr_ch[4]{};
            for (auto &c : crinkles) {
                if (!c.active) continue;
                double env = soft_atk_dec(c.age, c.atk, c.dec);
                cr_ch[c.em - 8] += c.bp.process(rng.normal() * env) * c.amp;
                if (++c.age >= c.max_age) c.active = false;
            }

            for (int i = 0; i < 4; ++i) {
                double ze = zone_env[i];
                double bg = bough_lp[i].process(bough_pk[i].process(bough_hp[i].process(bough_fn[i].process(bough_rng[i].normal()))));
                ch[i][n] = (float)soft_clip(bg * (0.28 + 0.72 * ze) * g_bough, 0.90);

                double mf = 0.62 + 0.38 * std::tanh(mid_flut_bp[i].process(mid_rng[i].normal()) * 3.2);
                double md = mid_lp[i].process(mid_hp[i].process(mid_fn[i].process(mid_rng[i].normal())));
                ch[4 + i][n] = (float)soft_clip(md * mf * std::pow(ze, 1.15) * g_mid, 0.90);

                double lf = 0.52 + 0.48 * std::tanh(leaf_flut_bp[i].process(leaf_rng[i].normal()) * 3.8);
                double lv = leaf_lp[i].process(leaf_pk[i].process(leaf_hp[i].process(leaf_rng[i].normal())));
                ch[8 + i][n] = (float)soft_clip((lv * lf * std::pow(ze, 1.25) + cr_ch[i] * 1.15) * g_leaf, 0.90);
            }
        }
    }
};

} // namespace still_v3
