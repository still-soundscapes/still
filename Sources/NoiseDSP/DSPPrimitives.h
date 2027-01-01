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
        noise_seed(s, seed);
    }

    inline uint64_t next_u64() { return noise_rng_next(s); }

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

    static std::pair<double, double> cos_alpha(double fc, double q, double fs) {
        double w = TWO_PI * std::clamp(fc, 5.0, fs * 0.44) / fs;
        return {std::cos(w), std::sin(w) / (2.0 * std::max(0.1, q))};
    }

    void set_lp(double fc, double q, double fs) {
        const auto [c, alpha] = cos_alpha(fc, q, fs);
        double a0 = 1.0 + alpha;
        b0 = (1.0 - c) * 0.5 / a0;
        b1 = (1.0 - c) / a0;
        b2 = b0;
        a1 = (-2.0 * c) / a0;
        a2 = (1.0 - alpha) / a0;
    }

    void set_hp(double fc, double q, double fs) {
        const auto [c, alpha] = cos_alpha(fc, q, fs);
        double a0 = 1.0 + alpha;
        b0 = (1.0 + c) * 0.5 / a0;
        b1 = -(1.0 + c) / a0;
        b2 = b0;
        a1 = (-2.0 * c) / a0;
        a2 = (1.0 - alpha) / a0;
    }

    void set_bp(double fc, double q, double fs) {
        const auto [c, alpha] = cos_alpha(fc, q, fs);
        double a0 = 1.0 + alpha;
        b0 = alpha / a0;
        b1 = 0.0;
        b2 = -alpha / a0;
        a1 = (-2.0 * c) / a0;
        a2 = (1.0 - alpha) / a0;
    }

    void set_peak(double fc, double q, double gain_db, double fs) {
        const auto [c, alpha] = cos_alpha(fc, q, fs);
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
    double amp = 0.0;
    int target_emitter = 0;
    Biquad bp;

    void trigger(double freq_hz, double q, double tau_sec, double attack_ms,
                 double amplitude, int emitter, double fs) {
        active = true;
        age = 0;
        attack_samps = std::max(1, (int)std::round(attack_ms * 0.001 * fs));
        decay = std::exp(-1.0 / std::max(0.002, tau_sec * fs));
        env = 1.0;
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
        double sig = atk * env * amp * n;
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
    int target_emitter = 0;
};

struct FixedHitQueue {
    std::array<ScheduledHit, 128> items{};

    void push(double delay_sec, double freq_hz, double q, double tau_sec,
              double attack_ms, double amp, int target_emitter) {
        for (auto &it : items) {
            if (!it.used) {
                it = {true, delay_sec, freq_hz, q, tau_sec, attack_ms, amp, target_emitter};
                return;
            }
        }
    }
};

inline void spherical_xyz(double radius, double azim_deg, double elev_deg, StillEmitterLayout &e) {
    double az = azim_deg * PI / 180.0;
    double el = elev_deg * PI / 180.0;
    double ce = std::cos(el);
    e.x = (float)(radius * ce * std::sin(az));
    e.y = (float)(radius * std::sin(el));
    e.z = (float)(-radius * ce * std::cos(az));
}

inline void cylindrical_xyz(double radius, double azim_deg, double height_m, StillEmitterLayout &e) {
    double az = azim_deg * PI / 180.0;
    e.x = (float)(radius * std::sin(az));
    e.y = (float)height_m;
    e.z = (float)(-radius * std::cos(az));
}

inline void set_motion(StillEmitterLayout &e, float blend, int32_t kind, float period, float amount, double phase) {
    e.reverbBlend = blend;
    e.motionKind = kind;
    e.motionPeriod = period;
    e.motionAmount = amount;
    e.motionPhase = (float)phase;
}

struct V3SceneBase {
    double fs = 48000.0;
    double p0 = 0.5, p1 = 0.5, p2 = 0.5;
    double t0 = 0.5, t1 = 0.5, t2 = 0.5; // smoothed targets
    virtual ~V3SceneBase() = default;
    uint64_t sample_idx = 0;
    void snap_controls(double a, double b, double c) {
        set_controls(a, b, c);
        p0 = t0; p1 = t1; p2 = t2;
    }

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

} // namespace still_v3
