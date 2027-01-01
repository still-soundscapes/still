#pragma once
#include "../DSPPrimitives.h"

namespace still_v3 {

// ============================================================================
// 6. DriftV3 (formerly Bus) — Warm Highway Cabin Hum, Paired Cushioned Bumps & Soft Passing Air
// ============================================================================
struct DriftV3 : V3SceneBase {
    struct AxleBump {
        bool active = false;
        int age = 0, max_age = 0, atk = 160;
        double dec = 0.0008, amp = 0.0;
        int rear_delay = 6960;
        bool rear_spawned = false, is_rear = false;
        Biquad bp_lo, bp_body;
    };
    static constexpr int MAX_BUMPS = 16;
    std::array<AxleBump, MAX_BUMPS> bumps;
    int bump_cursor = 0;
    double next_bump_samps = 18000.0;

    struct BodyFlex {
        bool active = false;
        int age = 0, max_age = 0, atk = 320;
        double dec = 0.0005, amp = 0.0;
        int em = 4;
        Biquad bp;
    };
    static constexpr int MAX_FLEX = 8;
    std::array<BodyFlex, MAX_FLEX> flexes;
    int flex_cursor = 0;

    bool pass_active = false;
    double pass_t = 0.0, pass_dur = 1.6, pass_amp = 0.0;
    double next_pass_sec = 4.5;
    Biquad pass_bp;

    bool sigh_active = false;
    double sigh_t = 0.0, sigh_dur = 0.65, sigh_amp = 0.0;
    int sigh_em = 8;
    double next_sigh_sec = 9.0;
    Biquad sigh_bp;

    RNG rng;
    double eng_phase = 0.0;
    OUProcess rpm_ou{0.0, 11.0, 0.35};
    double cur_f0 = 63.5;
    DualFractionalNoise cav_fn;
    Biquad cav_hp, cav_pk64, cav_pk135, cav_lp;
    RNG sub_rng[4];
    DualFractionalNoise sub_fn[4];
    Biquad sub_hp[4], sub_lp[4];

    RNG road_rng[4];
    DualFractionalNoise road_fn[4];
    Biquad road_hp[4], road_pk[4], road_lp[4];

    RNG hvac_rng[4];
    DualFractionalNoise hvac_fn[4];
    Biquad hvac_hp[4], hvac_lp[4];

    OUProcess road_surf_ou{0.0, 6.5, 0.25};
    double road_mod = 1.0;

    DriftV3(double sampleRate, uint64_t seed) : rng(seed) {
        fs = sampleRate;
        cav_fn.configure(1.42, fs);
        cav_hp.set_hp(36.0, 0.72, fs);
        cav_pk64.set_peak(64.0, 2.2, 5.5, fs);
        cav_pk135.set_peak(135.0, 2.0, 6.8, fs);
        cav_lp.set_lp(285.0, 0.72, fs);

        for (int i = 0; i < 4; ++i) {
            sub_rng[i].reseed(seed + 100 + i * 37);
            sub_fn[i].configure(1.38, fs);
            sub_hp[i].set_hp(40.0 + i * 4.0, 0.72, fs);
            sub_lp[i].set_lp(240.0 + i * 18.0, 0.72, fs);

            road_rng[i].reseed(seed + 200 + i * 53);
            road_fn[i].configure(1.18, fs);
            road_hp[i].set_hp(140.0 + i * 16.0, 0.72, fs);
            road_pk[i].set_peak(250.0 + i * 35.0, 1.1, 3.2, fs);
            road_lp[i].set_lp(1050.0 + i * 90.0, 0.68, fs);

            hvac_rng[i].reseed(seed + 300 + i * 71);
            hvac_fn[i].configure(0.95, fs);
            hvac_hp[i].set_hp(340.0 + i * 35.0, 0.75, fs);
            hvac_lp[i].set_lp(1650.0 + i * 140.0, 0.70, fs);
        }
        pass_bp.set_bp(480.0, 1.4, fs);
        sigh_bp.set_bp(540.0, 1.8, fs);
    }

    void spawn_bump(double amp_scale, bool is_rear, int rear_delay_samps = 6960) {
        auto &b = bumps[bump_cursor];
        bump_cursor = (bump_cursor + 1) % MAX_BUMPS;
        b.active = true;
        b.age = 0;
        b.is_rear = is_rear;
        b.rear_spawned = is_rear;
        b.rear_delay = rear_delay_samps;
        double atk_ms = rng.uniform(3.5, 8.5);
        double dec_ms = rng.uniform(28.0, 62.0);
        b.atk = std::max(32, (int)(atk_ms * 0.001 * fs));
        b.dec = 1.0 / (dec_ms * 0.001 * fs);
        b.max_age = b.atk + (int)(dec_ms * 4.2 * 0.001 * fs);
        b.amp = rng.uniform(0.32, 0.85) * amp_scale * (is_rear ? 0.82 : 1.0);
        b.bp_lo.reset();   b.bp_lo.set_bp(rng.uniform(46.0, 78.0), rng.uniform(1.6, 2.6), fs);
        b.bp_body.reset(); b.bp_body.set_bp(rng.uniform(110.0, 185.0), rng.uniform(1.4, 2.4), fs);
    }

