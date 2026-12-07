#ifndef NOISE_DSP_H
#define NOISE_DSP_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct NoiseDSP NoiseDSP;

typedef struct {
    float volume, color, highpass, lowpass, warmth, presence, width, motion;
    int texture, playing;
    double timerSeconds, timerStartRemaining;
    uint32_t timerRevision;
} NoiseParameters;

// Compiled procedural layer; all values validated before entering the SPSC queue.
// excitation:
//   0 = continuous noise
//   1 = enveloped noise/tonal events
//   2 = coherent tone
//   3 = SDT micro-fracture clusters (diagnostics)
//   4 = larger SDT fractures with experimental pressure transient (diagnostics)
//   5 = recorded mono snaps/crackles (diagnostics)
//   6 = recorded mono deeper pops (diagnostics)
// regularity: 0 = exponential intervals, 1 = periodic; intermediate values blend them.
// period = 0 disables the shared variable-arrival driver. Delay binds foam to its crest.
// loudnessMode: 0 = unweighted unit RMS (default), 1 = A-weighted perceptual loudness.
// spectralDriftRate / spectralDriftOctaves: optional Poisson-timed random filter wander
// for non-repeating spectral evolution (0 = disabled).
typedef struct {
    int excitation;
    double exponent, lowHz, highHz, eventRate, regularity, attack, decay, variation, toneHz;
    double period, jitter, rise, fall, delay, floor, brightness;
    // Fixed presentation trim [-60, 24] dB, smoothed live when structural fields are unchanged.
    double presentationDB;
    uint64_t driverSeed;
    int loudnessMode;
    double spectralDriftRate;
    double spectralDriftOctaves;
} NoiseLayer;

// Threading contract (per NoiseDSP instance):
// - Single-producer / single-consumer (SPSC): all noise_submit and noise_submit_layer
//   calls for a given instance must be serialized on a single producer thread (or
//   externally synchronized), because they mutate unsynchronized control-side caches
//   and the SPSC write index.
// - All noise_render* calls for a given instance must run on a single consumer thread.
// - Stop all rendering and submissions before calling noise_destroy.
int noise_submit_layer(NoiseDSP *dsp, NoiseParameters params, NoiseLayer layer);
NoiseDSP *noise_create(double sampleRate, uint64_t seed);
void noise_destroy(NoiseDSP *dsp);
int noise_submit(NoiseDSP *dsp, NoiseParameters params);
void noise_render(NoiseDSP *dsp, float *left, float *right, uint32_t frames);
void noise_render_surround(
    NoiseDSP *dsp,
    float *l, float *r, float *c, float *lfe,
    float *ls, float *rs, float *lb, float *rb,
    uint32_t frames, int direction);
void noise_render_spatial(
    NoiseDSP *dsp,
    float *l, float *r, float *c, float *lfe,
    float *ls, float *rs, float *lb, float *rb,
    float *up, float *down,
    uint32_t frames, int direction);
double noise_remaining(NoiseDSP *dsp);
// Stop rendering before pairing revision with remaining time for a rebuild snapshot.
uint32_t noise_timer_revision(NoiseDSP *dsp);
int noise_finished(NoiseDSP *dsp);
uint64_t noise_rng_next(uint64_t state[4]);
void noise_seed(uint64_t state[4], uint64_t seed);

#ifdef __cplusplus
}
#endif

#endif
