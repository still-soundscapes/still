#pragma once
#include "../DSPPrimitives.h"

namespace still_v3 {

// ============================================================================
// 4. RainV3 — Gentle Outdoor Rainfall Morphing Sheltered Walls <-> Open Wet Tree Leaves
// ============================================================================
struct RainV3 : V3SceneBase {
    struct RainDrop {
        bool active = false;
        int age = 0, max_age = 0, atk = 32;
        double dec = 0.004, amp = 0.0, body_mix = 0.45;
        int em = 4;
        Biquad splash_bp, body_bp;
    };
    static constexpr int MAX_DROPS = 128;
    std::array<RainDrop, MAX_DROPS> drops;
    int drop_cursor = 0;
    double next_drop_samps = 60.0;

    struct PuddlePlink {
        bool active = false;
        int age = 0, max_age = 0, atk = 10;
        double f0 = 1500.0, rise = 0.00045, phase = 0.0, dec = 0.998, amp = 0.0;
        int em = 8;
    };
    static constexpr int MAX_PLINKS = 24;
    std::array<PuddlePlink, MAX_PLINKS> plinks;
    int plink_cursor = 0;
    double next_plink_samps = 900.0;

    GustWave tree_gust;
    double zone_tgt[4]{0.25, 0.25, 0.25, 0.25}, zone_env[4]{0.25, 0.25, 0.25, 0.25};

    RNG rng;
    RNG wall_rng[4];
    DualFractionalNoise wall_fn[4];
    Biquad wall_hp[4], wall_pk[4], wall_lp[4];

    RNG leaf_rng[4];
    DualFractionalNoise bough_fn[4];
    Biquad bough_hp[4], bough_lp[4];
    Biquad leaf_hp[4], leaf_pk[4], leaf_lp[4], leaf_flut_bp[4];

    bool bird_active = false;
    double bird_t = 0.0, bird_dur = 0.18, bird_f0 = 3100.0, bird_phase = 0.0;
    int bird_notes = 0, bird_em = 0;
    double next_bird_sec = 7.0;
    Biquad bird_bp;

    OUProcess rain_breath{0.0, 18.0, 0.20};
    OUProcess drop_ou{0.0, 7.5, 0.22};
    double cur_gain = 1.0, cur_drop_rate = 150.0;

    RainV3(double sampleRate, uint64_t seed) : rng(seed) {
        fs = sampleRate;
        tree_gust.init(seed + 41);
        for (int i = 0; i < 4; ++i) {
            wall_rng[i].reseed(seed + 100 + i * 37);
            wall_fn[i].configure(1.02, fs);
            wall_hp[i].set_hp(220.0 + i * 18.0, 0.72, fs);
            wall_pk[i].set_peak(740.0 + i * 65.0, 0.75, 4.2, fs);
            wall_lp[i].set_lp(2200.0, 0.68, fs);

            leaf_rng[i].reseed(seed + 250 + i * 59);
            bough_fn[i].configure(1.22, fs);
            bough_hp[i].set_hp(165.0 + i * 16.0, 0.72, fs);
            bough_lp[i].set_lp(680.0 + i * 45.0, 0.70, fs);
            leaf_hp[i].set_hp(1150.0 + i * 110.0, 0.72, fs);
            leaf_pk[i].set_peak(2650.0 + i * 210.0, 1.05, 3.0, fs);
            leaf_lp[i].set_lp(5600.0, 0.65, fs);
            leaf_flut_bp[i].set_bp(7.5 + i * 1.9, 0.88, fs);
        }
        bird_bp.set_bp(3100.0, 3.0, fs);
    }

    void spawn_drop(double rate_scale) {
        auto &d = drops[drop_cursor];
        drop_cursor = (drop_cursor + 1) % MAX_DROPS;
        d.active = true;
        d.age = 0;

        double u = rng.uniform();
        bool hero = (u > 0.94);
        double atk_ms = hero ? rng.uniform(0.50, 1.10) : rng.uniform(0.85, 2.2);
        double dec_ms = hero ? rng.uniform(3.2, 8.2) : rng.uniform(4.5, 14.0);
        d.atk = std::max(6, (int)(atk_ms * 0.001 * fs));
        d.dec = 1.0 / (dec_ms * 0.001 * fs);
        d.max_age = d.atk + (int)(dec_ms * 4.2 * 0.001 * fs);

        double sz = std::pow(u, 1.75);
        double close = hero ? rng.uniform(2.1, 3.2) : 1.0;
        d.amp = std::min(2.0, (0.12 + 0.48 * sz) * close * std::sqrt(std::clamp(rate_scale, 0.45, 1.65)));

        double lr = rng.uniform();
        int lane = (int)(rng.uniform() * 4.0) % 4;
        double fc = 1200.0;
        if (lr < 0.32) {
            d.em = lane;
            fc = std::exp(rng.uniform(std::log(420.0), std::log(1450.0)));
            d.body_mix = 0.64;
            d.amp *= 0.85;
        } else if (lr < 0.66) {
            d.em = 4 + lane;
            fc = hero
                ? std::exp(rng.uniform(std::log(1500.0), std::log(4000.0)))
                : std::exp(rng.uniform(std::log(680.0), std::log(2200.0)));
            d.body_mix = hero ? 0.42 : 0.58;
        } else {
            d.em = 8 + lane;
            fc = std::exp(rng.uniform(std::log(360.0), std::log(1750.0)));
            d.body_mix = 0.68;
        }
        d.splash_bp.reset(); d.splash_bp.set_bp(fc, rng.uniform(1.1, 1.9), fs);
        d.body_bp.reset();   d.body_bp.set_bp(std::max(300.0, fc * 0.54), rng.uniform(1.4, 2.4), fs);
    }

