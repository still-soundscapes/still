#pragma once
#include "../DSPPrimitives.h"

namespace still_v3 {

// ============================================================================
// 7. TrainV3 — Heavy Insulated Passenger Rail Carriage (Widened In-App Slider Range!)
// ============================================================================
struct TrainV3 : V3SceneBase {
    RNG rng;
    DualFractionalNoise bogie_m, bogie_s;
    Biquad bogie_hp, bogie_lp1, bogie_lp2;
    Biquad bogie_side_hp, bogie_side_lp;
    Biquad mode53, mode100, mode154;
    Biquad sleeper_mod_bp;
    double trac_phase = 0.0;
    double trac_jit = 0.0;

    RNG rail_rng[4];
    DualFractionalNoise rail_fn[4];
    Biquad wheel_mode[4], roll_body[4], roll_lp1[4], roll_lp2[4];

    static constexpr int MAX_HITS = 40;
    std::array<ModalHit, MAX_HITS> hits;
    int hit_cursor = 0;
    FixedHitQueue queue;

    int track_state = 1;
    double state_timer = 10.0;
    double next_joint_sec = 0.85;
    double next_switch_sec = 10.5;
    double next_creak_sec = 3.5;
    double switch_env = 0.0;

    double shake_envL = 0.0, shake_envR = 0.0;
    RNG shake_rng[2];
    Biquad shake_mod_lp[2], shake_lo[2], shake_mid[2];

    RNG hvac_rng[2];
    DualFractionalNoise hvac_fn[2];
    Biquad hvac_lp[2], bridge_res[2];

    OUProcess speed_ou{0.0, 24.0, 0.04};
    OUProcess track_ou{0.0, 12.0, 0.18};
    OUProcess bridge_ou{0.0, 22.0, 0.45};
    OUProcess sway_ou{0.0, 2.6, 0.35};
    OUProcess drone_ou{0.0, 18.0, 0.012};

    Biquad out_hp[12], out_lp[12];
    double speed_mod = 0.0, track_mod = 0.0, bridge_mod = 0.0, sway_mod = 0.0, drone_mod = 0.0;

    TrainV3(double sampleRate, uint64_t seed) : rng(seed) {
        fs = sampleRate;
        bogie_m.configure(1.28, fs);
        bogie_s.configure(1.25, fs);
        bogie_hp.set_hp(36.0, 0.75, fs);
        bogie_lp1.set_lp(155.0, 0.72, fs);
        bogie_lp2.set_lp(210.0, 0.72, fs);
        bogie_side_hp.set_hp(36.0, 0.75, fs);
        bogie_side_lp.set_lp(155.0, 0.72, fs);
        mode53.set_bp(52.7, 4.2, fs);
        mode100.set_bp(98.0, 2.5, fs);
        mode154.set_bp(152.0, 2.4, fs);
        sleeper_mod_bp.set_bp(5.0, 1.1, fs);

        for (int i = 0; i < 4; ++i) {
            rail_rng[i].reseed(seed + 100 + i * 47);
            rail_fn[i].configure(1.42, fs);
            wheel_mode[i].set_bp(215.0 + i * 20.0, 1.8, fs);
            roll_body[i].set_bp(460.0 + i * 38.0, 0.95, fs);
            roll_lp1[i].set_lp(1350.0 + i * 80.0, 0.68, fs);
            roll_lp2[i].set_lp(2800.0 + i * 140.0, 0.65, fs);
        }
        for (int i = 0; i < 2; ++i) {
            shake_rng[i].reseed(seed + 300 + i * 67);
            shake_mod_lp[i].set_lp(8.5 + i * 1.8, 0.707, fs);
            shake_lo[i].set_bp(95.0 + i * 16.0, 2.2, fs);
            shake_mid[i].set_bp(340.0 + i * 50.0, 1.8, fs);

            hvac_rng[i].reseed(seed + 400 + i * 83);
            hvac_fn[i].configure(1.45, fs);
            hvac_lp[i].set_lp(1850.0 + i * 140.0, 0.65, fs);
            bridge_res[i].set_bp(295.0 + i * 26.0, 1.5, fs);
        }
        for (int i = 0; i < 12; ++i) {
            out_hp[i].set_hp(26.0, 0.707, fs);
            out_lp[i].set_lp(8500.0, 0.65, fs);
        }
    }

