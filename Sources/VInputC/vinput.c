#include "vinput.h"
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <stddef.h>
#include <math.h>

#define VMAXCH 128

struct VInput {
    AudioUnit unit;
    uint32_t ch, maxFrames, cap;
    AudioBufferList *abl;
    float *ablData;
    float *ring;                 /* ch plans de cap échantillons */
    _Atomic uint64_t w, r;
    _Atomic uint64_t dropped, rendered;
    _Atomic int32_t lastErr;
    _Atomic uint32_t peaks[VMAXCH]; /* bits d'un float */
};

VInput *vinput_create(AudioUnit unit, uint32_t ch, uint32_t maxFrames, uint32_t cap) {
    if (ch == 0 || ch > VMAXCH || maxFrames == 0 || cap < maxFrames * 2) return NULL;
    VInput *in = calloc(1, sizeof(VInput));
    if (!in) return NULL;
    in->unit = unit; in->ch = ch; in->maxFrames = maxFrames; in->cap = cap;
    in->abl = calloc(1, offsetof(AudioBufferList, mBuffers) + sizeof(AudioBuffer) * ch);
    in->ablData = calloc((size_t)ch * maxFrames, sizeof(float));
    in->ring = calloc((size_t)ch * cap, sizeof(float));
    if (!in->abl || !in->ablData || !in->ring) { vinput_destroy(in); return NULL; }
    in->abl->mNumberBuffers = ch;
    for (uint32_t i = 0; i < ch; i++) {
        in->abl->mBuffers[i].mNumberChannels = 1;
        in->abl->mBuffers[i].mDataByteSize = maxFrames * sizeof(float);
        in->abl->mBuffers[i].mData = in->ablData + (size_t)i * maxFrames;
    }
    return in;
}

void vinput_destroy(VInput *in) {
    if (!in) return;
    free(in->abl); free(in->ablData); free(in->ring); free(in);
}

static inline void peak_max(_Atomic uint32_t *slot, float v) {
    uint32_t old = atomic_load_explicit(slot, memory_order_relaxed);
    for (;;) {
        float o; memcpy(&o, &old, 4);
        if (v <= o) return;
        uint32_t nv; memcpy(&nv, &v, 4);
        if (atomic_compare_exchange_weak_explicit(slot, &old, nv, memory_order_relaxed, memory_order_relaxed)) return;
    }
}

static OSStatus vinput_proc(void *refCon, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *ts,
                            UInt32 bus, UInt32 frames, AudioBufferList *data) {
    (void)data;
    VInput *in = (VInput *)refCon;
    if (frames > in->maxFrames) { atomic_fetch_add(&in->dropped, frames); return noErr; }
    for (uint32_t i = 0; i < in->ch; i++) {
        in->abl->mBuffers[i].mDataByteSize = frames * sizeof(float);
        in->abl->mBuffers[i].mData = in->ablData + (size_t)i * in->maxFrames;
    }
    OSStatus err = AudioUnitRender(in->unit, flags, ts, bus, frames, in->abl);
    if (err != noErr) { atomic_store(&in->lastErr, err); return err; }
    atomic_fetch_add_explicit(&in->rendered, frames, memory_order_relaxed);

    for (uint32_t c = 0; c < in->ch; c++) {
        const float *p = (const float *)in->abl->mBuffers[c].mData;
        float m = 0.f;
        for (uint32_t k = 0; k < frames; k++) { float a = fabsf(p[k]); if (a > m) m = a; }
        peak_max(&in->peaks[c], m);
    }

    uint64_t w = atomic_load_explicit(&in->w, memory_order_relaxed);
    uint64_t r = atomic_load_explicit(&in->r, memory_order_acquire);
    if (in->cap - (w - r) < frames) { atomic_fetch_add(&in->dropped, frames); return noErr; }
    uint32_t pos = (uint32_t)(w % in->cap);
    uint32_t first = in->cap - pos; if (first > frames) first = frames;
    for (uint32_t c = 0; c < in->ch; c++) {
        const float *src = (const float *)in->abl->mBuffers[c].mData;
        float *plane = in->ring + (size_t)c * in->cap;
        memcpy(plane + pos, src, first * sizeof(float));
        if (frames > first) memcpy(plane, src + first, (frames - first) * sizeof(float));
    }
    atomic_store_explicit(&in->w, w + frames, memory_order_release);
    return noErr;
}

OSStatus vinput_install(VInput *in) {
    AURenderCallbackStruct cb = { vinput_proc, in };
    return AudioUnitSetProperty(in->unit, kAudioOutputUnitProperty_SetInputCallback,
                                kAudioUnitScope_Global, 0, &cb, sizeof(cb));
}

uint32_t vinput_available(VInput *in) {
    uint64_t w = atomic_load_explicit(&in->w, memory_order_acquire);
    uint64_t r = atomic_load_explicit(&in->r, memory_order_relaxed);
    return (uint32_t)(w - r);
}

uint32_t vinput_read(VInput *in, float *const *out, uint32_t maxFrames) {
    uint64_t r = atomic_load_explicit(&in->r, memory_order_relaxed);
    uint64_t w = atomic_load_explicit(&in->w, memory_order_acquire);
    uint64_t avail = w - r;
    uint32_t n = avail < maxFrames ? (uint32_t)avail : maxFrames;
    if (n == 0) return 0;
    uint32_t pos = (uint32_t)(r % in->cap);
    uint32_t first = in->cap - pos; if (first > n) first = n;
    for (uint32_t c = 0; c < in->ch; c++) {
        const float *plane = in->ring + (size_t)c * in->cap;
        memcpy(out[c], plane + pos, first * sizeof(float));
        if (n > first) memcpy(out[c] + first, plane, (n - first) * sizeof(float));
    }
    atomic_store_explicit(&in->r, r + n, memory_order_release);
    return n;
}

void vinput_take_peaks(VInput *in, float *out, uint32_t n) {
    if (n > in->ch) n = in->ch;
    for (uint32_t c = 0; c < n; c++) {
        uint32_t bits = atomic_exchange_explicit(&in->peaks[c], 0, memory_order_relaxed);
        memcpy(&out[c], &bits, 4);
    }
}

uint64_t vinput_dropped(VInput *in) { return atomic_load(&in->dropped); }
uint64_t vinput_rendered(VInput *in) { return atomic_load(&in->rendered); }
int32_t vinput_last_error(VInput *in) { return atomic_load(&in->lastErr); }
