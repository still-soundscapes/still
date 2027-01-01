#pragma once
#include "../DSPPrimitives.h"

namespace still_v3 {

// ============================================================================
// 3. UndertowV3 — Deep Ocean Swells + Kimura Wave-Set Grouping + Tuned Recessed Mist
// ============================================================================
struct UndertowV3 : V3SceneBase {
    struct WaveSetDriver {
        RNG rng;
        static constexpr int DELAY_LEN = 512;
        std::array<double, DELAY_LEN> env_ring{};
        int wp = 0;

        double wave_age = 0.0, wave_dur = 8.6, wave_rise = 2.2, wave_fall = 5.0, wave_amp = 0.90;
        double prev_rayleigh = 0.88;
        double wave2_age = 3.8, wave2_dur = 13.5, wave2_amp = 0.45;

        void init(uint64_t seed) {
            rng.reseed(seed);
            env_ring.fill(0.15);
            next_primary();
            wave_age = rng.uniform(0.0, wave_dur * 0.45);
        }

        void next_primary() {
            wave_dur = std::clamp(rng.gamma_int(8, 1.08), 5.6, 14.2);
            wave_rise = wave_dur * rng.uniform(0.22, 0.32);
            wave_fall = wave_dur * rng.uniform(0.48, 0.66);
            double z = std::sqrt(-2.0 * std::log(std::max(1e-9, rng.uniform())));
            double fresh = std::clamp(z * 0.64, 0.30, 1.48);
            prev_rayleigh = 0.58 * prev_rayleigh + 0.42 * fresh;
            wave_amp = std::clamp(prev_rayleigh, 0.34, 1.40);
            wave_age = 0.0;
        }

        static double shaped_pulse(double age, double rise, double fall) {
            if (age < 0.0) return 0.0;
            if (age < rise) {
                double u = age / rise;
                double s = 0.5 - 0.5 * std::cos(PI * u);
                return s * s;
            }
            double tail = age - rise;
            if (tail < fall) {
                double u = tail / fall;
                double s = 0.5 + 0.5 * std::cos(PI * u);
                return s * std::sqrt(s);
            }
            return 0.0;
        }

        void step(double dt, double &swell_env, double &crest_env, double &mist_env) {
            wave_age += dt;
            if (wave_age >= wave_dur) next_primary();
            wave2_age += dt;
            if (wave2_age >= wave2_dur) {
                wave2_age = 0.0;
                wave2_dur = std::clamp(rng.gamma_int(10, 1.32), 8.5, 19.5);
                wave2_amp = rng.uniform(0.28, 0.65);
            }

            double p1_v = shaped_pulse(wave_age, wave_rise, wave_fall) * wave_amp;
            double p2_v = shaped_pulse(wave2_age, wave2_dur * 0.28, wave2_dur * 0.58) * wave2_amp;
            double combined = std::min(1.55, p1_v + 0.44 * p2_v);

            env_ring[wp] = combined;
            int lag_crest = (wp - std::clamp((int)std::round(0.35 / std::max(1e-4, dt)), 0, DELAY_LEN - 1) + DELAY_LEN) % DELAY_LEN;
            int lag_mist  = (wp - std::clamp((int)std::round(1.80 / std::max(1e-4, dt)), 0, DELAY_LEN - 1) + DELAY_LEN) % DELAY_LEN;
            if (++wp >= DELAY_LEN) wp = 0;

            swell_env = 0.12 + 0.88 * combined;
            crest_env = 0.03 + 0.97 * env_ring[lag_crest];
            mist_env  = 0.03 + 0.97 * env_ring[lag_mist];
        }
    };

    WaveSetDriver driver;
    RNG shared_bed_rng;
    DualFractionalNoise shared_bed_fn;
    Biquad shared_bed_hp, shared_bed_lp;

    struct BedEmitter { RNG rng; DualFractionalNoise fn; Biquad hp, lp; OUProcess drift; };
    std::array<BedEmitter, 4> bed;