    void spawn_flex(double amp_scale) {
        auto &f = flexes[flex_cursor];
        flex_cursor = (flex_cursor + 1) % MAX_FLEX;
        f.active = true;
        f.age = 0;
        double atk_ms = rng.uniform(8.0, 22.0);
        double dec_ms = rng.uniform(45.0, 125.0);
        f.atk = std::max(48, (int)(atk_ms * 0.001 * fs));
        f.dec = 1.0 / (dec_ms * 0.001 * fs);
        f.max_age = f.atk + (int)(dec_ms * 3.8 * 0.001 * fs);
        f.amp = rng.uniform(0.06, 0.16) * amp_scale;
        f.em = 4 + ((int)(rng.uniform() * 4.0) % 4);
        f.bp.reset();
        f.bp.set_bp(rng.uniform(195.0, 440.0), rng.uniform(2.2, 3.6), fs);
    }

    static void layout(double p0, double p1, double p2, StillSceneLayout &out) {
        (void)p0; (void)p2;
        out.reverbEnable = 1;
        out.reverbPreset = 0;
        out.reverbLevelDB = (float)lerp(-12.5, -8.5, p1);
        out.motionSpeed = 1.0f;

        double r_cab = lerp(0.95, 1.55, p1);
        float rev = (float)lerp(0.10, 0.24, p1);

        double az0[4] = {-140.0, 140.0, -65.0, 65.0};
        for (int i = 0; i < 4; ++i) {
            cylindrical_xyz(r_cab * 1.08, az0[i], -0.32, out.emitters[i]);
            set_motion(out.emitters[i], rev * 0.5f, STILL_MOTION_BREATHE, 24.0f + i * 4.0f, 0.06f, i * 1.5);
        }
        double az1[4] = {-55.0, 55.0, -125.0, 125.0};
        for (int i = 0; i < 4; ++i) {
            cylindrical_xyz(r_cab, az1[i], 0.08, out.emitters[4 + i]);
            set_motion(out.emitters[4 + i], rev, STILL_MOTION_STATIC, 30.0f, 0.0f, 0.0f);
        }
        double az2[4] = {-45.0, 45.0, -135.0, 135.0};
        for (int i = 0; i < 4; ++i) {
            spherical_xyz(r_cab * 0.92, az2[i], 48.0, out.emitters[8 + i]);
            set_motion(out.emitters[8 + i], rev * 0.9f, STILL_MOTION_WANDER, 28.0f + i * 3.0f, 0.08f, i * 1.2);
        }
    }

