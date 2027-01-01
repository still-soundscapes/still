#pragma once
// Clean-room Still v3 12-Emitter Production Spatial Engine (8 Signed-Off Worlds):
//   0: Veil     — Colored noise (Brown <-> Pink <-> White) + 12-emitter spatial motion
//   1: Cabin    — Wooden cabin rain on shingled roof (light mist <-> continuous downpour)
//   2: Canopy   — Woodland breezes sweeping West <-> East + overhead rustling tree crowns
//   3: Undertow — Deep ocean swells (Kimura AR(1) + Gamma wave sets) + tuned recessed mist
//   4: Rain     — Gentle outdoor rainfall morphing Sheltered walls <-> Open wet tree leaves
//   5: Steam    — Cast-iron radiator boiler & hollow pipes + wide airy overhead vapor
//   6: Drift    — Warm highway cabin hum, paired cushioned axle bumps & soft passing breeze
//   7: Train    — Deep bogie roll, staggered front->rear 100%-noise rail clacks & coach shake
//
// Zero render-thread heap allocations, 8-hour wrapping phase accumulators, sample-rate
// invariant across 44.1 / 48 / 96 kHz, lock-free SPSC controls & lock-free visual telemetry.

#include "NoiseDSP.h"

#include <algorithm>
#include <array>
#include <atomic>
#include <cassert>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <memory>

namespace still_v3 {

static constexpr double PI = 3.14159265358979323846;
static constexpr double TWO_PI = 6.28318530717958647692;

inline double lerp(double a, double b, double t) { return a + (b - a) * t; }
inline double db2lin(double db) { return std::pow(10.0, db * 0.05); }
inline double soft_clip(double x, double drive = 1.0) {
    return std::tanh(x * drive) / std::max(1e-6, drive);
}
inline double clean(double x) { return std::abs(x) < 1e-24 ? 0.0 : x; }

inline double soft_atk_dec(int age, int atk_samps, double decay_rate) {
    if (age < 0) return 0.0;
    double atk = 1.0;
    if (atk_samps > 1 && age < atk_samps) {
        double u = (double)age / (double)atk_samps;
        atk = 0.5 * (1.0 - std::cos(PI * u));
    }
    double tail = std::max(0.0, (double)age - 0.5 * atk_samps);
    return atk * std::exp(-tail * decay_rate);
}

// Public-domain xoshiro256++ + SplitMix64 (Blackman & Vigna)
struct RNG {
    uint64_t s[4]{};
    bool has_spare = false;
    double spare = 0.0;

    explicit RNG(uint64_t seed = 1) { reseed(seed); }

    void reseed(uint64_t seed) {
        has_spare = false;
        for (int i = 0; i < 4; ++i) {
            uint64_t z = (seed += 0x9e3779b97f4a7c15ULL);
            z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
            z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
            s[i] = z ^ (z >> 31);
        }
    }

    static inline uint64_t rotl(uint64_t x, int k) { return (x << k) | (x >> (64 - k)); }

    inline uint64_t next_u64() {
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

    inline double uniform() {
        return (double(next_u64() >> 11) + 0.5) * (1.0 / 9007199254740992.0);
    }

    inline double uniform(double lo, double hi) { return lo + (hi - lo) * uniform(); }

    inline double normal() {
        if (has_spare) { has_spare = false; return spare; }
        double u1 = std::max(1e-12, uniform());
        double u2 = uniform();
        double mag = std::sqrt(-2.0 * std::log(u1));
        double ang = TWO_PI * u2;
        spare = mag * std::sin(ang);
        has_spare = true;
        return mag * std::cos(ang);
    }

    inline double exp_wait(double rate_hz) {
        return -std::log(std::max(1e-12, uniform())) / std::max(1e-6, rate_hz);
    }

    inline double gamma_int(int k, double theta) {
        double sum = 0.0;
        for (int i = 0; i < k; ++i) sum += -std::log(std::max(1e-12, uniform()));
        return sum * theta;
    }
};

struct Biquad {
    double b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0;
    double z1 = 0, z2 = 0;

    void reset() { z1 = z2 = 0.0; }

    inline double process(double x) {
        double y = b0 * x + z1;
        z1 = clean(b1 * x - a1 * y + z2);
        z2 = clean(b2 * x - a2 * y);
        return y;
    }

