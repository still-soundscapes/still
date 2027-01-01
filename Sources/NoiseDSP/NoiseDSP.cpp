#include "NoiseDSP.h"
#ifdef STILL_ENABLE_LEGACY_FIRE_DIAGNOSTICS
#include "SDTFire.h"
#include "SampleFire.h"
#endif
#include <algorithm>
#include <atomic>
#include <cassert>
#include <cmath>
#include <complex>
#include <memory>
#include <tuple>

static_assert(std::atomic<uint32_t>::is_always_lock_free, "Lock-free queue required");

static constexpr double pi = 3.14159265358979323846;

static uint64_t rotl(uint64_t x, int k) {
    return (x << k) | (x >> (64 - k));
}

uint64_t noise_rng_next(uint64_t s[4]) {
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

void noise_seed(uint64_t s[4], uint64_t seed) {
    for (int i = 0; i < 4; i++) {
        uint64_t z = (seed += 0x9e3779b97f4a7c15ULL);
        z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9ULL;
        z = (z ^ (z >> 27)) * 0x94d049bb133111ebULL;
        s[i] = z ^ (z >> 31);
    }
}

static double uniform(uint64_t s[4]) {
    return double(noise_rng_next(s) >> 40) * (1.0 / 8388608.0) - 1.0;
}

static double unit(uint64_t rng[4]) {
    return (double(noise_rng_next(rng) >> 11) + 0.5) / 9007199254740992.0;
}

static double clean(double x) {
    return std::abs(x) < 1e-24 ? 0.0 : x;
}

static double aWeighting(double f) {
    double f2 = f * f;
    return std::pow(10.0, 2.0 / 20.0) * 12194.0 * 12194.0 * f2 * f2 /
        ((f2 + 20.6 * 20.6) *
         std::sqrt((f2 + 107.7 * 107.7) * (f2 + 737.9 * 737.9)) *
         (f2 + 12194.0 * 12194.0));
}

static double softLimit(double x) {
    // Linear below 0.7, continuous slope soft knee above; never exceeds 0.95.
    double u = std::abs(x);
    return u <= 0.7 ? x : std::copysign(0.7 + 0.25 * std::tanh((u - 0.7) / 0.25), x);
}

struct Filter {
    double b0 = 1, b1 = 0, b2 = 0, a1 = 0, a2 = 0, z1 = 0, z2 = 0;

    double run(double x) {
        double y = b0 * x + z1;
        z1 = clean(b1 * x - a1 * y + z2);
        z2 = clean(b2 * x - a2 * y);
        return y;
    }

    void set(int type, double freq, double gain, double fs, double q = 0.70710678) {
        freq = std::clamp(freq, 5.0, fs * 0.45);
        double w = 2 * pi * freq / fs;
        double c = std::cos(w);
        double s = std::sin(w);
        double alpha = s / (2 * q);
        double A = std::pow(10.0, gain / 40.0);
        double a0 = 1;
        if (type == 0) {
            b0 = (1 - c) / 2;
            b1 = 1 - c;
            b2 = b0;
            a0 = 1 + alpha;
            a1 = -2 * c;
            a2 = 1 - alpha;
        } else if (type == 1) {
            b0 = (1 + c) / 2;
            b1 = -1 - c;
            b2 = b0;
            a0 = 1 + alpha;
            a1 = -2 * c;
            a2 = 1 - alpha;
        } else if (type == 2) {
            b0 = 1 + alpha * A;
            b1 = -2 * c;
            b2 = 1 - alpha * A;
            a0 = 1 + alpha / A;
            a1 = -2 * c;
            a2 = 1 - alpha / A;
        } else {
            b0 = alpha;
            b1 = 0;
            b2 = -alpha;
            a0 = 1 + alpha;
            a1 = -2 * c;
            a2 = 1 - alpha;
        }
        b0 /= a0;
        b1 /= a0;
        b2 /= a0;
        a1 /= a0;
        a2 /= a0;
    }
};

struct Channel {
    uint64_t rng[4]{};
    double pinkY[16]{}, pinkX[16]{}, p[16]{}, z[16]{};
    double brown = 0;
    Filter hp, lp, warm, pres, soft, hum;

    void init(double fs, uint64_t seed) {
        noise_seed(rng, seed);
        double ratio = std::pow(100000.0 / 2.0, 1.0 / 16.0);
        for (int i = 0; i < 16; i++) {
            double f = 2.0 * std::pow(ratio, i);
            p[i] = std::exp(-2 * pi * f / fs);
            z[i] = std::exp(-2 * pi * f * std::sqrt(ratio) / fs);
        }
        soft.set(0, 650, 0, fs);
        hum.set(3, 110, 0, fs, 12);
    }
};

// Predict long-term, A-weighted power from the actual generator/filter responses.
// Runs on the submitting thread, never in the real-time callback.
static double normalization(double fs, const NoiseParameters &p) {
    using C = std::complex<double>;
    Channel h;
    h.init(fs, 1);
    h.hp.set(1, p.highpass, 0, fs);
    h.lp.set(0, p.lowpass, 0, fs);
    h.warm.set(2, 180, p.warmth, fs);
    h.pres.set(2, 2800, p.presence, fs);
    double energy = 0;
    constexpr int bands = 768;
    const double step = std::log((fs * 0.5) / 1.0) / bands;
    for (int i = 0; i < bands; i++) {
        double f = std::exp((i + 0.5) * step);
        C z = std::polar(1.0, -2 * pi * f / fs);
        auto response = [&](const Filter &b) {
            return (b.b0 + b.b1 * z + b.b2 * z * z) / (1.0 + b.a1 * z + b.a2 * z * z);
        };
        C pink = 0.28;
        for (int k = 0; k < 16; k++) {
            pink *= (1.0 - h.z[k] * z) / (1.0 - h.p[k] * z);
        }
        C brown = 0.025 / (1.0 - std::exp(-2 * pi * 2.0 / fs) * z);
        double color = std::clamp(double(p.color), 0.0, 2.0);
        C colored = color < 1 ? 1.0 - color + pink * color : pink * (2 - color) + brown * (color - 1);
        C soft = response(h.soft) * pink;
        C hum = response(h.hum) * 4.0;
        double power = std::norm(colored);
        switch (p.texture) {
            case 1: power = std::norm(0.8 * soft + 0.27 * hum) + std::norm(0.03 * hum) * 0.5; break;
            case 2: power = std::norm(2.0 * soft) * (0.58 * 0.58 + (0.25 * 0.25 + 0.12 * 0.12) * 0.5); break;
            case 3: power = std::norm(pink) * (0.15 * 0.15 + 2 * 0.15 * 0.85 * 3.0 / 8.0 + 0.85 * 0.85 * 35.0 / 128.0); break;
            case 4: power = 0.65 * 0.65 + 0.12 * 0.12 * 0.5; break;
            case 5: power = std::norm(0.65 * hum + 0.3 * soft) + std::norm(0.25 * hum) * 0.5; break;
        }
        double weight = aWeighting(f);
        energy += power * std::norm(response(h.hp) * response(h.lp) * response(h.warm) * response(h.pres)) *
            weight * weight * f * step;
    }
    // Uniform noise variance is 1/3. Leave ample peak headroom at full volume.
    return std::clamp(0.025 / std::sqrt(std::max(energy * 2 / (3 * fs), 1e-12)), 0.001, 64.0);
}

// Excludes presentationDB so trim changes smooth live without dipping to silence or resetting RNG.
static auto structuralLayerKey(const NoiseLayer &p) {
    return std::tie(
        p.excitation, p.exponent, p.lowHz, p.highHz, p.eventRate, p.regularity,
        p.attack, p.decay, p.variation, p.toneHz, p.period, p.jitter,
        p.rise, p.fall, p.delay, p.floor, p.brightness, p.driverSeed,
        p.loudnessMode, p.spectralDriftRate, p.spectralDriftOctaves);
}

static bool validLayer(const NoiseLayer &p) {
    for (double v : {p.exponent, p.lowHz, p.highHz, p.eventRate, p.regularity, p.attack, p.decay,
                     p.variation, p.toneHz, p.period, p.jitter, p.rise, p.fall, p.delay,
                     p.floor, p.brightness, p.presentationDB,
                     p.spectralDriftRate, p.spectralDriftOctaves}) {
        if (!std::isfinite(v)) return false;
    }
    const bool needsEvents = p.excitation == 1 || p.excitation >= 3;
#ifdef STILL_ENABLE_LEGACY_FIRE_DIAGNOSTICS
    const int maxExcitation = 6;
#else
    const int maxExcitation = 2;
#endif
    return p.excitation >= 0 && p.excitation <= maxExcitation &&
        (p.loudnessMode == 0 || p.loudnessMode == 1) &&
        p.spectralDriftRate >= 0 && p.spectralDriftRate <= 5 &&
        p.spectralDriftOctaves >= 0 && p.spectralDriftOctaves <= 2 &&
        p.exponent >= 0 && p.exponent <= 3.4 &&
        p.lowHz >= 5 && p.highHz > p.lowHz && p.highHz <= 20000 &&
        p.eventRate >= 0 && p.eventRate <= 100 &&
        p.regularity >= 0 && p.regularity <= 1 &&
        p.attack >= 0 && p.attack <= 1 &&
        p.decay >= 0 && p.decay <= 2 &&
        (!needsEvents || (p.eventRate > 0 && p.decay >= 0.001)) &&
        p.variation >= 0 && p.variation <= 1 &&
        p.toneHz >= 0 && p.toneHz <= 2000 && (p.excitation != 2 || p.toneHz >= 20) &&
        p.period >= 0 && p.period <= 30 &&
        p.jitter >= 0 && p.jitter <= 0.5 &&
        p.delay >= 0 && p.delay <= 5 &&
        p.rise >= 0 && p.rise <= 5 &&
        p.fall >= 0 && p.fall <= 10 &&
        (p.period == 0 || (p.period >= 2 && p.rise >= 0.1 && p.fall >= 0.1 &&
                           p.delay + p.rise + p.fall <= 3 * p.period * (1 - p.jitter))) &&
        p.floor >= 0 && p.floor <= 1 &&
        p.brightness >= 0 && p.brightness <= 1 &&
        p.presentationDB >= -60 && p.presentationDB <= 24;
}

struct PreparedLayer {
    NoiseLayer config{};
    double poles[16]{}, zeros[16]{};
    double gain = 1, presentationGain = 1;
    Filter hp, lp, antialias[4];
    double physicalRatio = 1;

    void prepare(NoiseLayer p, double fs) {
        config = p;
        presentationGain = std::pow(10.0, p.presentationDB / 20.0);
#ifdef STILL_ENABLE_LEGACY_FIRE_DIAGNOSTICS
        if (p.excitation >= 5) return; // Recorded mono buffers already contain their spectra/tails.
        if (p.excitation >= 3) {
            physicalRatio = sdt_fire::internalRate / fs;
            hp.set(1, 20, 0, sdt_fire::internalRate);
            for (int i = 0; i < 4; i++) {
                antialias[i].set(0, std::min(6000.0, fs * 0.25), 0, sdt_fire::internalRate,
                                 1.0 / (2 * std::cos((2 * i + 1) * pi / 16)));
            }
            return;
        }
#endif
        hp.set(1, p.lowHz, 0, fs);
        lp.set(0, p.highHz, 0, fs);
        double ratio = std::pow(100000.0 / 2.0, 1.0 / 16.0);
        for (int i = 0; i < 16; i++) {
            double f = 2.0 * std::pow(ratio, i);
            poles[i] = std::exp(-2 * pi * f / fs);
            zeros[i] = std::exp(-2 * pi * f * std::pow(ratio, p.exponent / 2.0) / fs);
        }
        using C = std::complex<double>;
        double energy = 0;
        double step = std::log(fs * 0.5) / 768.0;
        for (int i = 0; i < 768; i++) {
            double f = std::exp((i + 0.5) * step);
            C z = std::polar(1.0, -2 * pi * f / fs);
            C h = 1.0;
            for (int k = 0; k < 16; k++) {
                h *= (1.0 - zeros[k] * z) / (1.0 - poles[k] * z);
            }
            for (auto b : {hp, lp}) {
                h *= (b.b0 + b.b1 * z + b.b2 * z * z) / (1.0 + b.a1 * z + b.a2 * z * z);
            }
            double weight = p.loudnessMode == 1 ? aWeighting(f) : 1.0;
            energy += std::norm(h) * weight * weight * f * step;
        }
        // Clamp extreme A-weighted boosts for sub-audible bands so headroom stays safe.
        double rawGain = 1.0 / std::sqrt(std::max(energy * 2 / (3 * fs), 1e-20));
        gain = p.loudnessMode == 1 ? std::clamp(rawGain, 0.01, 32.0) : rawGain;
    }
};

static double envelope(double age, double rise, double fall) {
    if (age < 0 || age >= rise + fall) return 0;
    double x = age < rise ? age / std::max(rise, 1e-9) : 1.0 - (age - rise) / fall;
    return x * x * (3 - 2 * x);
}

struct LayerState {
#ifdef STILL_ENABLE_LEGACY_FIRE_DIAGNOSTICS
    static constexpr size_t maxSampleGroupCount =
        sample_fire::crackleCount > sample_fire::popCount
            ? sample_fire::crackleCount
            : sample_fire::popCount;
#endif

    PreparedLayer prepared{};
    uint64_t detail[4]{}, events[4]{}, driftRng[4]{};
    double x[16]{}, y[16]{};
    double clock = 0, nextEvent = 0;
    double nextSpectralEvent = 0, driftTarget = 0, driftStage = 0, driftCurrent = 0;
    double driftTau = 2.5, driftAlpha = 0, driftGain = 1.0;
    uint32_t driftTick = 0;
    double physicalPhase = 0, physicalPrevious = 0, physicalCurrent = 0;
    int64_t waveSlot = -1;
#ifdef STILL_ENABLE_LEGACY_FIRE_DIAGNOSTICS
    int sampleBag[maxSampleGroupCount]{};
    int samplesLeft = 0, lastSample = -1;
#endif

    struct Voice {
        double start = -100, duration = 0, amplitude = 0;
        int variant = 0;
        size_t frame = 0;
    } voices[8];

    double waves[4]{-100, -100, -100, -100};

    void init(const PreparedLayer &p, uint64_t seed) {
        *this = LayerState{};
        prepared = p;
        physicalPhase = -p.physicalRatio;
        noise_seed(detail, seed);
        noise_seed(events, seed ^ 0xa63d2bULL);
        noise_seed(driftRng, seed ^ 0x51c9a7ULL);
        if (p.config.spectralDriftRate > 0 && p.config.spectralDriftOctaves > 0) {
            // Start each emitter at its own initial random spectral offset so layers are immediately varied.
            driftTarget = (2.0 * unit(driftRng) - 1.0) * p.config.spectralDriftOctaves;
            driftStage = driftCurrent = driftTarget * 0.5;
            driftTau = 1.5 + 2.5 * unit(driftRng);
            driftAlpha = 0; // Computed lazily on first sample with exact fs.
            driftGain = std::pow(2.0, -0.18 * driftCurrent);
            nextSpectralEvent = -std::log(unit(driftRng)) / p.config.spectralDriftRate;
        }
    }

#ifdef STILL_ENABLE_LEGACY_FIRE_DIAGNOSTICS
    double run(double fs, double timeline, sdt_fire::Bank &fire, const sample_fire::Bank &samples) {
        return run(fs, timeline, &fire, &samples) * prepared.presentationGain;
    }

    double run(double fs, double timeline, sdt_fire::Bank *fire, const sample_fire::Bank *samples) {
#else
    double run(double fs, double timeline) {
#endif
        const auto &p = prepared.config;
        double activity = 1;
        if (p.period > 0) {
            int64_t slot = int64_t(timeline / p.period);
            if (slot != waveSlot) {
                waveSlot = slot;
                // Jittered slots give variable positive intervals without replaying past events.
                // Absolute render time keeps bindings aligned through independent layer changes.
                for (int i = 0; i < 4; i++) {
                    int64_t index = slot - i;
                    uint64_t rng[4];
                    noise_seed(rng, p.driverSeed ^ uint64_t(index));
                    waves[i] = index < 0 ? -100 : (double(index) + p.jitter * unit(rng)) * p.period;
                }
            }
            activity = 0;
            for (double start : waves) {
                activity += envelope(timeline - start - p.delay, p.rise, p.fall);
            }
            activity = std::min(1.0, activity);
        }

#ifdef STILL_ENABLE_LEGACY_FIRE_DIAGNOSTICS
        if (p.excitation >= 5) {
            if (!samples) {
                clock += 1 / fs;
                return 0;
            }
            if (clock >= nextEvent) {
                for (auto &v : voices) {
                    if (clock >= v.start + v.duration) {
                        // Keep event RNG consumption/rates independent of library selection.
                        (void)unit(events);
                        const double amplitude = 1 - p.variation * unit(events);
                        const int count = int(p.excitation == 5 ? sample_fire::crackleCount : sample_fire::popCount);
                        const int offset = p.excitation == 5 ? 0 : int(sample_fire::crackleCount);
                        if (samplesLeft == 0) {
                            for (int i = 0; i < count; ++i) sampleBag[i] = offset + i;
                            for (int i = count - 1; i > 0; --i) {
                                std::swap(sampleBag[i], sampleBag[std::min(i, int(unit(detail) * (i + 1)))]);
                            }
                            if (sampleBag[count - 1] == lastSample) {
                                std::swap(sampleBag[count - 1], sampleBag[0]);
                            }
                            samplesLeft = count;
                        }
                        const int index = sampleBag[--samplesLeft];
                        lastSample = index;
                        v = {clock, double(samples->frames(index)) / fs, amplitude, index, 0};
                        break;
                    }
                }
                const double interval = ((1 - p.regularity) * (-std::log(unit(events))) + p.regularity) / p.eventRate;
                nextEvent = clock + std::max(1 / fs, interval);
            }
            double value = 0;
            for (auto &v : voices) {
                if (v.duration > 0 && v.frame < samples->frames(v.variant)) {
                    value += v.amplitude * samples->at(v.variant, v.frame++);
                }
            }
            clock += 1 / fs;
            // Fixed listening trims compensate the common .03 DSP gain and recipe levels.
            return value * (p.excitation == 5 ? 10 : 60) * (p.floor + (1 - p.floor) * activity);
        }

        if (p.excitation >= 3) {
            if (!fire) {
                clock += 1 / fs;
                return 0;
            }
            if (clock >= nextEvent) {
                for (auto &v : voices) {
                    if (clock >= v.start + v.duration) {
                        const double shape = unit(events);
                        const double amplitude = 1 - p.variation * unit(events);
                        v = {clock, 0.25, amplitude, std::min(7, int(shape * 8))};
                        fire->start(int(&v - voices), p.excitation, v.variant, amplitude, noise_rng_next(detail));
                        break;
                    }
                }
                const double interval = ((1 - p.regularity) * (-std::log(unit(events))) + p.regularity) / p.eventRate;
                nextEvent = clock + std::max(1 / fs, interval);
            }
            // Fixed internal clock keeps fracture randomness independent of the device rate.
            physicalPhase += prepared.physicalRatio;
            while (physicalPhase >= 1) {
                physicalPrevious = physicalCurrent;
                physicalCurrent = prepared.hp.run(fire->step());
                for (auto &filter : prepared.antialias) {
                    physicalCurrent = filter.run(physicalCurrent);
                }
                physicalPhase -= 1;
            }
            const double value = physicalPrevious + physicalPhase * (physicalCurrent - physicalPrevious);
            clock += 1 / fs;
            return value * (p.excitation == 3 ? 27 : 9.5) * (p.floor + (1 - p.floor) * activity);
        }
#endif

        // Optional Poisson-timed non-repeating spectral wander for continuous noise layers.
        double activeDriftGain = 1.0;
        if (p.excitation == 0 && p.spectralDriftRate > 0 && p.spectralDriftOctaves > 0) {
            if (clock >= nextSpectralEvent) {
                driftTarget = (2.0 * unit(driftRng) - 1.0) * p.spectralDriftOctaves;
                driftTau = 1.2 + 2.8 * unit(driftRng);
                driftAlpha = 1.0 - std::exp(-1.0 / (fs * driftTau));
                nextSpectralEvent = clock + std::max(0.15, -std::log(unit(driftRng)) / p.spectralDriftRate);
            } else if (driftAlpha == 0) {
                driftAlpha = 1.0 - std::exp(-1.0 / (fs * driftTau));
            }
            driftStage += (driftTarget - driftStage) * driftAlpha;
            driftCurrent += (driftStage - driftCurrent) * driftAlpha;
            if ((driftTick++ & 63) == 0) {
                const double maxHigh = fs * 0.44;
                const double dynLow = std::clamp(p.lowHz * std::pow(2.0, driftCurrent * 0.45), 5.0, fs * 0.40);
                const double minHigh = std::min(dynLow * 1.35, maxHigh);
                const double dynHigh = std::clamp(p.highHz * std::pow(2.0, driftCurrent), minHigh, maxHigh);
                prepared.hp.set(1, dynLow, 0, fs);
                prepared.lp.set(0, dynHigh, 0, fs);
                // Subtle compensation updated with filter coefficients (once per 64 samples).
                driftGain = std::pow(2.0, -0.18 * driftCurrent);
            }
            activeDriftGain = driftGain;
        }

        double white = uniform(detail);
        double colored = white;
        // Skip the 16-stage pinking cascade when exponent == 0 (poles == zeros is an identity no-op).
        if (p.exponent > 1e-6) {
            for (int k = 0; k < 16; k++) {
                double out = colored - prepared.zeros[k] * x[k] + prepared.poles[k] * y[k];
                x[k] = colored;
                y[k] = clean(out);
                colored = out;
            }
        }
        colored = prepared.lp.run(prepared.hp.run(colored)) * prepared.gain * activeDriftGain;
        // Brightening follows the same breaker, not an unrelated modulation oscillator.
        if (p.brightness > 0) {
            static constexpr double sqrt3 = 1.7320508075688772;
            const double mix = p.brightness * activity;
            colored = colored * (1.0 - mix) + white * sqrt3 * mix;
        }
        double value = colored;
        if (p.excitation == 2) {
            static constexpr double sqrt2 = 1.4142135623730951;
            const double phase = 2 * pi * std::fmod(timeline * p.toneHz, 1.0);
            value = sqrt2 * std::sin(phase);
        } else if (p.excitation == 1) {
            if (clock >= nextEvent) {
                // Saturation drops the new event; bounded scan and no voice stealing discontinuity.
                for (auto &v : voices) {
                    if (clock >= v.start + v.duration) {
                        v = {clock, p.attack + p.decay * (0.7 + 0.6 * unit(events)), 1 - p.variation * unit(events)};
                        break;
                    }
                }
                double interval = ((1 - p.regularity) * (-std::log(unit(events))) + p.regularity) / p.eventRate;
                nextEvent = clock + std::max(1 / fs, interval);
            }
            double level = 0;
            for (const auto &v : voices) {
                level += v.amplitude * envelope(clock - v.start, p.attack, std::max(0.001, v.duration - p.attack));
            }
            if (p.toneHz > 0) {
                const double phase = 2 * pi * std::fmod(timeline * p.toneHz, 1.0);
                value = level * (0.5 * colored + 0.5 * std::sin(phase));
            } else {
                value = level * colored;
            }
        }
        clock += 1 / fs;
        return value * (p.floor + (1 - p.floor) * activity);
    }
};

struct QueuedParameters {
    NoiseParameters parameters{};
    double gain = 0.22;
    bool isLayer = false;
    PreparedLayer layer{};
#ifdef STILL_ENABLE_LEGACY_FIRE_DIAGNOSTICS
    sdt_fire::Bank *fire = nullptr;
    const sample_fire::Bank *samples = nullptr;
#endif
};

#ifndef NDEBUG
struct SubmitGuard {
    std::atomic<bool> &flag;
    explicit SubmitGuard(std::atomic<bool> &f) : flag(f) {
        const bool concurrent = flag.exchange(true, std::memory_order_acq_rel);
        assert(!concurrent && "noise_submit* requires a single producer thread");
        (void)concurrent;
    }
    ~SubmitGuard() {
        flag.store(false, std::memory_order_release);
    }
};
#endif

struct NoiseDSP {
    double fs;
    Channel ch[2];
    QueuedParameters queue[64]{};
    NoiseParameters target{}, cur{};
    double targetGain = 0.22, normalizedGain = 0.22;

    // Control-thread caches (never touched on the audio thread).
    NoiseParameters calibrated{};
    double calibratedGain = 0.22;
    bool hasCalibration = false;
    PreparedLayer cachedLayer{};
    bool hasPreparedLayer = false;
#ifndef NDEBUG
    std::atomic<bool> submitting{false};
#endif
#ifdef STILL_ENABLE_LEGACY_FIRE_DIAGNOSTICS
    std::unique_ptr<sdt_fire::Bank> fireOwner;
    std::shared_ptr<const sample_fire::Bank> samplesOwner;
#endif

    // Lock-free SPSC queue and atomic status counters.
    std::atomic<uint32_t> write{0}, read{0}, remain{0}, finished{0}, appliedTimerRevision{0};

    // Audio-thread state.
    uint32_t tick = 0, timerRevision = 0;
    double remaining = -1, total = -1, phase = 0, gate = 0;
    double weights[6]{1, 0, 0, 0, 0, 0};
    uint64_t seed;
    bool layerMode = false, layerReady = false, layerStructuralChanged = true;
    PreparedLayer pendingLayer{};
    LayerState layer{};
#ifdef STILL_ENABLE_LEGACY_FIRE_DIAGNOSTICS
    sdt_fire::Bank *activeFire = nullptr;
    const sample_fire::Bank *activeSamples = nullptr;
#endif
    double layerFade = 0;
    double activePresentationGain = 1, targetPresentationGain = 1;

    explicit NoiseDSP(double sr, uint64_t seed) : fs(sr), seed(seed) {
        ch[0].init(fs, seed);
        ch[1].init(fs, seed ^ 0xd2b74407b1ce6e93ULL);
        cur.highpass = target.highpass = 20;
        cur.lowpass = target.lowpass = 18000;
    }
};

NoiseDSP *noise_create(double sr, uint64_t seed) {
    if (!std::isfinite(sr) || sr < 8000 || sr > 384000) return nullptr;
    try {
        return new NoiseDSP(sr, seed);
    } catch (const std::bad_alloc &) {
        return nullptr;
    }
}

void noise_destroy(NoiseDSP *d) {
    delete d;
}

static bool validParameters(const NoiseParameters &p) {
    return std::isfinite(p.volume) && p.volume >= 0 && p.volume <= 1 &&
        std::isfinite(p.color) && p.color >= 0 && p.color <= 2 &&
        std::isfinite(p.highpass) && p.highpass >= 0 && p.highpass <= 200000 &&
        std::isfinite(p.lowpass) && p.lowpass >= 0 && p.lowpass <= 200000 &&
        std::isfinite(p.warmth) && p.warmth >= -24 && p.warmth <= 24 &&
        std::isfinite(p.presence) && p.presence >= -24 && p.presence <= 24 &&
        std::isfinite(p.width) && p.width >= 0 && p.width <= 1 &&
        std::isfinite(p.motion) && p.motion >= 0 && p.motion <= 1 &&
        p.texture >= 0 && p.texture <= 5 &&
        std::isfinite(p.timerSeconds) && p.timerSeconds >= 0 && p.timerSeconds <= 28800 &&
        std::isfinite(p.timerStartRemaining) && p.timerStartRemaining >= -1 && p.timerStartRemaining <= 28800;
}

int noise_submit(NoiseDSP *d, NoiseParameters p) {
    if (!d) return 0;
#ifndef NDEBUG
    SubmitGuard guard(d->submitting);
#endif
    if (!validParameters(p)) return 0;
    auto w = d->write.load(std::memory_order_relaxed);
    if (w - d->read.load(std::memory_order_acquire) >= 64) return 0;
    if (!d->hasCalibration ||
        p.color != d->calibrated.color ||
        p.texture != d->calibrated.texture ||
        p.highpass != d->calibrated.highpass ||
        p.lowpass != d->calibrated.lowpass ||
        p.warmth != d->calibrated.warmth ||
        p.presence != d->calibrated.presence) {
        d->calibratedGain = normalization(d->fs, p);
        d->calibrated = p;
        d->hasCalibration = true;
    }
    QueuedParameters q{};
    q.parameters = p;
    q.gain = d->calibratedGain;
    q.isLayer = false;
    d->queue[w % 64] = q;
    d->write.store(w + 1, std::memory_order_release);
    return 1;
}

int noise_submit_layer(NoiseDSP *d, NoiseParameters p, NoiseLayer layer) {
    if (!d) return 0;
#ifndef NDEBUG
    SubmitGuard guard(d->submitting);
#endif
    if (!validLayer(layer) ||
        !std::isfinite(p.volume) || p.volume < 0 || p.volume > 1 ||
        !std::isfinite(p.timerSeconds) || p.timerSeconds < 0 || p.timerSeconds > 28800 ||
        !std::isfinite(p.timerStartRemaining) || p.timerStartRemaining < -1 || p.timerStartRemaining > 28800) {
        return 0;
    }
    auto w = d->write.load(std::memory_order_relaxed);
    if (w - d->read.load(std::memory_order_acquire) >= 64) return 0;

#ifdef STILL_ENABLE_LEGACY_FIRE_DIAGNOSTICS
    // Lazily allocate Fire-specific backends on the control thread only when requested.
    try {
        if ((layer.excitation == 3 || layer.excitation == 4) && !d->fireOwner) {
            d->fireOwner = std::make_unique<sdt_fire::Bank>(sdt_fire::internalRate);
        }
        if ((layer.excitation == 5 || layer.excitation == 6) && !d->samplesOwner) {
            d->samplesOwner = sample_fire::prepareBank(d->fs);
        }
    } catch (const std::bad_alloc &) {
        return 0;
    }
#endif

    // Legacy spectrum/stereo controls do not enter this renderer, even from a foreign caller.
    NoiseParameters controls{};
    controls.volume = p.volume;
    controls.playing = p.playing != 0;
    controls.highpass = 20;
    controls.lowpass = 18000;
    controls.timerSeconds = p.timerSeconds;
    controls.timerStartRemaining = p.timerStartRemaining;
    controls.timerRevision = p.timerRevision;

    if (!d->hasPreparedLayer || structuralLayerKey(layer) != structuralLayerKey(d->cachedLayer.config)) {
        d->cachedLayer.prepare(layer, d->fs);
        d->hasPreparedLayer = true;
    } else {
        d->cachedLayer.config.presentationDB = layer.presentationDB;
        d->cachedLayer.presentationGain = std::pow(10.0, layer.presentationDB / 20.0);
    }

    QueuedParameters q{};
    q.parameters = controls;
    q.gain = 0.03;
    q.isLayer = true;
    q.layer = d->cachedLayer;
#ifdef STILL_ENABLE_LEGACY_FIRE_DIAGNOSTICS
    q.fire = d->fireOwner.get();
    q.samples = d->samplesOwner.get();
#endif
    d->queue[w % 64] = q;
    d->write.store(w + 1, std::memory_order_release);
    return 1;
}

double noise_remaining(NoiseDSP *d) {
    if (!d) return -1;
    auto r = d->remain.load(std::memory_order_relaxed);
    return r == UINT32_MAX ? -1 : double(r) / 10.0;
}

int noise_finished(NoiseDSP *d) {
    if (!d) return 0;
    return d->finished.load(std::memory_order_relaxed) != 0;
}

uint32_t noise_timer_revision(NoiseDSP *d) {
    if (!d) return 0;
    return d->appliedTimerRevision.load(std::memory_order_acquire);
}

void noise_render(NoiseDSP *d, float *l, float *r, uint32_t frames) {
    if (!d) {
        if (l) std::fill_n(l, frames, 0.0f);
        if (r) std::fill_n(r, frames, 0.0f);
        return;
    }
    if (!l) {
        if (r) std::fill_n(r, frames, 0.0f);
        return;
    }
    auto rd = d->read.load(std::memory_order_relaxed);
    auto wr = d->write.load(std::memory_order_acquire);
    bool drainedLayer = false;
    while (rd != wr) {
        const auto &q = d->queue[rd % 64];
        d->target = q.parameters;
        d->targetGain = q.gain;
        d->layerMode = q.isLayer;
        if (q.isLayer) {
            d->pendingLayer = q.layer;
            drainedLayer = true;
#ifdef STILL_ENABLE_LEGACY_FIRE_DIAGNOSTICS
            if (q.fire) d->activeFire = q.fire;
            if (q.samples) d->activeSamples = q.samples;
#endif
        }
        rd++;
    }
    d->read.store(rd, std::memory_order_release);
    if (drainedLayer) {
        d->layerStructuralChanged = !d->layerReady ||
            structuralLayerKey(d->pendingLayer.config) != structuralLayerKey(d->layer.prepared.config);
    }

    auto &t = d->target;
    auto &c = d->cur;
    if (t.timerRevision != d->timerRevision) {
        d->timerRevision = t.timerRevision;
        d->remaining = d->total = t.timerSeconds > 0 ? t.timerSeconds : -1;
        if (t.timerStartRemaining >= 0 && d->total > 0) {
            d->remaining = std::min(d->total, t.timerStartRemaining);
        }
        d->finished.store(0, std::memory_order_relaxed);
    }

    const double smooth = 1.0 - std::exp(-1.0 / (d->fs * 0.08));
    const double fade = 1.0 - std::exp(-1.0 / (d->fs * 0.3));
    const double brownPole = std::exp(-2 * pi * 2.0 / d->fs);

    if (d->layerMode) {
        const double fadeStep = 1.0 / (d->fs * 0.12);
        bool structuralChanged = d->layerStructuralChanged;
        for (uint32_t i = 0; i < frames; i++) {
            c.volume += (std::clamp(t.volume, 0.0f, 1.0f) - c.volume) * smooth;
            bool playing = t.playing && !d->finished.load(std::memory_order_relaxed);
            d->gate = clean(d->gate + ((playing ? 1.0 : 0.0) - d->gate) * fade);

            double tf = 1.0;
            if (d->remaining >= 0) {
                if (playing) d->remaining = std::max(0.0, d->remaining - 1.0 / d->fs);
                tf = std::min(1.0, d->remaining / std::min(60.0, d->total * 0.5));
                tf = tf * tf * (3 - 2 * tf);
                if (d->remaining == 0) d->finished.store(1, std::memory_order_relaxed);
            }

            const double sampleTime = d->phase;
            d->phase += 1.0 / d->fs;

            if (!structuralChanged) {
                d->targetPresentationGain = d->pendingLayer.presentationGain;
                d->activePresentationGain += (d->targetPresentationGain - d->activePresentationGain) * smooth;
            }
            // Fade out before replacing filter/event state; timer and playback gate never reset.
            d->layerFade = std::clamp(d->layerFade + (structuralChanged ? -fadeStep : fadeStep), 0.0, 1.0);
            if (structuralChanged && d->layerFade == 0) {
                d->layer.init(d->pendingLayer, d->seed);
#ifdef STILL_ENABLE_LEGACY_FIRE_DIAGNOSTICS
                if (d->activeFire) d->activeFire->reset();
#endif
                d->activePresentationGain = d->targetPresentationGain = d->pendingLayer.presentationGain;
                d->layerReady = true;
                structuralChanged = false;
                d->layerStructuralChanged = false;
            }
            const double blend = d->layerFade * d->layerFade * (3 - 2 * d->layerFade);
#ifdef STILL_ENABLE_LEGACY_FIRE_DIAGNOSTICS
            const double sample = d->layer.run(d->fs, sampleTime, d->activeFire, d->activeSamples) *
                d->activePresentationGain * blend;
#else
            const double sample = d->layer.run(d->fs, sampleTime) *
                d->activePresentationGain * blend;
#endif

            d->normalizedGain += (d->targetGain - d->normalizedGain) * smooth;
            const float out = float(softLimit(sample * c.volume * d->normalizedGain * d->gate * tf));
            l[i] = out;
            if (r) r[i] = out;
        }
    } else {
        for (uint32_t i = 0; i < frames; i++) {
            c.volume += (std::clamp(t.volume, 0.0f, 1.0f) - c.volume) * smooth;
            c.color += (std::clamp(t.color, 0.0f, 2.0f) - c.color) * smooth;
            c.width += (std::clamp(t.width, 0.0f, 1.0f) - c.width) * smooth;
            c.motion += (t.motion - c.motion) * smooth;
            c.highpass += (t.highpass - c.highpass) * smooth;
            c.lowpass += (t.lowpass - c.lowpass) * smooth;
            c.warmth += (t.warmth - c.warmth) * smooth;
            c.presence += (t.presence - c.presence) * smooth;
            for (int k = 0; k < 6; k++) {
                d->weights[k] += ((t.texture == k ? 1.0 : 0.0) - d->weights[k]) * smooth;
            }

            bool playing = t.playing && !d->finished.load(std::memory_order_relaxed);
            d->gate = clean(d->gate + ((playing ? 1.0 : 0.0) - d->gate) * fade);

            double tf = 1.0;
            if (d->remaining >= 0) {
                if (playing) d->remaining = std::max(0.0, d->remaining - 1.0 / d->fs);
                tf = std::min(1.0, d->remaining / std::min(60.0, d->total * 0.5));
                tf = tf * tf * (3 - 2 * tf);
                if (d->remaining == 0) d->finished.store(1, std::memory_order_relaxed);
            }

            if ((d->tick++ & 63) == 0) {
                for (auto &h : d->ch) {
                    h.hp.set(1, c.highpass, 0, d->fs);
                    h.lp.set(0, c.lowpass, 0, d->fs);
                    h.warm.set(2, 180, c.warmth, d->fs);
                    h.pres.set(2, 2800, c.presence, d->fs);
                }
            }

            d->phase += 1.0 / d->fs;
            double v[2];
            for (int j = 0; j < 2; j++) {
                auto &h = d->ch[j];
                double white = uniform(h.rng);
                double pink = white;
                for (int k = 0; k < 16; k++) {
                    double y = pink - h.z[k] * h.pinkX[k] + h.p[k] * h.pinkY[k];
                    h.pinkX[k] = pink;
                    h.pinkY[k] = clean(y);
                    pink = y;
                }
                pink *= 0.28;
                h.brown = clean(brownPole * h.brown + white * 0.025);
                double brown = h.brown;
                double colored = c.color < 1 ? white * (1 - c.color) + pink * c.color : pink * (2 - c.color) + brown * (c.color - 1);
                double soft = h.soft.run(pink);
                double hum = h.hum.run(white) * 4.0;
                double wind = 0.58 + 0.25 * std::sin(2 * pi * d->phase / 13.0) + 0.12 * std::sin(2 * pi * d->phase / 7.3);
                double wave = std::pow(0.5 + 0.5 * std::sin(2 * pi * d->phase / 11.0), 2.0);
                double rain = white * (0.65 + 0.12 * std::sin(2 * pi * d->phase / 3.7));
                double fan = soft * 0.8 + hum * 0.3 * (0.9 + 0.1 * std::sin(2 * pi * d->phase * 0.8));
                double motor = hum * (0.65 + 0.25 * std::sin(2 * pi * d->phase * 23.0 + std::sin(d->phase * 0.2))) + soft * 0.3;
                double x = d->weights[0] * colored + d->weights[1] * fan + d->weights[2] * soft * wind * 2.0 +
                    d->weights[3] * pink * (0.15 + 0.85 * wave) + d->weights[4] * rain + d->weights[5] * motor;
                v[j] = h.pres.run(h.warm.run(h.lp.run(h.hp.run(x))));
            }

            double angle = c.width * pi * 0.25;
            double a = std::cos(angle);
            double b = std::sin(angle);
            double pan = r ? c.motion * 0.45 * std::sin(d->phase * 2 * pi / 24.0) : 0.0;
            d->normalizedGain += (d->targetGain - d->normalizedGain) * smooth;
            double gain = c.volume * d->normalizedGain * d->gate * tf;
            double outL = (a * v[0] + b * v[1]) * std::sqrt(1 - pan) * gain;
            double outR = (a * v[0] - b * v[1]) * std::sqrt(1 + pan) * gain;
            l[i] = float(softLimit(outL));
            if (r) r[i] = float(softLimit(outR));
        }
    }

    d->remain.store(d->remaining < 0 ? UINT32_MAX : uint32_t(d->remaining * 10.0), std::memory_order_relaxed);
    d->appliedTimerRevision.store(d->timerRevision, std::memory_order_release);
}

// Explicit 7.1 bed: L R C LFE Ls Rs Rls Rrs. No allocation or locks.
// Six distinct horizontal positions; the system owns headphone virtualization.
void noise_render_surround(
    NoiseDSP *d,
    float *l, float *r, float *c, float *lfe,
    float *ls, float *rs, float *lb, float *rb,
    uint32_t frames, int direction) {
    float *channels[8] = {l, r, c, lfe, ls, rs, lb, rb};
    if (!d || !l || !r || !c || !lfe || !ls || !rs || !lb || !rb) {
        for (float *ch : channels) {
            if (ch) std::fill_n(ch, frames, 0.0f);
        }
        return;
    }
    noise_render(d, l, nullptr, frames);
    const double base[6] = {-90, 90, 0, 180, -150, 150};
    // Pan only between neighboring speakers. A stationary rear source must
    // not leak into the side speaker and blur the side/rear comparison.
    const double angles[8] = {-150, -90, -30, 0, 30, 90, 150, 210};
    const int channelsByAngle[8] = {6, 4, 0, 2, 1, 5, 7, 6};
    auto gainsAt = [&](double time, double *gains) {
        double azimuth = base[std::clamp(direction, 0, 5)] +
            d->cur.motion * 17.0 * std::sin(time * 2 * pi / 60.0 + direction * pi / 3.0);
        while (azimuth < -150) azimuth += 360;
        while (azimuth >= 210) azimuth -= 360;
        std::fill(gains, gains + 8, 0.0);
        for (int k = 0; k < 7; k++) {
            if (azimuth >= angles[k] && azimuth < angles[k + 1]) {
                double blend = (azimuth - angles[k]) / (angles[k + 1] - angles[k]);
                gains[channelsByAngle[k]] = std::cos(blend * pi / 2.0);
                gains[channelsByAngle[k + 1]] = std::sin(blend * pi / 2.0);
                break;
            }
        }
    };
    double start[8], end[8];
    gainsAt(d->phase - frames / d->fs, start);
    gainsAt(d->phase, end);
    for (uint32_t i = 0; i < frames; i++) {
        float sample = l[i];
        double blend = double(i) / std::max(1u, frames);
        for (int k = 0; k < 8; k++) {
            channels[k][i] = float(sample * (start[k] + (end[k] - start[k]) * blend));
        }
    }
}

// Unified 3D scene. Ten labelled output channels, eight independent emitters.
// Front corners at ±30° and rear corners at ±150° remain 120° apart.
void noise_render_spatial(
    NoiseDSP *d,
    float *l, float *r, float *c, float *lfe,
    float *ls, float *rs, float *lb, float *rb,
    float *up, float *down,
    uint32_t frames, int direction) {
    float *channels[10] = {l, r, c, lfe, ls, rs, lb, rb, up, down};
    if (!d || !l || !r || !c || !lfe || !ls || !rs || !lb || !rb || !up || !down) {
        for (float *ch : channels) {
            if (ch) std::fill_n(ch, frames, 0.0f);
        }
        return;
    }
    noise_render(d, l, nullptr, frames);
    const double base[8] = {-30, 30, 0, 180, 0, 0, -150, 150};
    const double angles[8] = {-150, -90, -30, 0, 30, 90, 150, 210};
    const int indices[8] = {6, 4, 0, 2, 1, 5, 7, 6};
    direction = std::clamp(direction, 0, 7);
    auto gainsAt = [&](double time, double *gains) {
        std::fill(gains, gains + 10, 0.0);
        double wander = d->cur.motion * std::sin(time * 2 * pi / 60.0 + direction * pi / 3.0);
        if (direction == 4 || direction == 5) {
            // Keep moving height sources close to their pole; never fold them flat.
            double tilt = std::abs(wander) * 0.15;
            gains[direction == 4 ? 8 : 9] = std::cos(tilt * pi / 2.0);
            if (wander >= 0) {
                gains[2] = std::sin(tilt * pi / 2.0);
            } else {
                gains[6] = gains[7] = std::sin(tilt * pi / 2.0) / std::sqrt(2.0);
            }
            return;
        }
        double azimuth = base[direction] + 17.0 * wander;
        while (azimuth < -150) azimuth += 360;
        while (azimuth >= 210) azimuth -= 360;
        for (int k = 0; k < 7; k++) {
            if (azimuth >= angles[k] && azimuth < angles[k + 1]) {
                double blend = (azimuth - angles[k]) / (angles[k + 1] - angles[k]);
                gains[indices[k]] = std::cos(blend * pi / 2.0);
                gains[indices[k + 1]] = std::sin(blend * pi / 2.0);
                break;
            }
        }
    };
    double start[10], end[10];
    gainsAt(d->phase - frames / d->fs, start);
    gainsAt(d->phase, end);
    for (uint32_t i = 0; i < frames; i++) {
        float sample = l[i];
        double blend = double(i) / std::max(1u, frames);
        for (int k = 0; k < 10; k++) {
            channels[k][i] = float(sample * (start[k] + (end[k] - start[k]) * blend));
        }
    }
}

// ============================================================================
// Still v3 12-Emitter Production Scene Engine Bridge
// ============================================================================
#include "StillV3Worlds.h"

struct NoiseSceneEngine {
    still_v3::SceneEngineImpl impl;
    NoiseSceneEngine(double sampleRate, uint64_t seed) : impl(sampleRate, seed) {}
};

extern "C" {

NoiseSceneEngine *noise_scene_create(double sampleRate, uint64_t seed) {
    if (!std::isfinite(sampleRate) || sampleRate < 8000.0 || sampleRate > 384000.0) return nullptr;
    try {
        return new NoiseSceneEngine(sampleRate, seed);
    } catch (const std::bad_alloc &) {
        return nullptr;
    }
}

void noise_scene_destroy(NoiseSceneEngine *engine) {
    delete engine;
}

int noise_scene_submit(NoiseSceneEngine *engine, StillSceneControls controls) {
    if (!engine) return 0;
    return engine->impl.submit(controls);
}

void noise_scene_set_bypass(NoiseSceneEngine *engine, int32_t bypass) {
    if (!engine) return;
    engine->impl.custom_layer_bypass.store(bypass != 0 ? 1 : 0, std::memory_order_release);
}

int32_t noise_scene_get_bypass(NoiseSceneEngine *engine) {
    if (!engine) return 0;
    return engine->impl.custom_layer_bypass.load(std::memory_order_acquire);
}

void noise_scene_mark_paused(NoiseSceneEngine *engine) {
    if (!engine) return;
    engine->impl.mark_paused();
}

void noise_scene_layout(int32_t sceneId, double primary, double secondary, double tertiary, StillSceneLayout *outLayout) {
    if (!outLayout) return;
    still_v3::get_scene_layout(sceneId, primary, secondary, tertiary, *outLayout);
}

void noise_scene_render_channel(
    NoiseSceneEngine *engine,
    int32_t channelIndex,
    int64_t sampleTime,
    float *outBuffer,
    uint32_t frames) {
    if (!outBuffer || frames == 0) return;
    if (!engine) {
        std::fill_n(outBuffer, frames, 0.0f);
        return;
    }
    engine->impl.render_channel(channelIndex, sampleTime, outBuffer, frames);
}

double noise_scene_remaining(NoiseSceneEngine *engine) {
    if (!engine) return -1.0;
    auto r = engine->impl.remain_tenths.load(std::memory_order_relaxed);
    return r == UINT32_MAX ? -1.0 : double(r) / 10.0;
}

uint32_t noise_scene_timer_revision(NoiseSceneEngine *engine) {
    if (!engine) return 0;
    return engine->impl.applied_timer_rev.load(std::memory_order_acquire);
}

int noise_scene_finished(NoiseSceneEngine *engine) {
    if (!engine) return 0;
    return engine->impl.finished_flag.load(std::memory_order_relaxed) != 0 ? 1 : 0;
}

int32_t noise_scene_active_id(NoiseSceneEngine *engine) {
    if (!engine) return -1;
    return engine->impl.active_scene_id.load(std::memory_order_relaxed);
}

NoiseVisualTelemetry noise_scene_telemetry(NoiseSceneEngine *engine) {
    NoiseVisualTelemetry t{};
    if (!engine) return t;
    t.lowEnergy      = engine->impl.tel_low.load(std::memory_order_relaxed);
    t.midEnergy      = engine->impl.tel_mid.load(std::memory_order_relaxed);
    t.highEnergy     = engine->impl.tel_high.load(std::memory_order_relaxed);
    t.transientPulse = engine->impl.tel_pulse.load(std::memory_order_relaxed);
    t.envelopeDepth  = engine->impl.tel_env.load(std::memory_order_relaxed);
    return t;
}

} // extern "C"