    struct SwellEmitter { RNG rng; DualFractionalNoise fn; Biquad hp, body_pk, roller_pk, lp; OUProcess drift; };
    std::array<SwellEmitter, 4> swell;

    struct MistEmitter { RNG rng; DualFractionalNoise mist_fn; Biquad mist_hp, mist_lp, fizz_hp, fizz_pk, fizz_lp, fizz_am_lp; OUProcess drift; };
    std::array<MistEmitter, 4> mist;

    double s_swell = 0.2, s_crest = 0.1, s_mist = 0.1;
    double cur_swell = 0.2, cur_crest = 0.1, cur_mist = 0.1;

    UndertowV3(double sampleRate, uint64_t seed) : shared_bed_rng(seed + 777) {
        fs = sampleRate;
        driver.init(seed + 13);
        shared_bed_fn.configure(1.85, fs);
        shared_bed_hp.set_hp(36.0, 0.72, fs);
        shared_bed_lp.set_lp(280.0, 0.72, fs);

        for (int i = 0; i < 4; ++i) {
            bed[i].rng.reseed(seed + 100 + i * 37);
            bed[i].fn.configure(1.85, fs);
            bed[i].hp.set_hp(40.0, 0.72, fs);
            bed[i].lp.set_lp(620.0, 0.70, fs);
            bed[i].drift = {0.0, 8.0 + i * 1.7, 0.28};

            swell[i].rng.reseed(seed + 200 + i * 53);
            swell[i].fn.configure(1.25, fs);
            swell[i].hp.set_hp(65.0, 0.72, fs);
            swell[i].body_pk.set_peak(310.0, 0.95, 4.5, fs);
            swell[i].roller_pk.set_peak(780.0, 1.25, 2.2, fs);
            swell[i].lp.set_lp(1450.0, 0.68, fs);
            swell[i].drift = {0.0, 6.0 + i * 1.4, 0.24};

            mist[i].rng.reseed(seed + 300 + i * 71);
            mist[i].mist_fn.configure(0.85, fs);
            mist[i].mist_hp.set_hp(560.0, 0.72, fs);
            mist[i].mist_lp.set_lp(2800.0, 0.62, fs);
            mist[i].fizz_hp.set_hp(1450.0, 0.75, fs);
            mist[i].fizz_pk.set_peak(2600.0, 1.1, 2.0, fs);
            mist[i].fizz_lp.set_lp(4800.0, 0.62, fs);
            mist[i].fizz_am_lp.set_lp(7.5 + i * 1.6, 0.707, fs);
            mist[i].drift = {0.0, 5.0 + i * 1.3, 0.26};
        }
    }

    static void layout(double p0, double p1, double p2, StillSceneLayout &out) {
        (void)p1;
        out.reverbEnable = 1;
        out.reverbPreset = 2;
        out.reverbLevelDB = -13.0f;
        out.motionSpeed = (float)lerp(0.65, 1.25, p0);

        double r_bed   = lerp(1.25, 2.05, p2);
        double r_swell = lerp(1.05, 1.95, p2);
        double arc     = lerp(65.0, 145.0, p2);

        for (int i = 0; i < 4; ++i) {
            cylindrical_xyz(r_bed, -135.0 + i * 90.0, -0.22, out.emitters[i]);
            set_motion(out.emitters[i], 0.05f, STILL_MOTION_BREATHE, 27.0f, 0.20f, i * PI * 0.5);
        }
        for (int i = 0; i < 4; ++i) {
            cylindrical_xyz(r_swell, lerp(-arc, arc, (double)i / 3.0), -0.05 + (i % 2) * 0.14, out.emitters[4 + i]);
            set_motion(out.emitters[4 + i], 0.12f, STILL_MOTION_WANDER, 21.0f + i * 3.0f, 0.22f, i * 1.3);
        }
        for (int i = 0; i < 4; ++i) {
            spherical_xyz(lerp(1.10, 1.75, p2), lerp(-165.0, 165.0, (double)i / 3.0), 12.0 + (i % 2) * 20.0, out.emitters[8 + i]);
            set_motion(out.emitters[8 + i], 0.18f, STILL_MOTION_WANDER, 19.0f + i * 4.0f, 0.26f, i * 1.7);
        }
    }

