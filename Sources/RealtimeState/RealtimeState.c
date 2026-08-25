#include "RealtimeState.h"

#include <stdatomic.h>
#include <stdlib.h>

struct ABVRealtimeState {
    _Atomic(float) targetGain;
    _Atomic(float) currentGain;
    _Atomic(bool) muted;
    _Atomic(uint64_t) renderCount;
    _Atomic(uint32_t) inputBufferCount;
    _Atomic(uint32_t) outputBufferCount;
    _Atomic(uint32_t) inputChannels;
    _Atomic(uint32_t) outputChannels;
    _Atomic(uint32_t) inputBytes;
    _Atomic(uint32_t) outputBytes;
    _Atomic(uint64_t) mismatchCount;
};

ABVRealtimeState *ABVRealtimeStateCreate(float targetGain, bool muted) {
    ABVRealtimeState *state = malloc(sizeof(*state));
    if (state == NULL) return NULL;
    atomic_init(&state->targetGain, targetGain);
    atomic_init(&state->currentGain, 0.0f);
    atomic_init(&state->muted, muted);
    atomic_init(&state->renderCount, 0);
    atomic_init(&state->inputBufferCount, 0);
    atomic_init(&state->outputBufferCount, 0);
    atomic_init(&state->inputChannels, 0);
    atomic_init(&state->outputChannels, 0);
    atomic_init(&state->inputBytes, 0);
    atomic_init(&state->outputBytes, 0);
    atomic_init(&state->mismatchCount, 0);
    return state;
}

void ABVRealtimeStateDestroy(ABVRealtimeState *state) {
    free(state);
}

void ABVRealtimeStateSetControls(ABVRealtimeState *state, float targetGain, bool muted) {
    atomic_store_explicit(&state->targetGain, targetGain, memory_order_release);
    atomic_store_explicit(&state->muted, muted, memory_order_release);
}

float ABVRealtimeStateLoadTargetGain(const ABVRealtimeState *state) {
    return atomic_load_explicit(&state->targetGain, memory_order_acquire);
}

bool ABVRealtimeStateLoadMuted(const ABVRealtimeState *state) {
    return atomic_load_explicit(&state->muted, memory_order_acquire);
}

float ABVRealtimeStateLoadCurrentGain(const ABVRealtimeState *state) {
    return atomic_load_explicit(&state->currentGain, memory_order_relaxed);
}

void ABVRealtimeStateStoreCurrentGain(ABVRealtimeState *state, float gain) {
    atomic_store_explicit(&state->currentGain, gain, memory_order_relaxed);
}

void ABVRealtimeStateMarkRender(ABVRealtimeState *state) {
    atomic_fetch_add_explicit(&state->renderCount, 1, memory_order_relaxed);
}

uint64_t ABVRealtimeStateLoadRenderCount(const ABVRealtimeState *state) {
    return atomic_load_explicit(&state->renderCount, memory_order_acquire);
}

void ABVRealtimeStateStoreGeometry(
    ABVRealtimeState *state,
    uint32_t inputBufferCount,
    uint32_t outputBufferCount,
    uint32_t inputChannels,
    uint32_t outputChannels,
    uint32_t inputBytes,
    uint32_t outputBytes,
    bool mismatch) {
    atomic_store_explicit(&state->inputBufferCount, inputBufferCount, memory_order_relaxed);
    atomic_store_explicit(&state->outputBufferCount, outputBufferCount, memory_order_relaxed);
    atomic_store_explicit(&state->inputChannels, inputChannels, memory_order_relaxed);
    atomic_store_explicit(&state->outputChannels, outputChannels, memory_order_relaxed);
    atomic_store_explicit(&state->inputBytes, inputBytes, memory_order_relaxed);
    atomic_store_explicit(&state->outputBytes, outputBytes, memory_order_relaxed);
    if (mismatch) {
        atomic_fetch_add_explicit(&state->mismatchCount, 1, memory_order_relaxed);
    }
}

void ABVRealtimeStateLoadGeometry(
    const ABVRealtimeState *state,
    uint32_t *inputBufferCount,
    uint32_t *outputBufferCount,
    uint32_t *inputChannels,
    uint32_t *outputChannels,
    uint32_t *inputBytes,
    uint32_t *outputBytes,
    uint64_t *mismatchCount) {
    *inputBufferCount = atomic_load_explicit(&state->inputBufferCount, memory_order_acquire);
    *outputBufferCount = atomic_load_explicit(&state->outputBufferCount, memory_order_acquire);
    *inputChannels = atomic_load_explicit(&state->inputChannels, memory_order_acquire);
    *outputChannels = atomic_load_explicit(&state->outputChannels, memory_order_acquire);
    *inputBytes = atomic_load_explicit(&state->inputBytes, memory_order_acquire);
    *outputBytes = atomic_load_explicit(&state->outputBytes, memory_order_acquire);
    *mismatchCount = atomic_load_explicit(&state->mismatchCount, memory_order_acquire);
}