    void set_lp(double fc, double q, double fs) {
        fc = std::clamp(fc, 5.0, fs * 0.44);
        double w = TWO_PI * fc / fs;
        double c = std::cos(w), s = std::sin(w);
        double alpha = s / (2.0 * std::max(0.1, q));
        double a0 = 1.0 + alpha;
        b0 = (1.0 - c) * 0.5 / a0;
        b1 = (1.0 - c) / a0;
        b2 = b0;
        a1 = (-2.0 * c) / a0;
        a2 = (1.0 - alpha) / a0;
    }

    void set_hp(double fc, double q, double fs) {
        fc = std::clamp(fc, 5.0, fs * 0.44);
        double w = TWO_PI * fc / fs;
        double c = std::cos(w), s = std::sin(w);
        double alpha = s / (2.0 * std::max(0.1, q));
        double a0 = 1.0 + alpha;
        b0 = (1.0 + c) * 0.5 / a0;
        b1 = -(1.0 + c) / a0;
        b2 = b0;
        a1 = (-2.0 * c) / a0;
        a2 = (1.0 - alpha) / a0;
    }

    void set_bp(double fc, double q, double fs) {
        fc = std::clamp(fc, 5.0, fs * 0.44);
        double w = TWO_PI * fc / fs;
        double c = std::cos(w), s = std::sin(w);
        double alpha = s / (2.0 * std::max(0.1, q));
        double a0 = 1.0 + alpha;
        b0 = alpha / a0;
        b1 = 0.0;
        b2 = -alpha / a0;
        a1 = (-2.0 * c) / a0;
        a2 = (1.0 - alpha) / a0;
    }

    void set_peak(double fc, double q, double gain_db, double fs) {
        fc = std::clamp(fc, 5.0, fs * 0.44);
        double w = TWO_PI * fc / fs;
        double c = std::cos(w), s = std::sin(w);
        double alpha = s / (2.0 * std::max(0.1, q));
        double A = std::pow(10.0, gain_db / 40.0);
        double a0 = 1.0 + alpha / A;
        b0 = (1.0 + alpha * A) / a0;
        b1 = (-2.0 * c) / a0;
        b2 = (1.0 - alpha * A) / a0;
        a1 = (-2.0 * c) / a0;
        a2 = (1.0 - alpha / A) / a0;
    }
};

struct FractionalNoise {
    static constexpr int N = 8;
    double p[N]{}, z[N]{};
    double x1[N]{}, y1[N]{};
    double norm = 1.0;

    void configure(double alpha, double fs) {
        alpha = std::clamp(alpha, 0.0, 1.5);
        double f_min = 12.0;
        double f_max = std::min(18000.0, fs * 0.42);
        double ratio = std::pow(f_max / f_min, 1.0 / N);
        double g_at_1k = 1.0;
        for (int i = 0; i < N; ++i) {
            double fp = f_min * std::pow(ratio, i);
            double fz = fp * std::pow(ratio, 0.5 * alpha);
            p[i] = std::exp(-TWO_PI * fp / fs);
            z[i] = std::exp(-TWO_PI * fz / fs);
            double w = TWO_PI * 1000.0 / fs;
            double re_n = 1.0 - z[i] * std::cos(w), im_n = z[i] * std::sin(w);
            double re_d = 1.0 - p[i] * std::cos(w), im_d = p[i] * std::sin(w);
            g_at_1k *= std::sqrt((re_n * re_n + im_n * im_n) / (re_d * re_d + im_d * im_d + 1e-18));
        }
        norm = 1.0 / std::max(1e-4, g_at_1k);
    }

    inline double process(double x) {
        for (int i = 0; i < N; ++i) {
            double y = x - z[i] * x1[i] + p[i] * y1[i];
            x1[i] = x;
            y1[i] = clean(y);
            x = y1[i];
        }
        return x * norm;
    }
};

struct DualFractionalNoise {
    FractionalNoise s1, s2;
    bool two = false;
    void configure(double alpha, double fs) {
        if (alpha > 1.35) {
            two = true;
            s1.configure(alpha * 0.5, fs);
            s2.configure(alpha * 0.5, fs);
        } else {
            two = false;
            s1.configure(alpha, fs);
        }
    }
    inline double process(double x) {
        double y = s1.process(x);
        return two ? s2.process(y) : y;
    }
};

struct OUProcess {
    double val = 0.0;
    double tau = 5.0;
    double sigma = 1.0;