    void render_12(float *const *ch, uint32_t frames) override {
        smooth_controls(frames);
        uint32_t CTRL = std::max(64u, (uint32_t)std::round(fs / 100.0));
        double dt_ctrl = (double)CTRL / fs;

        double base_f0  = lerp(44.0, 72.0, p0);
        double g_cav    = db2lin(lerp(-1.5, 3.0, p0)) * 0.088;
        double g_eng    = db2lin(lerp(1.5, -2.0, p0)) * 0.042;
        double g_road   = db2lin(lerp(-9.5, 4.0, p0)) * db2lin(lerp(-2.5, 2.5, p2)) * 0.24;
        double g_hvac   = db2lin(lerp(-7.0, 3.0, p1)) * 0.036;
        double g_bump   = db2lin(lerp(-8.0, 4.0, p2)) * lerp(0.35, 1.30, p0) * 0.78;
        double bump_rate = lerp(0.22, 1.35, p0) * lerp(0.55, 1.45, p2);
        int rear_lag    = (int)(lerp(0.24, 0.11, p0) * fs);

        for (uint32_t n = 0; n < frames; ++n) {
            if ((sample_idx % CTRL) == 0) {
                double r_drift = rpm_ou.step(rng, dt_ctrl);
                cur_f0 = std::clamp(base_f0 * (1.0 + r_drift * 0.055), 36.0, 82.0);
                double rm = road_surf_ou.step(rng, dt_ctrl);
                road_mod = db2lin(std::clamp(rm * 1.4, -2.0, 2.0));

                if (!pass_active) {
                    next_pass_sec -= dt_ctrl;
                    if (next_pass_sec <= 0.0) {
                        if (p0 > 0.22) {
                            pass_active = true;
                            pass_t = 0.0;
                            pass_dur = rng.uniform(1.3, 2.2);
                            pass_amp = rng.uniform(0.085, 0.16) * lerp(0.4, 1.15, p0);
                        }
                        next_pass_sec = rng.uniform(5.5, 14.0);
                    }
                }
                if (!sigh_active) {
                    next_sigh_sec -= dt_ctrl;
                    if (next_sigh_sec <= 0.0) {
                        sigh_active = true;
                        sigh_t = 0.0;
                        sigh_dur = rng.uniform(0.45, 0.95);
                        sigh_amp = rng.uniform(0.018, 0.040) * lerp(0.5, 1.1, p2);
                        sigh_em = 8 + ((int)(rng.uniform() * 4.0) % 4);
                        next_sigh_sec = rng.uniform(10.0, 24.0);
                    }
                }
            }
            ++sample_idx;

            next_bump_samps -= 1.0;
            if (next_bump_samps <= 0.0) {
                spawn_bump(g_bump, false, rear_lag);
                if (rng.uniform() < 0.35 * p2 + 0.12) spawn_flex(g_bump);
                next_bump_samps = std::max(0.125 * fs, rng.exp_wait(std::max(0.15, bump_rate)) * fs);
            }

            double b_front = 0.0, b_rear = 0.0;
            for (int k = 0; k < MAX_BUMPS; ++k) {
                auto &b = bumps[k];
                if (!b.active) continue;
                if (!b.rear_spawned && b.age >= b.rear_delay) {
                    b.rear_spawned = true;
                    spawn_bump(b.amp / std::max(0.1, g_bump) * g_bump, true);
                }
                double env = soft_atk_dec(b.age, b.atk, b.dec);
                double exc = rng.normal() * env;
                double sig = (b.bp_lo.process(exc) * 0.78 + b.bp_body.process(exc) * 0.42) * b.amp;
                if (b.is_rear) b_rear += sig; else b_front += sig;
                if (++b.age >= b.max_age) b.active = false;
            }

            double flx[4]{};
            for (auto &f : flexes) {
                if (!f.active) continue;
                double env = soft_atk_dec(f.age, f.atk, f.dec);
                flx[f.em - 4] += f.bp.process(rng.normal() * env) * f.amp;
                if (++f.age >= f.max_age) f.active = false;
            }

            double pass_fl = 0.0, pass_rl = 0.0;
            if (pass_active) {
                pass_t += 1.0 / fs;
                double u = pass_t / pass_dur;
                if (u >= 1.0) {
                    pass_active = false;
                } else {
                    double env = std::sin(PI * u);
                    env = env * env;
                    if ((sample_idx % CTRL) == 0) {
                        pass_bp.set_bp(lerp(620.0, 340.0, u), 1.35, fs);
                    }
                    double sig = pass_bp.process(rng.normal()) * env * pass_amp;
                    pass_fl = sig * std::cos(u * PI * 0.5);
                    pass_rl = sig * std::sin(u * PI * 0.5);
                }
            }

            double sigh_sig = 0.0;
            if (sigh_active) {
                sigh_t += 1.0 / fs;
                double u = sigh_t / sigh_dur;
                if (u >= 1.0) {
                    sigh_active = false;
                } else {
                    double env = std::sin(PI * u) * std::exp(-1.5 * u);
                    sigh_sig = sigh_bp.process(rng.normal()) * env * sigh_amp;
                }
            }

            eng_phase += TWO_PI * cur_f0 / fs;
            if (eng_phase >= TWO_PI) eng_phase -= TWO_PI;
            double eng = (std::sin(eng_phase) * 0.72 + std::sin(eng_phase * 2.0 + 0.4) * 0.36) * g_eng;
            double cav_sh = cav_lp.process(cav_pk135.process(cav_pk64.process(cav_hp.process(cav_fn.process(rng.normal())))));

            for (int i = 0; i < 4; ++i) {
                double sb = sub_lp[i].process(sub_hp[i].process(sub_fn[i].process(sub_rng[i].normal())));
                double eng_w = (i < 2) ? 1.15 : 0.65;
                double bump_i = (i < 2) ? b_rear : b_front;
                ch[i][n] = (float)soft_clip((0.55 * cav_sh + 0.65 * sb) * g_cav + eng * eng_w + bump_i * 0.65, 0.92);

                double rd = road_lp[i].process(road_pk[i].process(road_hp[i].process(road_fn[i].process(road_rng[i].normal()))));
                double ps = (i == 0) ? pass_fl : ((i == 2) ? pass_rl : 0.0);
                ch[4 + i][n] = (float)soft_clip(rd * road_mod * g_road + flx[i] + ps, 0.92);

                double hv = hvac_lp[i].process(hvac_hp[i].process(hvac_fn[i].process(hvac_rng[i].normal()))) * g_hvac;
                double sg = (sigh_em == 8 + i) ? sigh_sig : 0.0;
                ch[8 + i][n] = (float)soft_clip(hv + sg, 0.92);
            }
        }
    }
};

} // namespace still_v3
