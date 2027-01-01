#ifndef NOISE_DSP_H
#define NOISE_DSP_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

uint64_t noise_rng_next(uint64_t state[4]);
void noise_seed(uint64_t state[4], uint64_t seed);

// ============================================================================
// Still v3 12-Emitter Production Spatial Scene Engine (8 Signed-Off Worlds)
// ============================================================================

#define STILL_SCENE_EMITTERS 12

typedef enum {
    STILL_SCENE_VEIL = 0,
    STILL_SCENE_CABIN = 1,
    STILL_SCENE_CANOPY = 2,
    STILL_SCENE_UNDERTOW = 3,
    STILL_SCENE_RAIN = 4,
    STILL_SCENE_STEAM = 5,
    STILL_SCENE_DRIFT = 6,
    STILL_SCENE_TRAIN = 7,
    STILL_SCENE_COUNT = 8
} StillSceneID;

typedef enum {
    STILL_MOTION_STATIC = 0,
    STILL_MOTION_ORBIT = 1,
    STILL_MOTION_BREATHE = 2,
    STILL_MOTION_WANDER = 3,
    STILL_MOTION_OVERHEAD_ARC = 4
} StillMotionKind;

typedef struct {
    float x, y, z;
    float reverbBlend;
    int32_t motionKind;
    float motionPeriod;
    float motionAmount;
    float motionPhase;
} StillEmitterLayout;

typedef struct {
    int32_t reverbEnable;
    int32_t reverbPreset;   // 0=smallRoom, 1=mediumRoom, 2=largeRoom, 3=mediumHall
    float reverbLevelDB;
    float motionSpeed;
    StillEmitterLayout emitters[STILL_SCENE_EMITTERS];
} StillSceneLayout;

typedef struct {
    int32_t sceneId;
    float volume;
    double primary;
    double secondary;
    double tertiary;
    int32_t playing;
    double timerSeconds;
    double timerStartRemaining;
    uint32_t timerRevision;
} StillSceneControls;

// Lock-free visual telemetry snapshot updated once per audio render block.
// Read ONLY by foreground Canvas artwork when playing && !reduceMotion (0 Hz behind Lock Screen).
typedef struct {
    float lowEnergy;       // [0..1] smoothed low-band (em 0..3) energy
    float midEnergy;       // [0..1] smoothed mid-band (em 4..7) energy
    float highEnergy;      // [0..1] smoothed high-band (em 8..11) energy
    float transientPulse;  // [0..1] fast transient peak pulse (droplets, clacks, gusts)
    float envelopeDepth;   // [0..1] overall active envelope level
} NoiseVisualTelemetry;

typedef struct NoiseSceneEngine NoiseSceneEngine;

// Threading contract (per NoiseSceneEngine instance):
// - Single-producer / single-consumer (SPSC): all noise_scene_submit calls for a given
//   instance must be serialized on a single producer thread (or externally synchronized).
// - All noise_scene_render_channel calls for a given instance must run on the audio
//   render thread (non-blocking atomic ownership guard prevents concurrent re-entry).
// - Stop all rendering and submissions before calling noise_scene_destroy.
NoiseSceneEngine *noise_scene_create(double sampleRate, uint64_t seed);
void noise_scene_destroy(NoiseSceneEngine *engine);
int noise_scene_submit(NoiseSceneEngine *engine, StillSceneControls controls);
void noise_scene_mark_paused(NoiseSceneEngine *engine);
void noise_scene_layout(int32_t sceneId, double primary, double secondary, double tertiary, StillSceneLayout *outLayout);
// Renders one emitter channel (0..11) from the shared 12-channel ring buffer
// (32,768-frame history: ~682 ms at 48 kHz, ~170 ms at 192 kHz).
// Callbacks up to 32,768 frames retain full 12-channel history; callbacks exceeding
// 32,768 frames zero-fill the overwritten prefix without advancing synthesis or the
// sleep timer past the caller's requested endpoint (zero RT heap allocations, no spinlocks).
void noise_scene_render_channel(
    NoiseSceneEngine *engine,
    int32_t channelIndex,
    int64_t sampleTime,
    float *outBuffer,
    uint32_t frames);
double noise_scene_remaining(NoiseSceneEngine *engine);
uint32_t noise_scene_timer_revision(NoiseSceneEngine *engine);
int noise_scene_finished(NoiseSceneEngine *engine);
int32_t noise_scene_active_id(NoiseSceneEngine *engine);
NoiseVisualTelemetry noise_scene_telemetry(NoiseSceneEngine *engine);

#ifdef __cplusplus
}
#endif

#endif