    void spawn_plink(double inten) {
        auto &p = plinks[plink_cursor];
        plink_cursor = (plink_cursor + 1) % MAX_PLINKS;
        p.active = true;
        p.age = 0;
        double dur_ms = rng.uniform(5.0, 12.5);
        p.atk = std::max(6, (int)(rng.uniform(0.6, 1.5) * 0.001 * fs));
        p.max_age = p.atk + (int)(dur_ms * 3.4 * 0.001 * fs);
        p.dec = std::exp(-1.0 / (dur_ms * 0.001 * fs));
        p.f0 = std::exp(rng.uniform(std::log(880.0), std::log(2400.0)));
        p.rise = rng.uniform(0.00038, 0.00078) * (48000.0 / fs);
        p.phase = rng.uniform(0.0, TWO_PI);
        p.amp = rng.uniform(0.012, 0.034) * std::clamp(inten, 0.45, 1.50);
        p.em = 8 + ((int)(rng.uniform() * 4.0) % 4);
    }

    static void layout(double p0, double p1, double p2, StillSceneLayout &out) {
        (void)p0; (void)p1;
        out.reverbEnable = 1;
        out.reverbPreset = (p2 < 0.45) ? 0 : 3;
        out.reverbLevelDB = (float)lerp(-10.5, -13.5, p2);
        out.motionSpeed = (float)lerp(0.65, 1.15, p2);

        double r_out = lerp(1.10, 2.25, p2);
        double zaz[4] = {-118.0, -40.0, 40.0, 118.0};
        for (int i = 0; i < 4; ++i) {
            spherical_xyz(r_out * 1.10, zaz[i], lerp(12.0, 28.0, p2) + (i % 2) * 14.0, out.emitters[i]);
            set_motion(out.emitters[i], 0.14f, STILL_MOTION_WANDER, 27.0f + i * 4.0f, 0.16f, i * 1.2);
        }
        for (int i = 0; i < 4; ++i) {
            spherical_xyz(r_out * 0.90, zaz[i] * 0.85, 34.0 + (i % 2) * 26.0, out.emitters[4 + i]);
            set_motion(out.emitters[4 + i], 0.18f, STILL_MOTION_WANDER, 21.0f + i * 3.0f, 0.20f, i * 1.5);
        }
        double gaz[4] = {-75.0, 75.0, -155.0, 155.0};
        for (int i = 0; i < 4; ++i) {
            spherical_xyz(r_out * 0.92, gaz[i], -14.0, out.emitters[8 + i]);
            set_motion(out.emitters[8 + i], 0.16f, STILL_MOTION_WANDER, 25.0f + i * 4.0f, 0.15f, i * 1.1);
        }
    }