    inline double step(RNG &rng, double dt) {
        double a = std::exp(-dt / std::max(1e-4, tau));
        double s = sigma * std::sqrt(std::max(0.0, 1.0 - a * a));
        val = a * val + s * rng.normal();
        return val;
    }
};

struct HollowTubeComb {
    static constexpr int MAX_DELAY = 1024;
    std::array<double, MAX_DELAY> buf{};
    int wp = 0;
    int delay_samps = 120;
    double fb = 0.62;
    double damp = 0.45;
    double lp_state = 0.0;

    void configure(double delay_ms, double feedback, double damping, double fs) {
        delay_samps = std::clamp((int)std::round(delay_ms * 0.001 * fs), 8, MAX_DELAY - 2);
        fb = std::clamp(feedback, 0.0, 0.88);
        damp = std::clamp(damping, 0.05, 0.95);
    }

    inline double process(double x) {
        int rp = wp - delay_samps;
        if (rp < 0) rp += MAX_DELAY;
        double d = buf[rp];
        lp_state = clean(lp_state + damp * (d - lp_state));
        double y = x + fb * lp_state;
        buf[wp] = clean(y);
        if (++wp >= MAX_DELAY) wp = 0;
        return y;
    }
};

struct ModalHit {
    bool active = false;
    int age = 0;
    int attack_samps = 32;
    double decay = 0.999;
    double env = 0.0;
    double phase = 0.0;
    double dphase = 0.0;
    double noise_mix = 1.0;
    double amp = 0.0;
    int target_emitter = 0;
    Biquad bp;

    void trigger(double freq_hz, double q, double tau_sec, double attack_ms,
                 double amplitude, double n_mix, int emitter, double fs) {
        active = true;
        age = 0;
        attack_samps = std::max(1, (int)std::round(attack_ms * 0.001 * fs));
        decay = std::exp(-1.0 / std::max(0.002, tau_sec * fs));
        env = 1.0;
        phase = 0.0;
        dphase = TWO_PI * std::clamp(freq_hz, 20.0, fs * 0.42) / fs;
        noise_mix = std::clamp(n_mix, 0.0, 1.0);
        amp = amplitude;
        target_emitter = emitter;
        bp.reset();
        bp.set_bp(freq_hz, q, fs);
    }

    inline double process(RNG &rng) {
        if (!active) return 0.0;
        double atk = 1.0;
        if (age < attack_samps) {
            atk = 0.5 * (1.0 - std::cos(PI * (double)age / (double)attack_samps));
        }
        double n = bp.process(rng.normal());
        double tone = (noise_mix < 0.999) ? std::sin(phase) : 0.0;
        phase += dphase;
        if (phase >= TWO_PI) phase -= TWO_PI;
        double sig = atk * env * amp * (noise_mix * n + (1.0 - noise_mix) * tone);
        ++age;
        if (age >= attack_samps) env *= decay;
        if (env < 1e-4) active = false;
        return sig;
    }
};

struct ScheduledHit {
    bool used = false;
    double delay_sec = 0.0;
    double freq_hz = 100.0;
    double q = 2.0;
    double tau_sec = 0.05;
    double attack_ms = 1.2;
    double amp = 0.1;
    double noise_mix = 1.0;
    int target_emitter = 0;
};

template <size_t CAP = 128>
struct FixedHitQueue {
    std::array<ScheduledHit, CAP> items{};