    void spawn_hit(double f, double q, double tau, double atk_ms, double amp, int em) {
        hits[hit_cursor].trigger(f, q, tau, atk_ms, amp, em, fs);
        hit_cursor = (hit_cursor + 1) % MAX_HITS;
    }

    void queue_rail_clack(double delay, double scale, int em, bool front_bogie) {
        double f_thud = front_bogie ? rng.uniform(58.0, 92.0) : rng.uniform(68.0, 108.0);
        queue.push(delay,         f_thud,                      1.6, rng.uniform(0.055, 0.095), 2.0, 1.35 * scale, em);
        queue.push(delay + 0.002, rng.uniform(240.0, 480.0),   1.8, rng.uniform(0.026, 0.048), 1.2, 0.72 * scale, em);
        queue.push(delay + 0.003, rng.uniform(1250.0, 3200.0), 1.6, rng.uniform(0.008, 0.018), 0.6, 0.44 * scale, em);
        if (rng.uniform() < 0.65) {
            int wall = (rng.uniform() < 0.5) ? 8 : 9;
            queue.push(delay + rng.uniform(0.012, 0.032), rng.uniform(190.0, 420.0), 1.9,
                       rng.uniform(0.028, 0.060), 2.5, 0.24 * scale, wall);
        }
    }

    void schedule_joint_group(double spd, double intensity) {
        double dt_pair = rng.uniform(0.092, 0.118) / spd;
        double dt_3rd  = rng.uniform(0.195, 0.235) / spd;
        double dt_rear = rng.uniform(0.64, 0.86) / spd;

        queue_rail_clack(0.0, 0.90 * intensity, 6, true);
        queue_rail_clack(dt_pair, 1.15 * intensity, 6, true);
        if (rng.uniform() < 0.68) queue_rail_clack(dt_pair + dt_3rd, 0.70 * intensity, 6, true);

        queue_rail_clack(dt_rear, 0.65 * intensity, 7, false);
        queue_rail_clack(dt_rear + dt_pair * rng.uniform(0.95, 1.06), 0.54 * intensity, 7, false);

        shake_envL = std::min(1.0, shake_envL + rng.uniform(0.35, 0.70) * intensity);
        shake_envR = std::min(1.0, shake_envR + rng.uniform(0.35, 0.70) * intensity);
    }

    void schedule_switch(double spd) {
        double t = 0.0;
        for (int k = 0; k < 3; ++k) {
            double sc = rng.uniform(0.55, 0.85) * (1.0 - 0.10 * k);
            queue_rail_clack(t, 0.78 * sc, (k < 2) ? 6 : 7, k < 2);
            t += rng.uniform(0.14, 0.24) / spd;
        }
        switch_env = std::min(0.45, switch_env + 0.35);
    }

    static void layout(double p0, double p1, double p2, StillSceneLayout &out) {
        (void)p0; (void)p1;
        out.reverbEnable = 1;
        out.reverbPreset = 1;
        out.reverbLevelDB = (float)lerp(-14.0, -7.5, p2);
        out.motionSpeed = 1.0f;

        double w_coach = lerp(0.88, 1.85, p2);
        float rev_c = (float)lerp(0.10, 0.30, p2);

        spherical_xyz(0.95, -20.0, -32.0, out.emitters[0]);
        spherical_xyz(0.95,  20.0, -32.0, out.emitters[1]);
        cylindrical_xyz(w_coach, -70.0, -0.35, out.emitters[2]);
        cylindrical_xyz(w_coach,  70.0, -0.35, out.emitters[3]);
        cylindrical_xyz(w_coach, -112.0, -0.35, out.emitters[4]);
        cylindrical_xyz(w_coach,  112.0, -0.35, out.emitters[5]);
        out.emitters[6].x = 0.0f; out.emitters[6].y = -0.55f; out.emitters[6].z = -1.65f;
        out.emitters[7].x = 0.0f; out.emitters[7].y = -0.55f; out.emitters[7].z =  1.65f;
        cylindrical_xyz(w_coach * 0.90, -84.0, 0.08, out.emitters[8]);
        cylindrical_xyz(w_coach * 0.90,  84.0, 0.08, out.emitters[9]);
        spherical_xyz(w_coach * 1.05, -45.0, 52.0, out.emitters[10]);
        spherical_xyz(w_coach * 1.05,  45.0, 52.0, out.emitters[11]);

        for (int i = 0; i < 12; ++i) {
            set_motion(out.emitters[i], (i >= 6) ? rev_c : rev_c * 0.6f, STILL_MOTION_STATIC, 0.0f, 0.0f, 0.0f);
        }
    }

