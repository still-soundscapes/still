#include "NoiseDSP.h"
#include <algorithm>
#include <cassert>
#include <cmath>
#include <complex>
#include <iostream>
#include <numeric>
#include <thread>
#include <vector>

static constexpr double pi = 3.141592653589793;
using C = std::complex<double>;

static void fft(std::vector<C> &a) {
    int n = int(a.size());
    for (int i = 1, j = 0; i < n; i++) {
        int bit = n >> 1;
        for (; j & bit; bit >>= 1) j ^= bit;
        j ^= bit;
        if (i < j) std::swap(a[i], a[j]);
    }
    for (int len = 2; len <= n; len <<= 1) {
        C wlen = std::polar(1.0, -2.0 * pi / len);
        for (int i = 0; i < n; i += len) {
            C w = 1.0;
            for (int j = 0; j < len / 2; j++) {
                C u = a[i + j], v = a[i + j + len / 2] * w;
                a[i + j] = u + v;
                a[i + j + len / 2] = u - v;
                w *= wlen;
            }
        }
    }
}

static double aWeighting(double f) {
    double f2 = f * f;
    return std::pow(10.0, 0.1) * 12194.0 * 12194.0 * f2 * f2 /
        ((f2 + 20.6 * 20.6) *
         std::sqrt((f2 + 107.7 * 107.7) * (f2 + 737.9 * 737.9)) *
         (f2 + 12194.0 * 12194.0));
}