    void push(double delay_sec, double freq_hz, double q, double tau_sec,
              double attack_ms, double amp, double noise_mix, int target_emitter) {
        for (auto &it : items) {
            if (!it.used) {
                it = {true, delay_sec, freq_hz, q, tau_sec, attack_ms, amp, noise_mix, target_emitter};
                return;
            }
        }
    }
};

inline void spherical_xyz(double radius, double azim_deg, double elev_deg, float &x, float &y, float &z) {
    double az = azim_deg * PI / 180.0;
    double el = elev_deg * PI / 180.0;
    double ce = std::cos(el);
    x = (float)(radius * ce * std::sin(az));
    y = (float)(radius * std::sin(el));
    z = (float)(-radius * ce * std::cos(az));
}

inline void cylindrical_xyz(double radius, double azim_deg, double height_m, float &x, float &y, float &z) {
    double az = azim_deg * PI / 180.0;
    x = (float)(radius * std::sin(az));
    y = (float)height_m;
    z = (float)(-radius * std::cos(az));
}

struct V3SceneBase {
    double fs = 48000.0;
    double p0 = 0.5, p1 = 0.5, p2 = 0.5;
    double t0 = 0.5, t1 = 0.5, t2 = 0.5; // smoothed targets
    virtual ~V3SceneBase() = default;
    void set_controls(double c0, double c1, double c2) {
        t0 = std::clamp(c0, 0.0, 1.0);
        t1 = std::clamp(c1, 0.0, 1.0);
        t2 = std::clamp(c2, 0.0, 1.0);
    }
    void smooth_controls(uint32_t frames) {
        double a = 1.0 - std::exp(-(double)frames / (0.06 * fs));
        p0 += a * (t0 - p0);
        p1 += a * (t1 - p1);
        p2 += a * (t2 - p2);
    }
    virtual void render_12(float *const *ch, uint32_t frames) = 0;
};

// ============================================================================
// Shared GustWave used by Canopy & Open Rain
// ============================================================================
struct GustWave {
    RNG rng;
    static constexpr int RING = 512; // ~2.56 s at 200 Hz
    std::array<double, RING> ring{};
    int wp = 0;

    double gust_age = 0.0, gust_rise = 1.4, gust_tail = 4.5, gust_amp = 0.0;
    double next_gust_wait = 1.2;
    bool in_gust = false;
    int dir = 1;
    OUProcess base_breeze{0.0, 9.5, 0.25};

    void init(uint64_t seed) {
        rng.reseed(seed);
        ring.fill(0.18);
    }

