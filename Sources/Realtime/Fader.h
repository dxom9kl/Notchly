#pragma once

#include <CoreAudio/CoreAudio.h>
#include <math.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>

// One private device per explicitly selected app. The hardware callback
// never allocates, retains Swift objects, takes locks, logs or saves audio.
typedef struct {
    _Atomic(uint32_t) target;
    _Atomic(uint32_t) blocks;
    _Atomic(uint32_t) signal;
    _Atomic(uint32_t) fault;
    float current;
} NTFader;

_Static_assert(ATOMIC_INT_LOCK_FREE == 2, "Requires lock-free 32-bit counters");

static inline void NTSetLevel(NTFader *state, uint32_t percent) {
    atomic_store_explicit(&state->target, percent > 100 ? 100 : percent, memory_order_relaxed);
}

static inline NTFader *NTCreateLevel(uint32_t percent) {
    NTFader *state = (NTFader *)calloc(1,sizeof(NTFader));
    if (state) {
        atomic_init(&state->blocks,0);
        atomic_init(&state->target,percent > 100 ? 100 : percent);
        atomic_init(&state->fault,0);
        atomic_init(&state->signal,0);
        state->current = 1.f;
    }
    return state;
}

static inline uint32_t NTBlocks(const NTFader *state) {
    return atomic_load_explicit(&state->blocks,memory_order_relaxed);
}
static inline bool NTSignal(const NTFader *state) {
    return atomic_load_explicit(&state->signal,memory_order_relaxed) != 0;
}
static inline bool NTFailed(const NTFader *state) {
    return atomic_load_explicit(&state->fault,memory_order_relaxed) != 0;
}
static inline void NTDestroyLevel(NTFader *state) { free(state); }

typedef struct {
    float *left, *right;
    uint32_t frames, step;
} NTPair;

static inline bool NTReadPair(const AudioBufferList *buffers, NTPair *pair) {
    if (!buffers || !buffers->mNumberBuffers || buffers->mNumberBuffers > 2) return false;
    const AudioBuffer *b = buffers->mBuffers;
    if (!b->mData || b->mDataByteSize % sizeof(float) != 0) return false;
    uint32_t n = b->mDataByteSize / sizeof(float);
    if (buffers->mNumberBuffers == 1 && b->mNumberChannels == 2 && !(n & 1)) {
        pair->left = (float *)b->mData;
        pair->right = pair->left+1;
        pair->frames = n/2;
        pair->step = 2;
    } else if (buffers->mNumberBuffers == 2 && b[0].mNumberChannels == 1 &&
               b[1].mNumberChannels == 1 && b[1].mData && b[1].mDataByteSize == b->mDataByteSize) {
        pair->left = (float *)b[0].mData;
        pair->right = (float *)b[1].mData;
        pair->frames = n;
        pair->step = 1;
    } else { return false; }
    return pair->frames > 0 && pair->frames <= 65536;
}

static inline bool NTAttenuate(NTFader *state,const AudioBufferList *input,AudioBufferList *output) {
    NTPair src,dst;
    if (!NTReadPair(input,&src) || !NTReadPair(output,&dst) || src.frames != dst.frames) {
        atomic_store_explicit(&state->fault,1,memory_order_relaxed);
        return false;
    }
    bool heard = NTSignal(state);
    bool audible = false;
    float value = state->current;
    float goal = (float)atomic_load_explicit(&state->target,memory_order_relaxed) * .01f;
    // Bound the change per frame so a drag, mute or restore cannot make
    // a discontinuity. Stereo gain is identical, with no positive boost.
    for (uint32_t frame=0;frame<src.frames;frame++) {
        float step = goal-value;
        if (step > 1.f/512) step = 1.f/512;
        if (step < -1.f/512) step = -1.f/512;
        value += step;
        float l = src.left[frame*src.step], r = src.right[frame*src.step];
        if (!heard && !audible) audible = (isfinite(l) && l != 0.f) || (isfinite(r) && r != 0.f);
        dst.left[frame*dst.step] = isfinite(l) ? l*value : 0;
        dst.right[frame*dst.step] = isfinite(r) ? r*value : 0;
    }
    if (audible) atomic_store_explicit(&state->signal,1,memory_order_relaxed);
    state->current = value;
    atomic_fetch_add_explicit(&state->blocks,1,memory_order_relaxed);
    return true;
}

static inline OSStatus NTAdjustOutput(AudioObjectID device, const AudioTimeStamp *now,
                                      const AudioBufferList *input, const AudioTimeStamp *inTime,
                                      AudioBufferList *output, const AudioTimeStamp *outTime,
                                      void *context) {
    (void)device; (void)now; (void)inTime; (void)outTime;
    if (context) NTAttenuate((NTFader *)context,input,output);
    return noErr;
}

static inline OSStatus NTRegisterFader(AudioObjectID device, NTFader *context, AudioDeviceIOProcID *io) {
    return AudioDeviceCreateIOProcID(device, NTAdjustOutput, context, io);
}