static void v3SceneTests() {
    // 0. Null-pointer and invalid sample-rate guards.
    {
        assert(noise_scene_create(NAN, 1) == nullptr);
        assert(noise_scene_create(0.0, 1) == nullptr);
        assert(noise_scene_create(1e9, 1) == nullptr);
        assert(noise_scene_create(7999.0, 1) == nullptr);
        assert(noise_scene_create(384001.0, 1) == nullptr);
        noise_scene_destroy(nullptr);
        noise_scene_mark_paused(nullptr);
        noise_scene_layout(0, 0.5, 0.5, 0.5, nullptr);
        StillSceneControls c{};
        assert(noise_scene_submit(nullptr, c) == 0);
        std::vector<float> z(16, 1.0f);
        noise_scene_render_channel(nullptr, 0, 0, z.data(), 16);
        for (float x : z) assert(x == 0.0f);
        noise_scene_render_channel(nullptr, 0, 0, nullptr, 16);
        assert(noise_scene_remaining(nullptr) == -1.0);
        assert(noise_scene_timer_revision(nullptr) == 0);
        assert(noise_scene_finished(nullptr) == 0);
        assert(noise_scene_active_id(nullptr) == -1);
        auto tel = noise_scene_telemetry(nullptr);
        assert(tel.lowEnergy == 0.0f && tel.midEnergy == 0.0f && tel.highEnergy == 0.0f &&
               tel.transientPulse == 0.0f && tel.envelopeDepth == 0.0f);
    }
    std::cout << "PASS v3SceneTests null-pointer and invalid sample-rate guards\n";

    // 1. Direct coverage of all 8 v3 worlds at 44.1 / 48 / 96 kHz across slider extremes.
    for (double sr : {44100., 48000., 96000.}) {
        auto *eng = noise_scene_create(sr, 2026);
        assert(eng != nullptr);
        // Invalid submissions must be rejected without poisoning state or queue.
        StillSceneControls bad{};
        bad.sceneId = -1; assert(!noise_scene_submit(eng, bad));
        bad.sceneId = STILL_SCENE_COUNT; assert(!noise_scene_submit(eng, bad));
        bad.sceneId = 0; bad.volume = -0.1f; assert(!noise_scene_submit(eng, bad));
        bad.volume = 1.5f; assert(!noise_scene_submit(eng, bad));
        bad.volume = NAN; assert(!noise_scene_submit(eng, bad));
        bad.volume = 0.7f; bad.primary = NAN; assert(!noise_scene_submit(eng, bad));
        bad.primary = 0.5; bad.timerSeconds = -1; assert(!noise_scene_submit(eng, bad));
        bad.timerSeconds = 99999; assert(!noise_scene_submit(eng, bad));
        bad.timerSeconds = 0; bad.timerStartRemaining = NAN; assert(!noise_scene_submit(eng, bad));

        std::vector<float> buf(1024);
        uint32_t rev = 1;
        for (int32_t s = 0; s < STILL_SCENE_COUNT; ++s) {
            for (double v : {0.0, 0.5, 1.0}) {
                StillSceneControls c{};
                c.sceneId = s; c.volume = 0.7f;
                c.primary = v; c.secondary = v; c.tertiary = v;
                c.playing = 1; c.timerSeconds = 0; c.timerStartRemaining = -1; c.timerRevision = rev++;
                assert(noise_scene_submit(eng, c));
                double energy = 0.0;
                for (int blk = 0; blk < 12; ++blk) {
                    for (int32_t ch = 0; ch < STILL_SCENE_EMITTERS; ++ch) {
                        noise_scene_render_channel(eng, ch, int64_t(blk * 1024), buf.data(), 1024);
                        for (float x : buf) {
                            assert(std::isfinite(x) && std::abs(x) <= 1.85f);
                            energy += double(x) * double(x);
                        }
                    }
                }
                assert(energy > 1e-4);
            }
        }
        noise_scene_destroy(eng);
    }
    std::cout << "PASS v3SceneTests all 8 worlds at 44.1/48/96 kHz and invalid submission rejection\n";

    // 1b. Bit-identical determinism & block-size invariance (4096 vs 256) across all 8 scenes and 3 rates.
    for (double sr : {44100., 48000., 96000.}) {
        std::vector<float> a(4096), b(4096);
        for (int32_t s = 0; s < STILL_SCENE_COUNT; ++s) {
            auto *x = noise_scene_create(sr, 42);
            auto *y = noise_scene_create(sr, 42);
            StillSceneControls c{};
            c.sceneId = s; c.volume = 0.7f;
            c.primary = 0.5; c.secondary = 0.5; c.tertiary = 0.5;
            c.playing = 1; c.timerSeconds = 0; c.timerStartRemaining = -1; c.timerRevision = 1;
            assert(noise_scene_submit(x, c));
            assert(noise_scene_submit(y, c));
            for (int blk = 0; blk < 4; ++blk) {
                for (int32_t ch = 0; ch < STILL_SCENE_EMITTERS; ++ch) {
                    noise_scene_render_channel(x, ch, 0, a.data(), 4096);
                    for (uint32_t off = 0; off < 4096; off += 256) {
                        noise_scene_render_channel(y, ch, 0, b.data() + off, 256);
                    }
                    assert(a == b && "v3 engine must be bit-identical across 4096 vs 256 frame pulls");
                }
            }
            noise_scene_destroy(x);
            noise_scene_destroy(y);
        }
    }
    std::cout << "PASS v3SceneTests determinism and block-size invariance (4096 vs 256) across 8 worlds & 3 rates\n";

    // 1c. SPSC queue overflow (64 slots) and post-render drain recovery.
    {
        auto *eng = noise_scene_create(48000.0, 123);
        StillSceneControls c{};
        c.sceneId = STILL_SCENE_VEIL; c.volume = 0.7f;
        c.primary = 0.5; c.secondary = 0.5; c.tertiary = 0.5;
        c.playing = 1; c.timerSeconds = 0; c.timerStartRemaining = -1; c.timerRevision = 1;
        for (int i = 0; i < 64; ++i) {
            assert(noise_scene_submit(eng, c) == 1);
        }
        assert(noise_scene_submit(eng, c) == 0 && "65th submission must fail when queue is full");
        std::vector<float> buf(256);
        noise_scene_render_channel(eng, 0, 0, buf.data(), 256);
        assert(noise_scene_submit(eng, c) == 1 && "Queue must accept submissions after render drain");
        noise_scene_destroy(eng);
    }
    std::cout << "PASS v3SceneTests SPSC queue overflow (64 slots) and drain recovery\n";

    // 1d. VeilV3 spectral slope & Shade sweep (Brown <-> Pink <-> White) at 44.1 / 48 / 96 kHz.
    {
        constexpr int N = 65536;
        constexpr int CHUNK = 4096;
        constexpr int blocks = 8;
        std::vector<float> chBuf(CHUNK), mix(N);
        std::vector<C> bins(N);
        std::vector<double> power(N / 2);
        std::vector<double> shadeSlopes[3];
        for (double sr : {44100., 48000., 96000.}) {
            double slopes[3]{};
            for (int shade = 0; shade < 3; ++shade) {
                auto *eng = noise_scene_create(sr, 2026);
                StillSceneControls c{};
                c.sceneId = STILL_SCENE_VEIL; c.volume = 0.7f;
                c.primary = shade * 0.5; c.secondary = 0.0; c.tertiary = 0.5;
                c.playing = 1; c.timerSeconds = 0; c.timerStartRemaining = -1; c.timerRevision = 1;
                assert(noise_scene_submit(eng, c));
                // Settle startup gate using synchronized 4,096-frame pulls across all 12 channels.
                for (int b = 0; b < 2; ++b) {
                    for (int off = 0; off < N; off += CHUNK) {
                        for (int32_t ch = 0; ch < STILL_SCENE_EMITTERS; ++ch) {
                            noise_scene_render_channel(eng, ch, 0, chBuf.data(), CHUNK);
                        }
                    }
                }
                std::fill(power.begin(), power.end(), 0.0);
                for (int b = 0; b < blocks; ++b) {
                    std::fill(mix.begin(), mix.end(), 0.0f);
                    for (int off = 0; off < N; off += CHUNK) {
                        for (int32_t ch = 0; ch < STILL_SCENE_EMITTERS; ++ch) {
                            noise_scene_render_channel(eng, ch, 0, chBuf.data(), CHUNK);
                            for (int i = 0; i < CHUNK; ++i) mix[off + i] += chBuf[i];
                        }
                    }
                    for (int i = 0; i < N; ++i) {
                        bins[i] = double(mix[i]) * (0.5 - 0.5 * std::cos(2.0 * pi * i / (N - 1)));
                    }
                    fft(bins);
                    for (int k = 1; k < N / 2; ++k) power[k] += std::norm(bins[k]);
                }
                std::vector<double> xs, ys;
                for (double f : {100., 200., 400., 800., 1600., 3200.}) {
                    double e = 0.0; int cnt = 0;
                    for (int k = 1; k < N / 2; ++k) {
                        double hz = k * sr / N;
                        if (hz >= f / std::sqrt(2.0) && hz < f * std::sqrt(2.0)) {
                            e += power[k];
                            ++cnt;
                        }
                    }
                    xs.push_back(std::log2(f));
                    ys.push_back(10.0 * std::log10(e / std::max(1, cnt)));
                }
                double mx = 0.0, my = 0.0;
                for (size_t i = 0; i < xs.size(); ++i) { mx += xs[i]; my += ys[i]; }
                mx /= double(xs.size()); my /= double(ys.size());
                double num = 0.0, den = 0.0;
                for (size_t i = 0; i < xs.size(); ++i) {
                    num += (xs[i] - mx) * (ys[i] - my);
                    den += (xs[i] - mx) * (xs[i] - mx);
                }
                slopes[shade] = num / den;
                shadeSlopes[shade].push_back(slopes[shade]);
                std::cout << "VeilV3 rate=" << sr << " shade=" << (shade * 0.5)
                          << " slope=" << slopes[shade] << " dB/oct\n";
                noise_scene_destroy(eng);
            }
            assert(slopes[0] < slopes[1] - 1.5 && "Brown must slope steeper down than Pink");
            assert(slopes[1] < slopes[2] - 1.5 && "Pink must slope steeper down than White");
            assert(slopes[0] < -4.0 && slopes[0] > -9.5 && "Brown slope out of expected range");
            assert(slopes[2] > -2.5 && slopes[2] < 2.5 && "White slope out of expected range");
        }
        for (int shade = 0; shade < 3; ++shade) {
            auto lo = *std::min_element(shadeSlopes[shade].begin(), shadeSlopes[shade].end());
            auto hi = *std::max_element(shadeSlopes[shade].begin(), shadeSlopes[shade].end());
            assert(hi - lo <= 1.0 && "VeilV3 spectral slope must stay consistent across 44.1/48/96 kHz");
        }
        std::cout << "PASS v3SceneTests VeilV3 spectral slope and Shade sweep across 44.1/48/96 kHz\n";
    }

    // 1e. Cross-world A-weighted RMS balance and sample-rate invariance across all 8 worlds.
    {
        constexpr int N = 32768;
        constexpr int CHUNK = 4096;
        std::vector<float> chBuf(CHUNK), mix(N);
        std::vector<C> bins(N);
        std::vector<double> perWorldRates[STILL_SCENE_COUNT];
        for (double sr : {44100., 48000., 96000.}) {
            // Equalize wall-clock averaging window (~8 s) across rates so gust/swell worlds match.
            const int settle = (sr > 60000.0) ? 6 : 3;
            const int blocks = (sr > 60000.0) ? 24 : 12;
            double minDB = 1e9, maxDB = -1e9;
            for (int32_t s = 0; s < STILL_SCENE_COUNT; ++s) {
                auto *eng = noise_scene_create(sr, 987);
                StillSceneControls c{};
                c.sceneId = s; c.volume = 0.7f;
                c.primary = 0.5; c.secondary = 0.5; c.tertiary = 0.5;
                c.playing = 1; c.timerSeconds = 0; c.timerStartRemaining = -1; c.timerRevision = 1;
                assert(noise_scene_submit(eng, c));
                for (int b = 0; b < settle; ++b) {
                    for (int off = 0; off < N; off += CHUNK) {
                        for (int32_t ch = 0; ch < STILL_SCENE_EMITTERS; ++ch) {
                            noise_scene_render_channel(eng, ch, 0, chBuf.data(), CHUNK);
                        }
                    }
                }
                double weighted = 0.0;
                double peak = 0.0;
                for (int b = 0; b < blocks; ++b) {
                    std::fill(mix.begin(), mix.end(), 0.0f);
                    for (int off = 0; off < N; off += CHUNK) {
                        for (int32_t ch = 0; ch < STILL_SCENE_EMITTERS; ++ch) {
                            noise_scene_render_channel(eng, ch, 0, chBuf.data(), CHUNK);
                            for (int i = 0; i < CHUNK; ++i) {
                                assert(std::isfinite(chBuf[i]));
                                peak = std::max(peak, double(std::abs(chBuf[i])));
                                mix[off + i] += chBuf[i];
                            }
                        }
                    }
                    for (int i = 0; i < N; ++i) {
                        bins[i] = double(mix[i]) * (0.5 - 0.5 * std::cos(2.0 * pi * i / (N - 1)));
                    }
                    fft(bins);
                    for (int k = 1; k < N / 2; ++k) {
                        double f = k * sr / N;
                        double w = aWeighting(f);
                        weighted += std::norm(bins[k]) * w * w * 2.0 / (double(N) * double(N) * 0.375) / blocks;
                    }
                }
                double db = 10.0 * std::log10(std::max(weighted, 1e-20));
                // Compensate for StillV3Worlds.h's fixed-per-sample-variance white-noise PSD scaling
                // (-3.01 dB per sample-rate doubling) when checking cross-rate consistency.
                double normDB = db + 10.0 * std::log10(sr / 48000.0);
                perWorldRates[s].push_back(normDB);
                minDB = std::min(minDB, db);
                maxDB = std::max(maxDB, db);
                assert(db > -40.0 && db < -5.0 && "World A-weighted level out of bounds");
                assert(peak > 0.0 && peak <= 1.85);
                std::cout << "World " << s << " rate=" << sr << " A-weighted_dBFS=" << db
                          << " norm48=" << normDB << " ch_peak=" << peak << "\n";
                noise_scene_destroy(eng);
            }
            std::cout << "Rate " << sr << " cross-world A-weighted spread=" << (maxDB - minDB) << " dB\n";
            // Raw 12-channel sum before AVAudioEnvironmentNode distance attenuation & broadband mix;
            // low-frequency worlds (Undertow/Train/Steam/Drift) naturally score lower under A-weighting.
            assert(maxDB - minDB < 20.0 && "Cross-world A-weighted spread too wide");
        }
        for (int32_t s = 0; s < STILL_SCENE_COUNT; ++s) {
            auto lo = *std::min_element(perWorldRates[s].begin(), perWorldRates[s].end());
            auto hi = *std::max_element(perWorldRates[s].begin(), perWorldRates[s].end());
            // Allows modest gusty-scene variance (e.g., Canopy/Undertow) over the ~8 s window.
            assert(hi - lo <= 3.5 && "World PSD-normalized A-weighted level drifted too far across 44.1/48/96 kHz");
        }
        std::cout << "PASS v3SceneTests cross-world A-weighted balance and PSD-normalized sample-rate invariance\n";
    }

    // 2. P0 regression: callbacks > 4096 frames must advance synthesis and sleep timer by EXACTLY 1x,
    // including ring-buffer overrun sizes (32769, 65536) without drifting emitters or timer.
    for (uint32_t blockSize : {4096u, 4097u, 8192u, 16384u, 32768u, 32769u, 65536u}) {
        const double sr = 48000.0;
        auto *eng = noise_scene_create(sr, 77);
        StillSceneControls c{};
        c.sceneId = STILL_SCENE_VEIL; c.volume = 0.7f;
        c.primary = 0.5; c.secondary = 0.5; c.tertiary = 0.5;
        c.playing = 1; c.timerSeconds = 60.0; c.timerStartRemaining = -1.0; c.timerRevision = 1;
        assert(noise_scene_submit(eng, c));

        std::vector<float> buf(blockSize);
        const bool expectOverrun = blockSize > 32768u;
        const int callbacks = expectOverrun ? 4 : 10;
        for (int blk = 0; blk < callbacks; ++blk) {
            if (expectOverrun) {
                const uint32_t prefix = blockSize - 32768u;
                for (int32_t ch = 0; ch < STILL_SCENE_EMITTERS; ++ch) {
                    noise_scene_render_channel(eng, ch, 0, buf.data(), blockSize);
                    for (float x : buf) assert(std::isfinite(x));
                    if (ch == 0) {
                        double chEnergy = 0.0;
                        for (float x : buf) chEnergy += double(x) * double(x);
                        assert(chEnergy > 1e-5);
                    } else {
                        for (uint32_t i = 0; i < prefix; ++i) {
                            assert(buf[i] == 0.0f && "Overrun prefix must be zero-filled");
                        }
                        double suffixEnergy = 0.0;
                        for (uint32_t i = prefix; i < blockSize; ++i) suffixEnergy += double(buf[i]) * double(buf[i]);
                        assert(suffixEnergy > 1e-5);
                    }
                }
            } else {
                // Deliberately pull channels in reverse order AND repeat sampleTime = 0 to prove
                // ring-buffer cursors ignore stale/invalid CoreAudio timestamps and arbitrary pull orders.
                for (int32_t ch = STILL_SCENE_EMITTERS - 1; ch >= 0; --ch) {
                    noise_scene_render_channel(eng, ch, 0, buf.data(), blockSize);
                    double chEnergy = 0.0;
                    for (float x : buf) { assert(std::isfinite(x)); chEnergy += double(x) * double(x); }
                    assert(chEnergy > 1e-5);
                }
            }
        }
        const double elapsed = double(callbacks) * double(blockSize) / sr;
        const double expectedRem = 60.0 - elapsed;
        const double actualRem = noise_scene_remaining(eng);
        assert(std::abs(actualRem - expectedRem) < 0.25 && "Large callback must advance timer exactly 1x");
        if (expectOverrun) {
            std::vector<float> follow(1024);
            for (int32_t ch = STILL_SCENE_EMITTERS - 1; ch >= 0; --ch) {
                noise_scene_render_channel(eng, ch, 0, follow.data(), 1024);
                double followEnergy = 0.0;
                for (float x : follow) { assert(std::isfinite(x)); followEnergy += double(x) * double(x); }
                assert(followEnergy > 1e-5 && "Follow-up pull after overrun must stay synchronized");
            }
        }
        assert(noise_scene_timer_revision(eng) == 1);
        assert(noise_scene_finished(eng) == 0);
        noise_scene_destroy(eng);
    }
    std::cout << "PASS v3SceneTests large callbacks (4096..65536 incl. overrun) advance timer 1x with repeated sampleTime=0\n";

    // 2b. Concurrent render_channel contention test (TSan + missed_frames reconciliation).
    {
        const double sr = 48000.0;
        auto *eng = noise_scene_create(sr, 55);
        StillSceneControls c{};
        c.sceneId = STILL_SCENE_VEIL; c.volume = 0.7f;
        c.primary = 0.5; c.secondary = 0.5; c.tertiary = 0.5;
        c.playing = 1; c.timerSeconds = 60.0; c.timerStartRemaining = -1.0; c.timerRevision = 1;
        assert(noise_scene_submit(eng, c));

        std::thread t0([&]() {
            std::vector<float> b(1024);
            for (int i = 0; i < 200; ++i) {
                noise_scene_render_channel(eng, 0, 0, b.data(), 1024);
                for (float x : b) assert(std::isfinite(x));
            }
        });
        std::thread t1([&]() {
            std::vector<float> b(1024);
            for (int i = 0; i < 200; ++i) {
                noise_scene_render_channel(eng, 1, 0, b.data(), 1024);
                for (float x : b) assert(std::isfinite(x));
            }
        });
        t0.join();
        t1.join();

        std::vector<float> buf(1024);
        for (int blk = 0; blk < 4; ++blk) {
            for (int32_t ch = 0; ch < STILL_SCENE_EMITTERS; ++ch) {
                noise_scene_render_channel(eng, ch, 0, buf.data(), 1024);
                double energy = 0.0;
                for (float x : buf) { assert(std::isfinite(x)); energy += double(x) * double(x); }
                if (blk >= 1 || ch < 2) {
                    assert(energy > 1e-5);
                }
            }
        }
        const double rem = noise_scene_remaining(eng);
        assert(rem > 50.0 && rem <= 60.0);
        noise_scene_destroy(eng);
    }
    std::cout << "PASS v3SceneTests concurrent render_channel contention and reconciliation\n";

    // 3. Direct A->B->A reversal continuity, A->B->C deferred transition, and paused scene snap.
    {
        const double sr = 48000.0;
        auto *eng = noise_scene_create(sr, 33);
        std::vector<float> buf(1024), ch0(1024);
        StillSceneControls c{};
        c.volume = 0.7f; c.primary = 0.5; c.secondary = 0.5; c.tertiary = 0.5;
        c.playing = 1; c.timerSeconds = 0; c.timerStartRemaining = -1; c.timerRevision = 1;
        auto renderAll = [&](int blocks) {
            for (int b = 0; b < blocks; ++b) {
                for (int32_t ch = 0; ch < STILL_SCENE_EMITTERS; ++ch) {
                    float *dst = (ch == 0) ? ch0.data() : buf.data();
                    noise_scene_render_channel(eng, ch, 0, dst, 1024);
                    double e = 0.0;
                    for (uint32_t i = 0; i < 1024; ++i) {
                        assert(std::isfinite(dst[i]) && std::abs(dst[i]) <= 1.85f);
                        e += double(dst[i]) * double(dst[i]);
                    }
                    if (ch == 0 && b >= 0) assert(e > 1e-5);
                }
            }
        };
        // Direct Veil -> Cabin -> Veil reversal within first 180 ms.
        c.sceneId = STILL_SCENE_VEIL; assert(noise_scene_submit(eng, c)); renderAll(8);
        c.sceneId = STILL_SCENE_CABIN; assert(noise_scene_submit(eng, c)); renderAll(2);
        const float lastBeforeRev = ch0.back();
        c.sceneId = STILL_SCENE_VEIL; assert(noise_scene_submit(eng, c)); renderAll(1);
        const float firstAfterRev = ch0.front();
        assert(std::abs(firstAfterRev - lastBeforeRev) <= 0.35f && "A->B->A reversal must stay continuous");
        renderAll(12);
        assert(noise_scene_active_id(eng) == STILL_SCENE_VEIL && "A->B->A reversal must settle back on Veil");

        // Deferred Veil -> Cabin -> Rain transition.
        c.sceneId = STILL_SCENE_CABIN; assert(noise_scene_submit(eng, c)); renderAll(2);
        c.sceneId = STILL_SCENE_RAIN; assert(noise_scene_submit(eng, c)); renderAll(1);
        assert(noise_scene_active_id(eng) == STILL_SCENE_CABIN && "Rain must defer until active Cabin crossfade completes");
        renderAll(24);
        assert(noise_scene_active_id(eng) == STILL_SCENE_RAIN && "Deferred transition must arrive on Rain");
        noise_scene_destroy(eng);

        // Exact ring-boundary lag (32,768 frames behind, then +1,024 -> behind == rem == 1,024).
        auto *bnd = noise_scene_create(sr, 88);
        c.sceneId = STILL_SCENE_VEIL; c.playing = 1; assert(noise_scene_submit(bnd, c));
        for (int b = 0; b < 32; ++b) noise_scene_render_channel(bnd, 0, 0, buf.data(), 1024);
        noise_scene_render_channel(bnd, 0, 0, buf.data(), 1024);
        noise_scene_render_channel(bnd, 1, 0, buf.data(), 1024);
        for (float x : buf) assert(x == 0.0f && "Overwritten boundary callback must emit zeros");
        noise_scene_render_channel(bnd, 0, 0, ch0.data(), 1024);
        noise_scene_render_channel(bnd, 1, 0, buf.data(), 1024);
        double bndEnergy = 0.0;
        for (float x : buf) { assert(std::isfinite(x)); bndEnergy += double(x) * double(x); }
        assert(bndEnergy > 1e-5 && "Channel 1 must recover immediately after exact ring-boundary lag");
        noise_scene_destroy(bnd);

        // Natural 2.56 s pause silence threshold alignment.
        auto *nat = noise_scene_create(sr, 44);
        c.sceneId = STILL_SCENE_VEIL; c.playing = 1; assert(noise_scene_submit(nat, c));
        for (int b = 0; b < 40; ++b) {
            for (int32_t ch = 0; ch < STILL_SCENE_EMITTERS; ++ch) noise_scene_render_channel(nat, ch, 0, buf.data(), 1024);
        }
        c.playing = 0; assert(noise_scene_submit(nat, c));
        for (int b = 0; b < 120; ++b) {
            for (int32_t ch = 0; ch < STILL_SCENE_EMITTERS; ++ch) noise_scene_render_channel(nat, ch, 0, buf.data(), 1024);
        }
        for (int32_t ch = 0; ch < STILL_SCENE_EMITTERS; ++ch) {
            noise_scene_render_channel(nat, ch, 0, buf.data(), 1024);
            for (float x : buf) assert(x == 0.0f && "Natural 2.56 s pause must reach exact zero");
        }
        noise_scene_destroy(nat);

        // Immediate pause + mark_paused with lagging emitter must discard cached pre-pause audio and snap scene.
        auto *imm = noise_scene_create(sr, 66);
        c.sceneId = STILL_SCENE_VEIL; c.playing = 1; assert(noise_scene_submit(imm, c));
        for (int b = 0; b < 40; ++b) {
            for (int32_t ch = 0; ch < STILL_SCENE_EMITTERS; ++ch) noise_scene_render_channel(imm, ch, 0, buf.data(), 1024);
        }
        noise_scene_render_channel(imm, 0, 0, ch0.data(), 1024);
        noise_scene_mark_paused(imm);
        c.sceneId = STILL_SCENE_TRAIN; c.playing = 1; assert(noise_scene_submit(imm, c));
        noise_scene_render_channel(imm, 1, 0, buf.data(), 1024);
        assert(std::abs(buf[0]) < 0.02f && "Lagging emitter after mark_paused must not replay pre-pause Veil");
        assert(noise_scene_active_id(imm) == STILL_SCENE_TRAIN && "mark_paused must snap directly to Train");
        double resumeEnergy = 0.0;
        for (int b = 0; b < 6; ++b) {
            for (int32_t ch = 0; ch < STILL_SCENE_EMITTERS; ++ch) {
                float *dst = (ch == 1) ? ch0.data() : buf.data();
                noise_scene_render_channel(imm, ch, 0, dst, 1024);
            }
            for (float x : ch0) resumeEnergy += double(x) * double(x);
        }
        assert(resumeEnergy > 1e-4 && "Resume after mark_paused must ramp Train audio back up");
        noise_scene_destroy(imm);
    }
    std::cout << "PASS v3SceneTests A->B->A reversal, A->B->C deferral, boundary lag, and paused scene snap\n";

    // 4. Timer expiry silence and paused telemetry zeroing.
    {
        const double sr = 48000.0;
        auto *eng = noise_scene_create(sr, 99);
        StillSceneControls c{};
        c.sceneId = STILL_SCENE_STEAM; c.volume = 0.7f;
        c.primary = 0.5; c.secondary = 0.5; c.tertiary = 0.5;
        c.playing = 1; c.timerSeconds = 0.25; c.timerStartRemaining = -1; c.timerRevision = 7;
        assert(noise_scene_submit(eng, c));
        std::vector<float> buf(4096);
        for (int b = 0; b < 6; ++b) {
            for (int32_t ch = 0; ch < STILL_SCENE_EMITTERS; ++ch) {
                noise_scene_render_channel(eng, ch, 0, buf.data(), 4096);
            }
        }
        assert(noise_scene_finished(eng) == 1);
        assert(noise_scene_remaining(eng) == 0.0);
        for (int b = 0; b < 80; ++b) {
            for (int32_t ch = 0; ch < STILL_SCENE_EMITTERS; ++ch) {
                noise_scene_render_channel(eng, ch, 0, buf.data(), 4096);
            }
        }
        for (float x : buf) assert(x == 0.0f);
        auto tel = noise_scene_telemetry(eng);
        assert(tel.lowEnergy == 0.0f && tel.midEnergy == 0.0f && tel.highEnergy == 0.0f &&
               tel.transientPulse == 0.0f && tel.envelopeDepth == 0.0f);
        noise_scene_destroy(eng);
    }
    std::cout << "PASS v3SceneTests timer expiry silence and paused telemetry zeroing\n";
}