    void render_12(float *const *ch, uint32_t frames) override {
        smooth_controls(frames);
        uint32_t CTRL = std::max(64u, (uint32_t)std::round(fs / 200.0));
        double dt_ctrl = (double)CTRL / fs;
        double sm = 1.0 - std::exp(-1.0 / (0.045 * fs));

        // Tuned in-app slider curves: keep high-freq mist gently recessed below the dark ocean swells!
        double g_bed   = db2lin(lerp(4.5, -1.5, p0)) * 0.092;
        double g_swell = db2lin(lerp(-7.5, 5.0, p0)) * 0.225;
        double g_mist  = db2lin(lerp(-18.0, 0.5, p1)) * 0.115;
        double g_fizz  = db2lin(lerp(-26.0, -0.5, p1)) * 0.072;
        double lp_mist = lerp(1750.0, 3450.0, p1);

        for (uint32_t n = 0; n < frames; ++n) {
            if ((sample_idx % CTRL) == 0) {
                driver.step(dt_ctrl, s_swell, s_crest, s_mist);
                for (int i = 0; i < 4; ++i) {
                    double bd = bed[i].drift.step(bed[i].rng, dt_ctrl);
                    bed[i].lp.set_lp(std::clamp(620.0 * std::exp2(bd * 0.40), 340.0, 1050.0), 0.70, fs);
                    double sd = swell[i].drift.step(swell[i].rng, dt_ctrl);
                    double sw_hi = std::clamp((1050.0 + 650.0 * s_swell) * std::exp2(sd * 0.28), 650.0, 2200.0);
                    swell[i].lp.set_lp(sw_hi, 0.68, fs);
                    double md = mist[i].drift.step(mist[i].rng, dt_ctrl);
                    mist[i].mist_lp.set_lp(std::clamp(lp_mist * std::exp2(md * 0.25), 1300.0, 4200.0), 0.62, fs);
                }
            }
            ++sample_idx;

            cur_swell += sm * (s_swell - cur_swell);
            cur_crest += sm * (s_crest - cur_crest);
            cur_mist  += sm * (s_mist  - cur_mist);

            double sb = shared_bed_lp.process(shared_bed_hp.process(shared_bed_fn.process(shared_bed_rng.normal())));
            for (int i = 0; i < 4; ++i) {
                double bi = bed[i].lp.process(bed[i].hp.process(bed[i].fn.process(bed[i].rng.normal())));
                ch[i][n] = (float)soft_clip((0.46 * sb + 0.89 * bi) * g_bed, 0.9);

                double sw = swell[i].lp.process(swell[i].roller_pk.process(swell[i].body_pk.process(swell[i].hp.process(swell[i].fn.process(swell[i].rng.normal())))));
                ch[4 + i][n] = (float)soft_clip(sw * cur_swell * g_swell, 0.9);

                double ms = mist[i].mist_lp.process(mist[i].mist_hp.process(mist[i].mist_fn.process(mist[i].rng.normal())));
                double fz_raw = mist[i].fizz_lp.process(mist[i].fizz_pk.process(mist[i].fizz_hp.process(mist[i].rng.normal())));
                double fz_tex = 0.65 + 0.35 * std::tanh(mist[i].fizz_am_lp.process(mist[i].rng.normal()) * 2.8);
                double fz_env = std::pow(std::clamp(0.55 * cur_crest + 0.45 * cur_mist, 0.0, 1.5), 1.35);
                ch[8 + i][n] = (float)soft_clip(ms * cur_mist * g_mist + fz_raw * fz_tex * fz_env * g_fizz, 0.9);
            }
        }
    }
};

} // namespace still_v3
