#ifndef AUDIOBOX_VOLUME_REALTIME_STATE_H
#define AUDIOBOX_VOLUME_REALTIME_STATE_H

#include <stdbool.h>
#include <stdint.h>

typedef struct ABVRealtimeState ABVRealtimeState;

ABVRealtimeState *ABVRealtimeStateCreate(float targetGain, bool muted);
void ABVRealtimeStateDestroy(ABVRealtimeState *state);

void ABVRealtimeStateSetControls(ABVRealtimeState *state, float targetGain, bool muted);
float ABVRealtimeStateLoadTargetGain(const ABVRealtimeState *state);
bool ABVRealtimeStateLoadMuted(const ABVRealtimeState *state);

float ABVRealtimeStateLoadCurrentGain(const ABVRealtimeState *state);
void ABVRealtimeStateStoreCurrentGain(ABVRealtimeState *state, float gain);

void ABVRealtimeStateMarkRender(ABVRealtimeState *state);
uint64_t ABVRealtimeStateLoadRenderCount(const ABVRealtimeState *state);

void ABVRealtimeStateStoreGeometry(
    ABVRealtimeState *state,
    uint32_t inputBufferCount,
    uint32_t outputBufferCount,
    uint32_t inputChannels,
    uint32_t outputChannels,
    uint32_t inputBytes,
    uint32_t outputBytes,
    bool mismatch);
void ABVRealtimeStateLoadGeometry(
    const ABVRealtimeState *state,
    uint32_t *inputBufferCount,
    uint32_t *outputBufferCount,
    uint32_t *inputChannels,
    uint32_t *outputChannels,
    uint32_t *inputBytes,
    uint32_t *outputBytes,
    uint64_t *mismatchCount);

#endif