    void render_12(float *const *ch, uint32_t frames) override {
        smooth_controls(frames);
        uint32_t CTRL = std::max(32u, (uint32_t)std::round(fs / 750.0));
        double dt_ctrl = (double)CTRL / fs;

        // Widened in-app slider travel: clear Speed (0.55..1.55x), Track (-11..+7 dB), Coach (0.50..1.55)!
        double spd_base     = lerp(0.55, 1.55, p0);
        double track_gain_s = db2lin(lerp(-11.0, 7.0, p1));
        double coach_open   = lerp(0.50, 1.55, p2);
        double jit_sm       = 1.0 - std::exp(-1.0 / (0.018 * fs));

        for (uint32_t n = 0; n < frames; ++n) {
            if ((sample_idx % CTRL) == 0) {
                speed_mod  = speed_ou.step(rng, dt_ctrl);
                track_mod  = track_ou.step(rng, dt_ctrl);
                bridge_mod = bridge_ou.step(rng, dt_ctrl);
                sway_mod   = sway_ou.step(rng, dt_ctrl);
                drone_mod  = drone_ou.step(rng, dt_ctrl);

                double spd = std::clamp(spd_base * (1.0 + speed_mod), 0.48, 1.70);
                double lp_coach = lerp(1100.0, 3600.0, p2);
                for (int i = 0; i < 4; ++i) roll_lp2[i].set_lp(lp_coach + i * 120.0, 0.65, fs);

                state_timer -= dt_ctrl;
                if (state_timer <= 0.0) {
                    double u = rng.uniform();
                    track_state = (u < 0.22) ? 0 : ((u < 0.78) ? 1 : 2);
                    state_timer = rng.uniform(7.5, 16.0);
                }

                next_joint_sec -= dt_ctrl;
                if (next_joint_sec <= 0.0) {
                    double inten = rng.uniform(0.72, 1.30);
                    if (track_state == 0) inten *= 0.55;
                    else if (track_state == 2) inten *= 1.22;
                    schedule_joint_group(spd, inten);
                    double base_gap = (track_state == 0) ? rng.uniform(4.0, 6.8)
                                    : (track_state == 1) ? rng.uniform(2.3, 4.6)
                                                         : rng.uniform(1.6, 3.2);
                    next_joint_sec = base_gap / spd;
                }

                next_switch_sec -= dt_ctrl;
                if (next_switch_sec <= 0.0) {
                    schedule_switch(spd);
                    next_switch_sec = rng.exp_wait(0.06) + 9.0;
                }

                next_creak_sec -= dt_ctrl;
                if (next_creak_sec <= 0.0) {
                    int em = (rng.uniform() < 0.5) ? 8 : 9;
                    spawn_hit(rng.uniform(190.0, 480.0), 2.2, rng.uniform(0.045, 0.11), 4.0,
                              rng.uniform(0.08, 0.18) * track_gain_s, em);
                    next_creak_sec = rng.exp_wait(0.32) + 1.8;
                }

                if (std::abs(sway_mod) > 0.55 && rng.uniform() < 0.15) {
                    if (sway_mod > 0) shake_envR = std::min(1.1, shake_envR + 0.35);
                    else              shake_envL = std::min(1.1, shake_envL + 0.35);
                }

                switch_env *= std::exp(-dt_ctrl / 0.45);
                shake_envL *= std::exp(-dt_ctrl / 0.25);
                shake_envR *= std::exp(-dt_ctrl / 0.25);

                for (auto &it : queue.items) {
                    if (!it.used) continue;
                    it.delay_sec -= dt_ctrl;
                    if (it.delay_sec <= 0.0) {
                        spawn_hit(it.freq_hz, it.q, it.tau_sec, it.attack_ms,
                                  it.amp * track_gain_s, it.target_emitter);
                        it.used = false;
                    }
                }
            }
            ++sample_idx;

            double sleeper_mod = 1.0 + std::clamp(sleeper_mod_bp.process(rng.normal()) * 3.0, -0.34, 0.42);
            double steady_roll = (1.0 + 0.12 * std::tanh(track_mod)) * sleeper_mod;
            double b_norm = 0.5 + 0.5 * std::tanh(bridge_mod * 0.9);

            double hit_ch[12]{};
            for (auto &h : hits) {
                if (!h.active) continue;
                hit_ch[h.target_emitter] += h.process(rng);
            }

            double bm = bogie_m.process(rng.normal());
            double bs = bogie_s.process(rng.normal());
            double bogie_raw = bogie_lp2.process(bogie_lp1.process(bogie_hp.process(bm))) * 0.42;
            double modes = mode53.process(bm) * 2.40 + mode100.process(bm) * 1.50 + mode154.process(bm) * 1.35;
            trac_jit += jit_sm * (rng.normal() - trac_jit);
            double f_trac = 52.7 * std::exp2(drone_mod) * lerp(0.86, 1.14, p0) + 0.30 * trac_jit;
            trac_phase += TWO_PI * f_trac / fs;
            if (trac_phase >= TWO_PI) trac_phase -= TWO_PI;
            double traction = (0.76 * std::sin(trac_phase) + 0.18 * std::sin(2.0 * trac_phase + 0.3)) * 0.32;
            double sub_c = (bogie_raw + modes + traction) * steady_roll * (1.0 + 0.18 * switch_env) * 0.42;
            double sub_s = bogie_side_lp.process(bogie_side_hp.process(bs)) * 0.04;
            ch[0][n] = (float)out_lp[0].process(out_hp[0].process(sub_c + sub_s));
            ch[1][n] = (float)out_lp[1].process(out_hp[1].process(sub_c - sub_s));

            double t_gain = (1.0 + 0.14 * std::clamp(track_mod, -0.6, 0.8) + 0.22 * switch_env) * (0.84 + 0.16 * sleeper_mod);
            for (int i = 0; i < 4; ++i) {
                bool is_right = (i & 1) != 0;
                double wmod = 1.0 + (is_right ? -0.09 : 0.09) * sway_mod;
                double rn = rail_fn[i].process(rail_rng[i].normal());
                double wm = wheel_mode[i].process(rn) * 0.18 * wmod * t_gain;
                double rb = roll_body[i].process(rn) * 0.10 * wmod * t_gain * coach_open;
                double rl = roll_lp2[i].process(roll_lp1[i].process(rn)) * 0.045 * wmod * t_gain * coach_open;
                ch[2 + i][n] = (float)out_lp[2 + i].process(out_hp[2 + i].process((wm + rb + rl) * (1.0 + 0.14 * b_norm)));
            }

            ch[6][n] = (float)out_lp[6].process(out_hp[6].process(soft_clip(hit_ch[6] * 0.95, 0.95)));
            ch[7][n] = (float)out_lp[7].process(out_hp[7].process(soft_clip(hit_ch[7] * 0.95, 0.95)));

            double s_env[2] = {shake_envL, shake_envR};
            for (int i = 0; i < 2; ++i) {
                double sn = shake_rng[i].normal();
                double stoch = 0.55 + 0.45 * std::tanh(shake_mod_lp[i].process(shake_rng[i].normal()) * 2.8);
                double vib = shake_lo[i].process(sn) * 0.18 + shake_mid[i].process(sn) * 0.06 * coach_open;
                double sig = vib * (0.015 + s_env[i]) * stoch * track_gain_s + hit_ch[8 + i] * 0.85;
                ch[8 + i][n] = (float)out_lp[8 + i].process(out_hp[8 + i].process(soft_clip(sig, 0.95)));
            }

            for (int i = 0; i < 2; ++i) {
                double hn = hvac_fn[i].process(hvac_rng[i].normal());
                double hv = hvac_lp[i].process(hn) * 0.009 * coach_open;
                double br = bridge_res[i].process(hn) * 0.08 * b_norm;
                ch[10 + i][n] = (float)out_lp[10 + i].process(out_hp[10 + i].process(soft_clip(hv + br + hit_ch[10 + i] * 0.65, 0.95)));
            }
        }
    }
};

} // namespace still_v3