    void step(double dt, double breeze_ctl, double out_zone[4]) {
        double base = std::clamp(0.16 + 0.14 * breeze_ctl + base_breeze.step(rng, dt) * 0.14, 0.08, 0.48);
        double g = 0.0;
        if (!in_gust) {
            next_gust_wait -= dt;
            if (next_gust_wait <= 0.0) {
                in_gust = true;
                gust_age = 0.0;
                gust_rise = rng.uniform(0.7, 2.4);
                gust_tail = rng.uniform(2.2, 8.5);
                gust_amp  = rng.uniform(0.32, 1.25) * lerp(0.45, 1.30, breeze_ctl);
                if (rng.uniform() < 0.45) dir = -dir;
            }
        } else {
            gust_age += dt;
            if (gust_age < gust_rise) {
                double u = gust_age / gust_rise;
                g = gust_amp * (0.5 - 0.5 * std::cos(PI * u));
            } else {
                double t = gust_age - gust_rise;
                if (t < gust_tail) {
                    double u = t / gust_tail;
                    g = gust_amp * std::exp(-2.8 * u) * (0.5 + 0.5 * std::cos(PI * u * 0.5));
                } else {
                    in_gust = false;
                    next_gust_wait = std::clamp(rng.exp_wait(lerp(0.18, 0.42, breeze_ctl)), 0.35, 9.5);
                }
            }
        }
        ring[wp] = std::min(1.6, base + g);
        for (int z = 0; z < 4; ++z) {
            int ord = (dir > 0) ? z : (3 - z);
            int lag = std::clamp((int)std::round(ord * 0.48 / std::max(1e-4, dt)), 0, RING - 1);
            out_zone[z] = ring[(wp - lag + RING) % RING];
        }
        if (++wp >= RING) wp = 0;
    }
};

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
    uint64_t sample_idx = 0;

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
            spherical_xyz(r_deep, -135.0 + i * 90.0, -24.0 + (i % 2) * 14.0, out.emitters[i].x, out.emitters[i].y, out.emitters[i].z);
            out.emitters[i].reverbBlend = 0.02f;
            out.emitters[i].motionKind = STILL_MOTION_BREATHE;
            out.emitters[i].motionPeriod = 29.0f;
            out.emitters[i].motionAmount = (float)lerp(0.10, 0.36, p2);
            out.emitters[i].motionPhase = (float)(i * PI * 0.5);
        }
        for (int i = 0; i < 4; ++i) {
            cylindrical_xyz(r_hor, -105.0 + i * 90.0, -0.10 + (i % 2) * 0.28, out.emitters[4 + i].x, out.emitters[4 + i].y, out.emitters[4 + i].z);
            out.emitters[4 + i].reverbBlend = 0.03f;
            out.emitters[4 + i].motionKind = STILL_MOTION_ORBIT;
            out.emitters[4 + i].motionPeriod = 37.0f;
            out.emitters[4 + i].motionAmount = 0.0f;
            out.emitters[4 + i].motionPhase = (float)(i * 0.8);
        }
        for (int i = 0; i < 4; ++i) {
            spherical_xyz(r_can, -75.0 + i * 90.0, lerp(el_can_lo, el_can_hi, (double)i / 3.0), out.emitters[8 + i].x, out.emitters[8 + i].y, out.emitters[8 + i].z);
            out.emitters[8 + i].reverbBlend = 0.04f;
            out.emitters[8 + i].motionKind = STILL_MOTION_OVERHEAD_ARC;
            out.emitters[8 + i].motionPeriod = -23.0f;
            out.emitters[8 + i].motionAmount = 0.0f;
            out.emitters[8 + i].motionPhase = (float)(i * PI * 0.25);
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
    uint64_t sample_idx = 0;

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
            cylindrical_xyz(r_in, -135.0 + i * 90.0, -0.15 + (i % 2) * 0.24, out.emitters[i].x, out.emitters[i].y, out.emitters[i].z);
            out.emitters[i].reverbBlend = rev_in * 0.6f;
            out.emitters[i].motionKind = STILL_MOTION_BREATHE;
            out.emitters[i].motionPeriod = 23.0f + i * 4.0f;
            out.emitters[i].motionAmount = 0.08f;
            out.emitters[i].motionPhase = (float)(i * 1.4);
        }
        for (int i = 0; i < 4; ++i) {
            spherical_xyz(2.10, -110.0 + i * 90.0, 12.0 + (i % 2) * 14.0, out.emitters[4 + i].x, out.emitters[4 + i].y, out.emitters[4 + i].z);
            out.emitters[4 + i].reverbBlend = rev_in * 0.8f;
            out.emitters[4 + i].motionKind = STILL_MOTION_ORBIT;
            out.emitters[4 + i].motionPeriod = 39.0f;
            out.emitters[4 + i].motionAmount = 0.0f;
            out.emitters[4 + i].motionPhase = (float)(i * 1.5);
        }
        double raz[4] = {-55.0, 55.0, -130.0, 130.0};
        double rel[4] = {42.0, 58.0, 68.0, 48.0};
        for (int i = 0; i < 4; ++i) {
            spherical_xyz(r_roof, raz[i], rel[i], out.emitters[8 + i].x, out.emitters[8 + i].y, out.emitters[8 + i].z);
            out.emitters[8 + i].reverbBlend = rev_in;
            out.emitters[8 + i].motionKind = STILL_MOTION_WANDER;
            out.emitters[8 + i].motionPeriod = 19.0f + i * 3.0f;
            out.emitters[8 + i].motionAmount = 0.14f;
            out.emitters[8 + i].motionPhase = (float)(i * 1.3);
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

    uint64_t sample_idx = 0;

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
            cylindrical_xyz(r_tree * 1.08, zaz[i], 0.10, out.emitters[i].x, out.emitters[i].y, out.emitters[i].z);
            out.emitters[i].reverbBlend = 0.14f;
            out.emitters[i].motionKind = STILL_MOTION_WANDER;
            out.emitters[i].motionPeriod = 29.0f + i * 4.0f;
            out.emitters[i].motionAmount = 0.18f;
            out.emitters[i].motionPhase = (float)(i * 1.4);

            spherical_xyz(r_tree, zaz[i] * 0.92, el_lo + (i % 2) * 10.0, out.emitters[4 + i].x, out.emitters[4 + i].y, out.emitters[4 + i].z);
            out.emitters[4 + i].reverbBlend = 0.16f;
            out.emitters[4 + i].motionKind = STILL_MOTION_WANDER;
            out.emitters[4 + i].motionPeriod = 23.0f + i * 3.0f;
            out.emitters[4 + i].motionAmount = 0.22f;
            out.emitters[4 + i].motionPhase = (float)(i * 1.1);

            spherical_xyz(r_tree * 0.95, zaz[i] * 0.85, lerp(el_lo + 14.0, el_hi, (double)i / 3.0),
                          out.emitters[8 + i].x, out.emitters[8 + i].y, out.emitters[8 + i].z);
            out.emitters[8 + i].reverbBlend = 0.18f;
            out.emitters[8 + i].motionKind = STILL_MOTION_OVERHEAD_ARC;
            out.emitters[8 + i].motionPeriod = -27.0f - i * 2.0f;
            out.emitters[8 + i].motionAmount = 0.0f;
            out.emitters[8 + i].motionPhase = (float)(i * 1.6);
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
    uint64_t sample_idx = 0;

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
            cylindrical_xyz(r_bed, -135.0 + i * 90.0, -0.22, out.emitters[i].x, out.emitters[i].y, out.emitters[i].z);
            out.emitters[i].reverbBlend = 0.05f;
            out.emitters[i].motionKind = STILL_MOTION_BREATHE;
            out.emitters[i].motionPeriod = 27.0f;
            out.emitters[i].motionAmount = 0.20f;
            out.emitters[i].motionPhase = (float)(i * PI * 0.5);
        }
        for (int i = 0; i < 4; ++i) {
            cylindrical_xyz(r_swell, lerp(-arc, arc, (double)i / 3.0), -0.05 + (i % 2) * 0.14, out.emitters[4 + i].x, out.emitters[4 + i].y, out.emitters[4 + i].z);
            out.emitters[4 + i].reverbBlend = 0.12f;
            out.emitters[4 + i].motionKind = STILL_MOTION_WANDER;
            out.emitters[4 + i].motionPeriod = 21.0f + i * 3.0f;
            out.emitters[4 + i].motionAmount = 0.22f;
            out.emitters[4 + i].motionPhase = (float)(i * 1.3);
        }
        for (int i = 0; i < 4; ++i) {
            spherical_xyz(lerp(1.10, 1.75, p2), lerp(-165.0, 165.0, (double)i / 3.0), 12.0 + (i % 2) * 20.0, out.emitters[8 + i].x, out.emitters[8 + i].y, out.emitters[8 + i].z);
            out.emitters[8 + i].reverbBlend = 0.18f;
            out.emitters[8 + i].motionKind = STILL_MOTION_WANDER;
            out.emitters[8 + i].motionPeriod = 19.0f + i * 4.0f;
            out.emitters[8 + i].motionAmount = 0.26f;
            out.emitters[8 + i].motionPhase = (float)(i * 1.7);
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
    uint64_t sample_idx = 0;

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
            spherical_xyz(r_out * 1.10, zaz[i], lerp(12.0, 28.0, p2) + (i % 2) * 14.0,
                          out.emitters[i].x, out.emitters[i].y, out.emitters[i].z);
            out.emitters[i].reverbBlend = 0.14f;
            out.emitters[i].motionKind = STILL_MOTION_WANDER;
            out.emitters[i].motionPeriod = 27.0f + i * 4.0f;
            out.emitters[i].motionAmount = 0.16f;
            out.emitters[i].motionPhase = (float)(i * 1.2);
        }
        for (int i = 0; i < 4; ++i) {
            spherical_xyz(r_out * 0.90, zaz[i] * 0.85, 34.0 + (i % 2) * 26.0,
                          out.emitters[4 + i].x, out.emitters[4 + i].y, out.emitters[4 + i].z);
            out.emitters[4 + i].reverbBlend = 0.18f;
            out.emitters[4 + i].motionKind = STILL_MOTION_WANDER;
            out.emitters[4 + i].motionPeriod = 21.0f + i * 3.0f;
            out.emitters[4 + i].motionAmount = 0.20f;
            out.emitters[4 + i].motionPhase = (float)(i * 1.5);
        }
        double gaz[4] = {-75.0, 75.0, -155.0, 155.0};
        for (int i = 0; i < 4; ++i) {
            spherical_xyz(r_out * 0.92, gaz[i], -14.0, out.emitters[8 + i].x, out.emitters[8 + i].y, out.emitters[8 + i].z);
            out.emitters[8 + i].reverbBlend = 0.16f;
            out.emitters[8 + i].motionKind = STILL_MOTION_WANDER;
            out.emitters[8 + i].motionPeriod = 25.0f + i * 4.0f;
            out.emitters[8 + i].motionAmount = 0.15f;
            out.emitters[8 + i].motionPhase = (float)(i * 1.1);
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
    uint64_t sample_idx = 0;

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

        spherical_xyz(1.15, -8.0, -14.0, out.emitters[0].x, out.emitters[0].y, out.emitters[0].z);
        spherical_xyz(1.15,  8.0, -14.0, out.emitters[1].x, out.emitters[1].y, out.emitters[1].z);
        spherical_xyz(1.10, -pipe_spread * 0.65, -2.0, out.emitters[2].x, out.emitters[2].y, out.emitters[2].z);
        spherical_xyz(1.10,  pipe_spread * 0.65, -2.0, out.emitters[3].x, out.emitters[3].y, out.emitters[3].z);
        spherical_xyz(1.20, -pipe_spread, 8.0, out.emitters[4].x, out.emitters[4].y, out.emitters[4].z);
        spherical_xyz(1.20,  pipe_spread, 8.0, out.emitters[5].x, out.emitters[5].y, out.emitters[5].z);
        for (int i = 0; i < 6; ++i) {
            out.emitters[i].reverbBlend = (i >= 2) ? pipe_rev : 0.08f;
            out.emitters[i].motionKind = STILL_MOTION_BREATHE;
            out.emitters[i].motionPeriod = 21.0f + i * 3.0f;
            out.emitters[i].motionAmount = 0.06f;
            out.emitters[i].motionPhase = (float)(i * 1.1);
        }
        double jaz[6] = {-78.0, 78.0, -118.0, 118.0, -155.0, 155.0};
        double jel[6] = {18.0, 18.0, 34.0, 34.0, 52.0, 52.0};
        for (int i = 0; i < 6; ++i) {
            spherical_xyz(1.30, jaz[i], jel[i], out.emitters[6 + i].x, out.emitters[6 + i].y, out.emitters[6 + i].z);
            out.emitters[6 + i].reverbBlend = 0.08f;
            out.emitters[6 + i].motionKind = (i >= 4) ? STILL_MOTION_OVERHEAD_ARC : STILL_MOTION_WANDER;
            out.emitters[6 + i].motionPeriod = (i >= 4 && i % 2 != 0 ? -1.0f : 1.0f) * (23.0f + i * 3.0f);
            out.emitters[6 + i].motionAmount = 0.18f;
            out.emitters[6 + i].motionPhase = (float)(i * 1.05);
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
    uint64_t sample_idx = 0;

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
            cylindrical_xyz(r_cab * 1.08, az0[i], -0.32, out.emitters[i].x, out.emitters[i].y, out.emitters[i].z);
            out.emitters[i].reverbBlend = rev * 0.5f;
            out.emitters[i].motionKind = STILL_MOTION_BREATHE;
            out.emitters[i].motionPeriod = 24.0f + i * 4.0f;
            out.emitters[i].motionAmount = 0.06f;
            out.emitters[i].motionPhase = (float)(i * 1.5);
        }
        double az1[4] = {-55.0, 55.0, -125.0, 125.0};
        for (int i = 0; i < 4; ++i) {
            cylindrical_xyz(r_cab, az1[i], 0.08, out.emitters[4 + i].x, out.emitters[4 + i].y, out.emitters[4 + i].z);
            out.emitters[4 + i].reverbBlend = rev;
            out.emitters[4 + i].motionKind = STILL_MOTION_STATIC;
            out.emitters[4 + i].motionPeriod = 30.0f;
            out.emitters[4 + i].motionAmount = 0.0f;
            out.emitters[4 + i].motionPhase = 0.0f;
        }
        double az2[4] = {-45.0, 45.0, -135.0, 135.0};
        for (int i = 0; i < 4; ++i) {
            spherical_xyz(r_cab * 0.92, az2[i], 48.0, out.emitters[8 + i].x, out.emitters[8 + i].y, out.emitters[8 + i].z);
            out.emitters[8 + i].reverbBlend = rev * 0.9f;
            out.emitters[8 + i].motionKind = STILL_MOTION_WANDER;
            out.emitters[8 + i].motionPeriod = 28.0f + i * 3.0f;
            out.emitters[8 + i].motionAmount = 0.08f;
            out.emitters[8 + i].motionPhase = (float)(i * 1.2);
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
    FixedHitQueue<128> queue;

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
    uint64_t sample_idx = 0;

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
        hits[hit_cursor].trigger(f, q, tau, atk_ms, amp, 1.0, em, fs);
        hit_cursor = (hit_cursor + 1) % MAX_HITS;
    }

    void queue_rail_clack(double delay, double scale, int em, bool front_bogie) {
        double f_thud = front_bogie ? rng.uniform(58.0, 92.0) : rng.uniform(68.0, 108.0);
        queue.push(delay,         f_thud,                      1.6, rng.uniform(0.055, 0.095), 2.0, 1.35 * scale, 1.0, em);
        queue.push(delay + 0.002, rng.uniform(240.0, 480.0),   1.8, rng.uniform(0.026, 0.048), 1.2, 0.72 * scale, 1.0, em);
        queue.push(delay + 0.003, rng.uniform(1250.0, 3200.0), 1.6, rng.uniform(0.008, 0.018), 0.6, 0.44 * scale, 1.0, em);
        if (rng.uniform() < 0.65) {
            int wall = (rng.uniform() < 0.5) ? 8 : 9;
            queue.push(delay + rng.uniform(0.012, 0.032), rng.uniform(190.0, 420.0), 1.9,
                       rng.uniform(0.028, 0.060), 2.5, 0.24 * scale, 1.0, wall);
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

        spherical_xyz(0.95, -20.0, -32.0, out.emitters[0].x, out.emitters[0].y, out.emitters[0].z);
        spherical_xyz(0.95,  20.0, -32.0, out.emitters[1].x, out.emitters[1].y, out.emitters[1].z);
        cylindrical_xyz(w_coach, -70.0, -0.35, out.emitters[2].x, out.emitters[2].y, out.emitters[2].z);
        cylindrical_xyz(w_coach,  70.0, -0.35, out.emitters[3].x, out.emitters[3].y, out.emitters[3].z);
        cylindrical_xyz(w_coach, -112.0, -0.35, out.emitters[4].x, out.emitters[4].y, out.emitters[4].z);
        cylindrical_xyz(w_coach,  112.0, -0.35, out.emitters[5].x, out.emitters[5].y, out.emitters[5].z);
        out.emitters[6].x = 0.0f; out.emitters[6].y = -0.55f; out.emitters[6].z = -1.65f;
        out.emitters[7].x = 0.0f; out.emitters[7].y = -0.55f; out.emitters[7].z =  1.65f;
        cylindrical_xyz(w_coach * 0.90, -84.0, 0.08, out.emitters[8].x, out.emitters[8].y, out.emitters[8].z);
        cylindrical_xyz(w_coach * 0.90,  84.0, 0.08, out.emitters[9].x, out.emitters[9].y, out.emitters[9].z);
        spherical_xyz(w_coach * 1.05, -45.0, 52.0, out.emitters[10].x, out.emitters[10].y, out.emitters[10].z);
        spherical_xyz(w_coach * 1.05,  45.0, 52.0, out.emitters[11].x, out.emitters[11].y, out.emitters[11].z);

        for (int i = 0; i < 12; ++i) {
            out.emitters[i].reverbBlend = (i >= 6) ? rev_c : rev_c * 0.6f;
            out.emitters[i].motionKind = STILL_MOTION_STATIC;
            out.emitters[i].motionPeriod = 0.0f;
            out.emitters[i].motionAmount = 0.0f;
            out.emitters[i].motionPhase = 0.0f;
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
    std::atomic<int32_t> custom_layer_bypass{0};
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
            auto &sc = scenes[active_scene];
            sc->p0 = sc->t0 = std::clamp(target.primary, 0.0, 1.0);
            sc->p1 = sc->t1 = std::clamp(target.secondary, 0.0, 1.0);
            sc->p2 = sc->t2 = std::clamp(target.tertiary, 0.0, 1.0);
            sm_low = sm_mid = sm_high = sm_pulse = sm_env = 0.0;
        }

        if (target.sceneId != active_scene) {
            if (gate < 5e-4) {
                prev_scene = active_scene = target.sceneId;
                xfade_pos = 1.0;
                auto &sc = scenes[active_scene];
                sc->p0 = sc->t0 = std::clamp(target.primary, 0.0, 1.0);
                sc->p1 = sc->t1 = std::clamp(target.secondary, 0.0, 1.0);
                sc->p2 = sc->t2 = std::clamp(target.tertiary, 0.0, 1.0);
            } else if (xfade_pos >= 1.0) {
                prev_scene = active_scene;
                active_scene = target.sceneId;
                xfade_pos = 0.0;
                // Snap controls immediately on the newly entering scene so no stale slider jump occurs
                auto &sc = scenes[active_scene];
                sc->p0 = sc->t0 = std::clamp(target.primary, 0.0, 1.0);
                sc->p1 = sc->t1 = std::clamp(target.secondary, 0.0, 1.0);
                sc->p2 = sc->t2 = std::clamp(target.tertiary, 0.0, 1.0);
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