    void render_12(float *const *ch, uint32_t frames) override {
        smooth_controls(frames);
        uint32_t CTRL = std::max(64u, (uint32_t)std::round(fs / 200.0));
        double dt_ctrl = (double)CTRL / fs;
        double sm = 1.0 - std::exp(-1.0 / (0.045 * fs));

        double shelter_mix = std::cos(p2 * PI * 0.5);
        double open_mix    = std::sin(p2 * PI * 0.5);

        double g_wall  = shelter_mix * db2lin(lerp(-4.5, 3.0, p0)) * 0.24;
        double g_bough = open_mix    * db2lin(lerp(-3.5, 3.0, p0)) * 0.16;
        double g_leaf  = open_mix    * db2lin(lerp(-3.0, 3.5, p0)) * 0.20;
        double g_drop  = db2lin(lerp(-6.5, 4.0, p1)) * db2lin(lerp(-4.5, 3.0, p0)) * 0.82;
        double g_plink = db2lin(lerp(-5.5, 4.0, p1)) * lerp(1.25, 0.70, p0);
        double base_dr = lerp(65.0, 260.0, p0) * lerp(0.70, 1.25, p1);
        double pl_rate = lerp(12.0, 34.0, p1) * lerp(1.15, 0.70, p0);

        for (uint32_t n = 0; n < frames; ++n) {
            if ((sample_idx % CTRL) == 0) {
                double b = rain_breath.step(rng, dt_ctrl);
                double r = drop_ou.step(rng, dt_ctrl);
                cur_gain      = db2lin(std::clamp(b * 0.85, -1.4, 1.4));
                cur_drop_rate = base_dr * db2lin(std::clamp(r * 1.2, -2.2, 2.2));
                tree_gust.step(dt_ctrl, lerp(0.25, 0.85, p0), zone_tgt);

                if (!bird_active) {
                    next_bird_sec -= dt_ctrl;
                    if (next_bird_sec <= 0.0) {
                        if (p0 < 0.72 && p2 > 0.35) {
                            bird_active = true;
                            bird_t = 0.0;
                            bird_dur = rng.uniform(0.11, 0.19);
                            bird_f0 = rng.uniform(2600.0, 3700.0);
                            bird_phase = 0.0;
                            bird_notes = (rng.uniform() < 0.6) ? 2 : 1;
                            bird_em = (int)(rng.uniform() * 4.0) % 4;
                        }
                        next_bird_sec = rng.uniform(8.5, 18.0);
                    }
                }
            }
            ++sample_idx;

            for (int i = 0; i < 4; ++i) zone_env[i] += sm * (zone_tgt[i] - zone_env[i]);

            next_drop_samps -= 1.0;
            if (next_drop_samps <= 0.0) {
                spawn_drop(cur_drop_rate / 155.0);
                double wait = rng.exp_wait(std::max(16.0, cur_drop_rate));
                if (rng.uniform() < 0.20) wait *= 0.25;
                next_drop_samps = std::max(5.0, wait * fs);
            }

            next_plink_samps -= 1.0;
            if (next_plink_samps <= 0.0) {
                spawn_plink(cur_gain);
                next_plink_samps = std::max(40.0, rng.exp_wait(std::max(3.5, pl_rate)) * fs);
            }

            double d_ch[12]{};
            for (auto &d : drops) {
                if (!d.active) continue;
                double env = soft_atk_dec(d.age, d.atk, d.dec);
                double exc = rng.normal() * env;
                d_ch[d.em] += (d.splash_bp.process(exc) * (1.0 - d.body_mix) +
                               d.body_bp.process(exc) * d.body_mix) * d.amp;
                if (++d.age >= d.max_age) d.active = false;
            }
            for (auto &p : plinks) {
                if (!p.active) continue;
                double atk_g = (p.age < p.atk) ? 0.5 * (1.0 - std::cos(PI * (double)p.age / (double)p.atk)) : 1.0;
                double dec_g = std::pow(p.dec, (double)std::max(0, p.age - p.atk));
                double f = p.f0 * (1.0 + p.age * p.rise);
                p.phase += TWO_PI * f / fs;
                if (p.phase >= TWO_PI) p.phase -= TWO_PI;
                d_ch[p.em] += std::sin(p.phase) * atk_g * dec_g * p.amp * g_plink;
                if (++p.age >= p.max_age) p.active = false;
            }

            double b_sig = 0.0;
            if (bird_active) {
                bird_t += 1.0 / fs;
                double u = bird_t / bird_dur;
                if (u >= 1.0) {
                    if (--bird_notes > 0) {
                        bird_t = -0.11;
                        bird_f0 *= rng.uniform(0.90, 1.12);
                    } else {
                        bird_active = false;
                    }
                } else if (u >= 0.0) {
                    double env = std::sin(PI * u) * std::sin(PI * u);
                    double f = bird_f0 * (1.0 + 0.14 * std::sin(PI * u) - 0.08 * u);
                    bird_phase += TWO_PI * f / fs;
                    if (bird_phase >= TWO_PI) bird_phase -= TWO_PI;
                    b_sig = bird_bp.process(std::sin(bird_phase) * env) * 0.022 * open_mix;
                }
            }

            double wall_sig[4];
            for (int i = 0; i < 4; ++i) {
                wall_sig[i] = wall_lp[i].process(wall_pk[i].process(wall_hp[i].process(wall_fn[i].process(wall_rng[i].normal()))));
            }
            for (int i = 0; i < 4; ++i) {
                double ze = zone_env[i];
                double ws = (i & 1) ? (-0.25 * wall_sig[i - 1] + 0.96 * wall_sig[i]) : wall_sig[i];
                double bg = bough_lp[i].process(bough_hp[i].process(bough_fn[i].process(leaf_rng[i].normal()))) *
                            (0.26 + 0.74 * ze) * g_bough;
                double ba = (bird_em == i) ? b_sig : 0.0;
                ch[i][n] = (float)soft_clip(ws * cur_gain * g_wall + bg + d_ch[i] * g_drop + ba, 0.92);

                double lf = 0.54 + 0.46 * std::tanh(leaf_flut_bp[i].process(leaf_rng[i].normal()) * 3.6);
                double lv = leaf_lp[i].process(leaf_pk[i].process(leaf_hp[i].process(leaf_rng[i].normal()))) *
                            lf * std::pow(ze, 1.15) * g_leaf;
                ch[4 + i][n] = (float)soft_clip(lv + d_ch[4 + i] * g_drop, 0.92);

                ch[8 + i][n] = (float)soft_clip(d_ch[8 + i] * g_drop, 0.92);
            }
        }
    }
};

} // namespace still_v3