int main() {
    v3SceneTests();
    uint64_t state[4] = {1, 2, 3, 4};
    uint64_t expected[] = {
        0x2800001ULL, 0x3800067ULL, 0xcc00003800067ULL, 0xcc201994400b2ULL,
        0x8012a2019ac433cdULL, 0x8a69978acdee33baULL, 0xc271134733154abdULL, 0xac2ba09179169e97ULL
    };
    for (auto n : expected) assert(noise_rng_next(state) == n);
    uint64_t seeded[4];
    noise_seed(seeded, 0);
    assert(seeded[0] == 0xe220a8397b1dcdafULL);
    assert(seeded[1] == 0x6e789e6aa1b965f4ULL);
    assert(seeded[2] == 0x06c45d188009454fULL);
    assert(seeded[3] == 0xf88bb8a8724c81ecULL);
    uint64_t seedOutputs[] = {
        0x53175d61490b23dfULL, 0x61da6f3dc380d507ULL, 0x5c0fdf91ec9a7bfcULL, 0x02eebf8c3bbe5e1aULL,
        0x7eca04ebaf4a5eeaULL, 0x0543c37757f08d9aULL, 0xdb7490c75ab5026eULL, 0xd87343e6464bc959ULL
    };
    for (auto n : seedOutputs) assert(noise_rng_next(seeded) == n);
    std::cout << "PASS PRNG fixed-state vectors and SplitMix64 seed=0 vectors\n";
}
